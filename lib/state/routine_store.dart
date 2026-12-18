import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/repository.dart';
import '../domain/routine.dart';
import '../domain/daily_block_analytics.dart';
import '../domain/historical_analytics.dart';
import '../domain/performance.dart';

class RoutineStore extends ChangeNotifier {
  RoutineStore(
    this.repository, {
    DateTime Function()? clock,
    this.autoRefresh = true,
  }) : clock = clock ?? DateTime.now {
    now = this.clock().toUtc();
    if (autoRefresh) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
  }

  final RoutineRepository repository;
  final DateTime Function() clock;
  final bool autoRefresh;
  Timer? _ticker;
  late DateTime now;
  late DateTime _lastRefresh = now;
  bool _disposed = false;
  bool get disposed => _disposed;
  bool loading = true;
  bool busy = false;
  bool syncing = false;
  bool _syncRequested = false;
  bool offline = false;
  String? issue;
  String? syncError;
  DateTime? lastSuccessfulSync;
  bool hasSnapshot = false;
  bool cacheError = false;
  Future<void>? _refreshing;
  final List<Json> _conflicts = [];
  int get pendingCount =>
      _pending.length +
      (_pendingTheme == null ? 0 : 1) +
      (_pendingClock == null ? 0 : 1);
  int get conflictCount => _conflicts.length;

  Future<void> _work = Future.value();
  Future<void> _writes = Future.value();
  Json _data = {};
  final List<Json> _pending = [];
  final _parsedSnapshots = Expando<List<Activity>>();
  final _parsedTemplates = Expando<List<Timetable>>();

  bool get demo => repository.demo;
  DateTime get today {
    final calendar = dateOnly(ist(now));
    final previous = calendar.subtract(const Duration(days: 1));
    final boundary =
        (templateFor(calendar) ?? templateFor(previous))?.dayStartMinutes ??
        defaultRoutineStartMinutes;
    return routineDate(now, boundary);
  }

  int get activeDayStartMinutes =>
      templateFor(today)?.dayStartMinutes ?? defaultRoutineStartMinutes;
  Json get settings =>
      Map<String, dynamic>.from(_data['settings'] as Map? ?? {});
  String? _pendingTheme;
  Json? _pendingClock;
  ClockFormat get clockFormat =>
      ClockFormat.fromKey(_pendingClock?['format'] ?? settings['time_format']);
  int get _clockVersion => settings['time_format_version'] as int? ?? 0;
  bool get light => (_pendingTheme ?? settings['theme']) == 'light';
  bool hasSavedDay(DateTime date) => _days.containsKey(dateKey(date));
  bool get enabled => settings['notifications_enabled'] != false;
  bool get sound => settings['sound_enabled'] != false;
  bool get vibration => settings['vibration_enabled'] != false;
  bool reminderEnabled(String id) =>
      (settings['activity_reminders'] as Map?)?[id] != false;
  String get syncLabel {
    if (demo) return 'Local demo · device only';
    if (syncing) return 'Syncing';
    if (offline) return _pending.isEmpty ? 'Offline' : 'Offline · Pending Sync';
    if (issue != null) return 'Sync Error';
    if (_pending.isNotEmpty) return 'Pending Sync';
    return 'Synced';
  }

  List<Timetable> get templates {
    final rows = _data['templates'] as List?;
    if (rows == null) return const [];
    return _parsedTemplates[rows] ??= List.unmodifiable(
      rows.cast<Json>().map(Timetable.fromJson),
    );
  }

  Map<String, dynamic> get _days =>
      (_data['days'] ??= <String, dynamic>{}) as Json;
  Timetable? templateFor(DateTime date) => templates
      .where((template) => !template.archived && template.covers(date))
      .firstOrNull;

  bool hasAssignedTimetable(DateTime date) {
    final row = _days[dateKey(date)] as Map?;
    final assigned =
        row?['routine_template_id'] ??
        row?['override_template_id'] ??
        row?['historical_template_id'];
    return templateFor(date) != null ||
        (assigned != null &&
            templates.any((template) => template.id == assigned));
  }

  DateTime? nearestAssignedDate(DateTime date) {
    if (hasAssignedTimetable(date)) return date;
    DateTime? nearest;
    void consider(DateTime candidate) {
      final current = nearest;
      final distance = candidate.difference(date).inDays.abs();
      if (current == null ||
          distance < current.difference(date).inDays.abs() ||
          (distance == current.difference(date).inDays.abs() &&
              candidate.isBefore(current))) {
        nearest = candidate;
      }
    }

    for (final template in templates.where((template) => !template.archived)) {
      consider(date.isBefore(template.from) ? template.from : template.to);
    }
    for (final entry in _days.entries) {
      final row = entry.value as Map;
      final id =
          row['routine_template_id'] ??
          row['override_template_id'] ??
          row['historical_template_id'];
      if (id != null && templates.any((template) => template.id == id)) {
        consider(DateTime.parse('${entry.key}T00:00:00Z'));
      }
    }
    return nearest;
  }

  RoutineDay day(DateTime date) => _day(date, _days[dateKey(date)] as Map?);

  HistoricalAnalytics? _analytics;
  DateTime? _analyticsDate, _analyticsExpires;

  HistoricalAnalytics get historicalAnalytics {
    final date = today;
    if (_analytics != null &&
        _analyticsDate == date &&
        (_analyticsExpires == null || now.isBefore(_analyticsExpires!))) {
      return _analytics!;
    }
    final records = _days;
    final keys = {...records.keys.cast<String>(), dateKey(date)}.toList()
      ..sort();
    final days = <DailyBlockAnalytics>[];
    _analyticsDate = date;
    _analyticsExpires = null;
    for (final key in keys) {
      final dayDate = DateTime.parse('${key}T00:00:00Z');
      if (dayDate.isAfter(date)) break;
      final row = records[key] as Map?;
      if (row == null
          ? templateFor(dayDate) == null
          : row['routine_snapshot'] == null &&
                row['routine_type'] != Mode.cheatDay.key) {
        continue;
      }
      final routine = _day(dayDate, row);
      final result = DailyBlockAnalytics(routine, now, today: date);
      days.add(result);
      for (final end in [
        result.endsAt,
        ...routine.activities.map((a) => a.ends(dayDate)),
      ]) {
        if (end.isAfter(now) &&
            (_analyticsExpires == null || end.isBefore(_analyticsExpires!))) {
          _analyticsExpires = end;
        }
      }
    }
    return _analytics = HistoricalAnalytics(days, date);
  }

  RoutineDay _day(DateTime date, Map? row) {
    final key = dateKey(date);
    final mode = row == null
        ? Mode.options(date).first
        : Mode.fromKey(row['routine_type'] as String);
    final snapshot = row?['routine_snapshot'];
    final template = row == null ? templateFor(date) : null;
    final templateId = row?['routine_template_id']?.toString() ?? template?.id;
    final savedTemplate = row == null
        ? null
        : templates.where((item) => item.id == templateId).firstOrNull;
    final generation = row?['generation'] as int? ?? 0;
    final activities = mode == Mode.cheatDay
        ? const <Activity>[]
        : row == null
        ? template?.routines[mode] ?? const <Activity>[]
        : snapshot == null
        ? const <Activity>[]
        : _parsedSnapshots[snapshot] ??=
              (savedTemplate?.legacy == false ||
                  row['day_start_minutes'] != null)
              ? Timetable.parseRoutine(snapshot)
              : Timetable.parseSavedRoutine(snapshot);
    final completed = <String>{
      ...((row?['completed'] as List? ?? []).cast<String>()),
    };
    for (final operation in _pending.where(
      (item) =>
          item['p_date'] == key &&
          item['p_generation'] == (generation == 0 ? 1 : generation) &&
          item['p_mode'] == mode.key &&
          item['p_template'] == templateId,
    )) {
      final id = operation['p_activity'] as String;
      if (operation['p_completed'] == true) {
        completed.add(id);
      } else {
        completed.remove(id);
      }
    }
    return RoutineDay(
      date,
      mode,
      activities,
      id: row?['id']?.toString(),
      generation: generation,
      completed: completed,
      templateId: templateId,
    );
  }

  bool _normalizeSavedSunday() {
    var changed = false;
    for (final row in (_data['templates'] as List? ?? const []).cast<Json>()) {
      final data = row['routine_data'] as Json;
      final canonical = Timetable.normalizeJson(data);
      if (!identical(canonical, data)) {
        row['routine_data'] = canonical;
        changed = true;
      }
    }
    for (final row in _days.values.cast<Json>()) {
      if (row['routine_type'] == Timetable.legacySundayKey) {
        row['routine_type'] = Mode.sunday.key;
        changed = true;
      }
      final snapshot = row['routine_snapshot'] as Json?;
      if (row['routine_type'] == Mode.sunday.key &&
          snapshot?['name'] == 'Sunday Revision') {
        row['routine_snapshot'] = {...snapshot!, 'name': Mode.sunday.label};
        changed = true;
      }
    }
    for (final operation in [..._pending, ..._conflicts]) {
      if (operation['p_mode'] == Timetable.legacySundayKey) {
        operation['p_mode'] = Mode.sunday.key;
        changed = true;
      }
    }
    return changed;
  }

  Future<void> start() async {
    try {
      final cached = await repository.load();
      _data = Map<String, dynamic>.from(cached['data'] as Map? ?? {});
      _pending.addAll((cached['pending'] as List? ?? []).cast<Json>());
      issue = cached['issue'] as String?;
      _conflicts.addAll((cached['conflicts'] as List? ?? []).cast<Json>());
      hasSnapshot =
          cached['verified_snapshot'] == true ||
          _data.containsKey('templates') && _data.containsKey('settings');
      _pendingTheme = cached['pending_theme'] as String?;
      _pendingClock = cached['pending_clock'] as Json?;
      final renamedSunday = _normalizeSavedSunday();
      if (_purgeCachedOrphans() || renamedSunday) await _save();
    } catch (_) {
      cacheError = true;
      issue = 'Device storage could not be read.';
    } finally {
      loading = false;
      _emit();
    }
    await _captureDemoHistory();
    await refresh();
  }

  Future<void> _captureDemoHistory() async {
    if (!demo || loading || cacheError || busy) return;
    if (!_materializeDemoDays()) return;
    try {
      await _save();
    } catch (_) {
      issue = 'Routine history could not be saved on this device.';
    }
    _emit();
  }

  bool _materializeDemoDays() {
    final through = today;
    var changed = false;
    for (final template in templates.where((item) => !item.archived)) {
      for (
        var date = template.from;
        !date.isAfter(template.to) && !date.isAfter(through);
        date = date.add(const Duration(days: 1))
      ) {
        final key = dateKey(date);
        final saved = _days[key] as Map?;
        if (saved?['routine_snapshot'] != null ||
            saved?['routine_type'] == Mode.cheatDay.key) {
          continue;
        }
        _days[key] = _localDay(
          date,
          saved == null
              ? Mode.options(date).first
              : Mode.fromKey(saved['routine_type'] as String),
          (saved?['generation'] as int? ?? 0) + 1,
        );
        changed = true;
      }
    }
    return changed;
  }

  void tick() {
    final previous = today;
    now = clock().toUtc();
    if (previous != today) unawaited(_captureDemoHistory());
    if (previous != today ||
        now.difference(_lastRefresh) >= const Duration(seconds: 20)) {
      unawaited(refresh());
    }
    _emit();
  }

  Future<void> _save() {
    _analytics = null;
    final snapshot = jsonClone({
      'data': _data,
      'pending': _pending,
      'conflicts': _conflicts,
      'verified_snapshot': hasSnapshot,
      'issue': issue,
      'pending_theme': _pendingTheme,
      'pending_clock': _pendingClock,
    });
    final write = _writes.then((_) => repository.save(snapshot));
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<void> _serial(Future<void> Function() action) {
    final next = _work.then((_) async {
      if (!_disposed) await action();
    });
    _work = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> refresh() {
    _lastRefresh = now;
    if (_refreshing case final running?) return running;
    if (_disposed || demo || busy || loading || cacheError) {
      return Future.value();
    }
    syncing = true;
    _emit();
    return _refreshing = _serial(_sync).whenComplete(() {
      _refreshing = null;
      syncing = false;
      _emit();
      if (_syncRequested) {
        _syncRequested = false;
        unawaited(refresh());
      }
    });
  }

  Future<void> _sync() async {
    try {
      await _pull();
      final theme = _pendingTheme;
      if (theme != null) {
        await repository.mutate('save_routine_settings', {
          'p_settings': {'theme': theme},
        });
        _data['settings'] = {...settings, 'theme': theme};
        if (_pendingTheme == theme) _pendingTheme = null;
        await _save();
      }
      while (_pendingClock != null && !_disposed) {
        final operation = _pendingClock!;
        final version = operation['version'] as int;
        try {
          await repository.mutate('save_routine_time_format', {
            'p_format': operation['format'],
            'p_expected_version': version,
            'p_operation': operation['id'],
          });
          final settingsVersion = _clockVersion;
          if (settingsVersion <= version) {
            _data['settings'] = {
              ...settings,
              'time_format': operation['format'],
              'time_format_version': version + 1,
            };
          }
          if (_pendingClock?['id'] == operation['id']) {
            _pendingClock = null;
          } else if (_pendingClock case final newer?
              when settingsVersion <= version + 1) {
            _pendingClock = {...newer, 'version': version + 1};
          }
          await _save();
        } on PostgrestException catch (error) {
          if (error.code != '40001') rethrow;
          await _pull();
          // Retain an edit the user made while this request was in flight.
          if (_pendingClock?['id'] == operation['id']) {
            _pendingClock = null;
            if (settings['time_format'] != operation['format']) {
              issue =
                  'Time format changed on another device. The latest saved format is shown.';
            }
          }
          await _save();
        }
      }
      final hadPending = _pending.isNotEmpty;
      while (_pending.isNotEmpty && !_disposed) {
        await _save();
        final operation = _pending.first;
        try {
          await repository.mutate('set_activity_completion', operation);
          // A first edit can create the historical row. Keep the operation
          // queued until its pinned snapshot is cached if the connection drops.
          if (!_days.containsKey(operation['p_date'])) await _pull();
          final row = _days[operation['p_date']] as Json?;
          if (row != null && row['generation'] == operation['p_generation']) {
            final activity = operation['p_activity'] as String;
            final revisions =
                (row['revisions'] ??= <String, dynamic>{}) as Json;
            final revision = (operation['p_revision'] as int) + 1;
            if ((revisions[activity] as int? ?? 0) < revision) {
              final completed = (row['completed'] as List)
                  .cast<String>()
                  .toSet();
              operation['p_completed'] == true
                  ? completed.add(activity)
                  : completed.remove(activity);
              row['completed'] = completed.toList();
              revisions[activity] = revision;
            }
          }
        } on PostgrestException catch (error) {
          if (error.code != 'P0001' ||
              error.message.contains('active account changed') ||
              error.message.contains('Sign in to continue')) {
            rethrow;
          }
          if (error.message.contains('routine day already ended')) {
            throw const PostgrestException(
              code: 'P0001',
              message:
                  'Apply the historical completion migration in Supabase to sync past activity changes.',
            );
          }
          issue = error.message;
          _conflicts.add({...operation, 'reason': 'server_rejected'});
        }
        _pending.removeAt(0);
        await _save();
      }
      if (hadPending && !_disposed) await _pull();
      offline = false;
      await _save();
      syncError = null;
      if (pendingCount == 0 && conflictCount == 0) {
        lastSuccessfulSync = DateTime.now().toUtc();
      }
    } on PostgrestException catch (error) {
      offline = false;
      syncError = issue = error.message;
    } catch (error) {
      offline = error is! StateError;
      syncError = 'Routine data could not synchronize.';
    }
  }

  Future<void> _pull() async {
    final requested = today;
    final previousDays = _days;
    _data = await repository.snapshot(dateKey(requested));
    // A fresh timetable can move the current date across the boundary.
    if (today != requested) {
      _data = await repository.snapshot(dateKey(today));
    }
    _acceptSnapshot(_data, previousDays: previousDays);
  }

  void _acceptSnapshot(Json snapshot, {required Json previousDays}) {
    _data = snapshot;
    _normalizeSavedSunday();
    _analytics = null;
    hasSnapshot = true;
    final ids = templates.map((template) => template.id).toSet();
    bool refersToDeletedTimetable(Json operation) {
      final template = operation['p_template'];
      if (template != null) return !ids.contains(template);
      final date = operation['p_date'];
      final previous = previousDays[date] as Map?;
      if (previous == null) return false;
      final original = previous['historical_template_id'];
      return original != null &&
          !ids.contains(original) &&
          (_days[date] as Map?)?['id'] != previous['id'];
    }

    _pending.removeWhere(refersToDeletedTimetable);
    _conflicts.removeWhere(refersToDeletedTimetable);
  }

  Future<void> toggle(RoutineDay routine, Activity activity, bool value) async {
    final date = routine.date;
    if (cacheError ||
        busy ||
        date.isAfter(today) ||
        routine.mode == Mode.cheatDay) {
      return;
    }
    final current = day(date);
    if (current.generation != routine.generation ||
        current.id != routine.id ||
        current.templateId != routine.templateId ||
        current.mode != routine.mode ||
        !current.activities.any((item) => item.id == activity.id)) {
      return;
    }
    if (demo) {
      final row =
          _days.putIfAbsent(
                dateKey(date),
                () => _localDay(date, routine.mode, 1),
              )
              as Json;
      final completed = (row['completed'] as List).cast<String>().toSet();
      value ? completed.add(activity.id) : completed.remove(activity.id);
      row['completed'] = completed.toList();
    } else {
      // A cached timetable can be used offline before today's row exists.
      // The server will only accept generation 1 for the same template and mode.
      final raw = _days[dateKey(date)] as Map?;
      final revisions = raw?['revisions'] as Map? ?? {};
      final generation = routine.generation == 0 ? 1 : routine.generation;
      final last = _pending
          .where(
            (op) =>
                op['p_date'] == dateKey(date) &&
                op['p_activity'] == activity.id &&
                op['p_generation'] == generation &&
                op['p_mode'] == routine.mode.key &&
                op['p_template'] == routine.templateId,
          )
          .lastOrNull;
      _pending.add({
        'p_date': dateKey(date),
        'p_activity': activity.id,
        'p_generation': generation,
        'p_mode': routine.mode.key,
        'p_template': routine.templateId,
        'p_completed': value,
        'p_operation': _operationId(),
        'p_previous': last?['p_operation'],
        'p_revision': last == null
            ? revisions[activity.id] as int? ?? 0
            : (last['p_revision'] as int) + 1,
      });
    }
    _analytics = null;
    _emit();
    await _save();
    if (syncing) {
      _syncRequested = true;
      return;
    }
    await refresh();
  }

  String _operationId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Json _localDay(DateTime date, Mode mode, int generation) {
    final template = mode == Mode.cheatDay ? null : templateFor(date);
    return {
      'id': dateKey(date),
      'routine_type': mode.key,
      'generation': generation,
      'routine_template_id': template?.id,
      if (mode == Mode.cheatDay)
        'override_template_id': day(date).templateId ?? templateFor(date)?.id,
      'routine_snapshot': template?.json[mode.key],
      'day_start_minutes': template?.legacy == false
          ? template!.dayStartMinutes
          : null,
      'completed': <String>[],
    };
  }

  Future<void> changeMode(RoutineDay selected, Mode mode) => _edit(() async {
    final current = day(today);
    if (selected.date != today ||
        selected.generation != current.generation ||
        selected.id != current.id ||
        selected.mode != current.mode ||
        !Mode.options(today).contains(mode)) {
      throw StateError('The routine changed. Review it and try again.');
    }
    if (current.mode == mode) return;
    if (demo) {
      _days[dateKey(today)] = _localDay(today, mode, current.generation + 1);
    } else {
      await repository.mutate('change_today_routine', {
        'p_date': dateKey(today),
        'p_mode': mode.key,
        'p_generation': current.generation,
      });
    }
  });

  List<Timetable> overlaps(Timetable template) =>
      templates.where(template.overlaps).toList();

  Future<List<({DateTime from, DateTime to})>> checkTimetableDates(
    DateTime start,
    DateTime end,
  ) async {
    if (demo) {
      return [
        for (final old in templates)
          if (!start.isAfter(old.to) && !end.isBefore(old.from))
            (from: old.from, to: old.to),
      ];
    }
    final rows = await repository.timetableConflicts(
      dateKey(start),
      dateKey(end),
    );
    return [
      for (final row in rows)
        (
          from: DateTime.parse('${row['start_date']}T00:00:00Z'),
          to: DateTime.parse('${row['end_date']}T00:00:00Z'),
        ),
    ];
  }

  Future<void> import(Timetable template) => _edit(
    () async {
      if (!demo) {
        final previousDays = _days;
        final snapshot = await repository.importTimetable(
          dateKey(template.from),
          dateKey(template.to),
          template.json,
        );
        _acceptSnapshot(snapshot, previousDays: previousDays);
        offline = false;
        syncError = null;
        return;
      }
      if (overlaps(template).isNotEmpty) {
        throw StateError(
          'Timetable overlaps. Choose different dates or delete the existing timetable first.',
        );
      }
      final before = jsonClone(_data);
      try {
        _data['templates'] = [
          for (final old in templates) old.toJson(),
          template.toJson(),
        ];
        _materializeDemoDays();
        await _save();
      } catch (_) {
        _data = before;
        _analytics = null;
        rethrow;
      }
    },
    pullAfterAction: false,
    saveAfterAction: !demo,
  );

  bool _purgeCachedOrphans() {
    if (!_data.containsKey('templates')) return false;
    final ids = templates.map((template) => template.id).toSet();
    final orphans = <String>{};
    for (final entry in _days.entries) {
      final original = (entry.value as Map)['historical_template_id'];
      if (original is String && !ids.contains(original)) orphans.add(original);
    }
    for (final id in orphans) {
      _purgeCachedTimetable(id, {});
    }
    return orphans.isNotEmpty;
  }

  ({int days, int logs}) _purgeCachedTimetable(String id, Set<String> dates) {
    final ownedDates = {
      for (final entry in _days.entries)
        if (dates.contains(entry.key) ||
            [
              (entry.value as Map)['routine_template_id'],
              (entry.value as Map)['historical_template_id'],
              (entry.value as Map)['override_template_id'],
            ].contains(id))
          entry.key,
    };
    final cachedLogs = (_data['activity_logs'] as List? ?? const [])
        .cast<Json>();
    final remainingLogs = cachedLogs
        .where(
          (row) =>
              !ownedDates.contains(row['routine_date']) &&
              !dates.contains(row['routine_date']),
        )
        .toList();
    if (_data.containsKey('activity_logs')) {
      _data['activity_logs'] = remainingLogs;
    }
    _data['templates'] = [
      for (final item in templates)
        if (item.id != id) item.toJson(),
    ];
    _days.removeWhere((date, _) => ownedDates.contains(date));
    bool belongsToDeletedDay(Json operation) =>
        operation['p_template'] == id ||
        ownedDates.contains(operation['p_date']) ||
        dates.contains(operation['p_date']);
    _pending.removeWhere(belongsToDeletedDay);
    _conflicts.removeWhere(belongsToDeletedDay);
    _analytics = null;
    return (
      days: ownedDates.length,
      logs: cachedLogs.length - remainingLogs.length,
    );
  }

  Future<({int days, int logs})> deleteTimetable(Timetable timetable) async {
    late ({int days, int logs}) removed;
    await _edit(
      () async {
        if (demo) {
          final before = jsonClone(_data);
          try {
            removed = _purgeCachedTimetable(timetable.id, {});
            await _save();
          } catch (_) {
            _data = before;
            _analytics = null;
            rethrow;
          }
          return;
        }
        final Json result;
        try {
          result = await repository.deleteTimetable(timetable.id);
        } on PostgrestException {
          rethrow;
        } on StateError {
          rethrow;
        } catch (_) {
          throw StateError('Connect to the internet to delete this timetable.');
        }
        _purgeCachedTimetable(
          timetable.id,
          (result['dates'] as List).cast<String>().toSet(),
        );
        removed = (
          days: result['daily_routines'] as int,
          logs: result['activity_logs'] as int,
        );
      },
      saveAfterAction: !demo,
      pullAfterAction: false,
    );
    return removed;
  }

  Future<void> setDarkMode(bool dark) async {
    final theme = dark ? 'dark' : 'light';
    if (demo) {
      _data['settings'] = {...settings, 'theme': theme};
    } else {
      _pendingTheme = theme;
    }
    _emit();
    await _save();
    if (syncing || busy) {
      _syncRequested = true;
    } else {
      await refresh();
    }
  }

  Future<void> setClockFormat(ClockFormat format) async {
    if (cacheError) throw StateError('Routine storage is unavailable.');
    if (clockFormat == format) return;
    if (demo) {
      _data['settings'] = {...settings, 'time_format': format.key};
    } else {
      _pendingClock = {
        'format': format.key,
        'version': _clockVersion,
        'id': _operationId(),
      };
    }
    _emit();
    await _save();
    if (syncing || busy) {
      _syncRequested = true;
    } else {
      await refresh();
    }
  }

  Future<void> updateSettings(Json changes) => _edit(() async {
    if (!demo) {
      await repository.mutate('save_routine_settings', {'p_settings': changes});
    }
    _data['settings'] = {
      ...settings,
      ...changes,
      if (changes['activity_reminders'] case final Map patch)
        'activity_reminders': {
          ...?settings['activity_reminders'] as Map?,
          ...patch,
        },
    };
  });

  Future<void> _edit(
    Future<void> Function() action, {
    bool saveAfterAction = true,
    bool pullAfterAction = true,
  }) async {
    if (busy || cacheError) {
      throw StateError('Routine storage is busy or unavailable.');
    }
    busy = true;
    _emit();
    try {
      await _serial(() async {
        await action();
        if (!demo && pullAfterAction) {
          try {
            await _pull();
            offline = false;
          } catch (_) {
            offline = true;
          }
        }
        if (saveAfterAction) await _save();
      });
    } finally {
      busy = false;
      _emit();
      unawaited(refresh());
    }
  }

  Json exportProgress() => {
    'days': _days,
    'pending_completion_changes': _pending,
  };
  Json progressSnapshot() {
    final dates = {
      ..._days.keys,
      ..._pending.map((op) => op['p_date'] as String),
    }.toList()..sort();
    final days = [
      for (final date in dates) day(DateTime.parse('${date}T00:00:00Z')),
    ];
    final logs = <(String, int, String), Json>{};
    for (final row in (_data['activity_logs'] as List? ?? []).cast<Json>()) {
      final date = row['routine_date'] as String;
      final key = (
        date,
        row['routine_generation'] as int,
        row['activity_id'] as String,
      );
      logs[key] = {
        for (final field in [
          'routine_date',
          'daily_routine_id',
          'routine_generation',
          'activity_id',
          'is_completed',
          'completed_at',
          'updated_at',
          'revision',
        ])
          field: row[field],
        'sync_state': 'synced',
      };
    }
    for (final routine in days) {
      final date = dateKey(routine.date);
      final generation = routine.generation == 0 ? 1 : routine.generation;
      for (final activity in routine.activities) {
        final key = (date, generation, activity.id);
        final pending = _pending
            .where(
              (op) =>
                  op['p_date'] == date &&
                  op['p_generation'] == generation &&
                  op['p_template'] == routine.templateId &&
                  op['p_mode'] == routine.mode.key &&
                  op['p_activity'] == activity.id,
            )
            .lastOrNull;
        if (pending == null && logs.containsKey(key)) continue;
        logs[key] = {
          'routine_date': date,
          'daily_routine_id': routine.id,
          'routine_generation': generation,
          'activity_id': activity.id,
          'is_completed': routine.completed.contains(activity.id),
          if (pending != null) 'completed_at': null,
          'sync_state': pending != null
              ? 'pending'
              : demo
              ? 'local'
              : 'snapshot',
        };
      }
    }
    Json summary(List<RoutineDay> rows) {
      final result = Performance(rows, now, today: today);
      return {
        'planned_study_minutes': result.planned,
        'completed_scheduled_study_minutes': result.studied,
        'completed_activities': result.completed,
        'missed_activities': result.missed,
        'scheduled_activities': result.scheduled,
        'completion_ratio': result.completion,
      };
    }

    Json periods(String Function(DateTime) key) {
      final groups = <String, List<RoutineDay>>{};
      for (final row in days) {
        (groups[key(row.date)] ??= []).add(row);
      }
      return groups.map((date, rows) => MapEntry(date, summary(rows)));
    }

    Json safeOperation(Json operation) => {
      for (final key in [
        'p_date',
        'p_mode',
        'p_template',
        'p_generation',
        'p_activity',
        'p_completed',
        'reason',
      ])
        if (operation.containsKey(key)) key: operation[key],
    };
    return {
      'timetables': [
        for (final row in (_data['templates'] as List? ?? []).cast<Json>())
          {
            for (final key in [
              'id',
              'start_date',
              'end_date',
              'routine_data',
              'version',
              'archived',
              'created_at',
            ])
              if (row.containsKey(key)) key: row[key],
          },
      ],
      'daily_routines': [
        for (final row in days)
          {
            'id': row.id,
            'date': dateKey(row.date),
            'routine_type': row.mode.key,
            'timetable_id': row.templateId,
            'generation': row.generation,
            'scheduled_activities': row.mode == Mode.cheatDay
                ? const []
                : ((_days[dateKey(row.date)] as Map?)?['routine_snapshot']
                          as Map?)?['activities'] ??
                      (templates
                              .where((item) => item.id == row.templateId)
                              .firstOrNull
                              ?.json[row.mode.key]
                          as Map?)?['activities'] ??
                      const [],
            'completed_activity_ids': row.completed.toList(),
          },
      ],
      'activity_logs': logs.values.toList(),
      'activity_log_history_available':
          _data.containsKey('activity_logs') || demo,
      'pending_activity_changes': _pending.map(safeOperation).toList(),
      'unapplied_activity_changes': _conflicts.map(safeOperation).toList(),
      'summary': {
        'overall': summary(days),
        'daily': periods(dateKey),
        'weekly': periods(
          (date) => dateKey(date.subtract(Duration(days: date.weekday - 1))),
        ),
        'monthly': periods((date) => dateKey(date).substring(0, 7)),
      },
    };
  }

  void dismissIssue() {
    issue = null;
    unawaited(_save());
    _emit();
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    super.dispose();
  }
}
