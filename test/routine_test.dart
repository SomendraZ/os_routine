import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:routine_os/data/repository.dart';
import 'package:routine_os/domain/performance.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:routine_os/domain/timetable_validation.dart';
import 'package:routine_os/services/reminders.dart';
import 'package:routine_os/state/routine_store.dart';
import 'package:routine_os/theme/subjects.dart';
import 'package:routine_os/theme/routine_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final saturday = DateTime.utc(2026, 12, 12);
final sunday = DateTime.utc(2026, 12, 13);
final sample = Timetable.decode(
  File('assets/templates/default_routines.json').readAsStringSync(),
);
Timetable timetable(DateTime from, DateTime to, {String id = 'sample'}) =>
    Timetable(id, from, to, sample);

class MemoryRepository extends RoutineRepository {
  MemoryRepository({this.cloud = false})
    : super(SharedPreferencesAsync(), null, 'test');
  final bool cloud;
  @override
  bool get demo => !cloud;
  Json memory = {};
  Json remote = {};
  bool connected = true;
  final List<Json> attempted = [];
  @override
  Future<Json> load() async => jsonClone(memory);
  @override
  Future<void> save(Json json) async => memory = jsonClone(json);
  @override
  Future<Json> snapshot(String date) async {
    if (!connected || !snapshotAvailable) {
      throw const SocketException('offline');
    }
    return jsonClone(remote);
  }

  Json? importedSnapshot;
  bool snapshotAvailable = true;

  @override
  Future<Json> importTimetable(String start, String end, Json data) async {
    if (!connected) throw const SocketException('offline');
    remote = jsonClone(importedSnapshot!);
    return jsonClone(remote);
  }

  @override
  Future<Json> deleteTimetable(String id) async {
    if (!connected) throw const SocketException('offline');
    final versions = (remote['templates'] as List).cast<Json>();
    versions.removeWhere((version) => version['id'] == id);
    final days = remote['days'] as Json;
    final deleted = [
      for (final entry in days.entries)
        if ((entry.value as Map)['routine_template_id'] == id) entry.key,
    ];
    for (final date in deleted) {
      days.remove(date);
    }
    return {
      'id': id,
      'dates': deleted,
      'daily_routines': deleted.length,
      'activity_logs': 1,
    };
  }

  @override
  Future<void> mutate(String name, Json params) async {
    if (name == 'save_routine_time_format') {
      if (!connected) throw const SocketException('offline');
      final settings = Map<String, dynamic>.from(
        remote['settings'] as Map? ?? {},
      );
      if (settings['time_format_operation'] == params['p_operation']) return;
      final version = settings['time_format_version'] as int? ?? 0;
      if (version != params['p_expected_version']) {
        throw const PostgrestException(
          code: '40001',
          message: 'Time format changed.',
        );
      }
      settings['time_format'] = params['p_format'];
      settings['time_format_version'] = version + 1;
      settings['time_format_operation'] = params['p_operation'];
      remote['settings'] = settings;
      return;
    }
    attempted.add(params);
    final day = (remote['days'] as Json)[params['p_date']] as Json;
    if (params['p_generation'] != day['generation']) {
      throw const PostgrestException(
        code: 'P0001',
        message: 'Queued completion rejected after routine reset.',
      );
    }
    final activity = params['p_activity'] as String;
    final completed = Set<String>.from(day['completed'] as List);
    if (params['p_completed'] == true) {
      completed.add(activity);
    } else {
      completed.remove(activity);
    }
    day['completed'] = completed.toList();
    (day['revisions'] as Map)[activity] = (params['p_revision'] as int) + 1;
  }
}

void main() {
  test(
    'legacy Sunday JSON normalizes without renaming revision activities',
    () {
      final legacy = jsonClone(sample);
      final sunday = legacy.remove('sunday') as Json;
      legacy[Timetable.legacySundayKey] = {
        ...sunday,
        'name': 'Sunday Revision',
      };
      final result = TimetableValidation.inspect(jsonEncode(legacy));
      expect(result.data, isNotNull);
      expect(result.data!.keys, contains('sunday'));
      expect(result.data!.keys, isNot(contains(Timetable.legacySundayKey)));
      expect(result.data!['sunday']['name'], 'Sunday');
      expect(result.data!['sunday']['activities'], sunday['activities']);
      legacy['sunday'] = sunday;
      expect(TimetableValidation.inspect(jsonEncode(legacy)).data, isNull);
      expect(() => Timetable.decode(jsonEncode(legacy)), throwsFormatException);
    },
  );

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  test('Saturday retains ownership until Sunday 4 AM IST', () {
    expect(
      routineDate(dayStart(sunday).subtract(const Duration(minutes: 1))),
      saturday,
    );
    expect(routineDate(dayStart(sunday)), sunday);
    expect(clockTime(dayStart(sunday)), '4:00 AM');
  });

  test('December 12 IST changes routine date at exactly 04:00', () {
    final date = DateTime.utc(2026, 12, 12);
    final yesterday = DateTime.utc(2026, 12, 11);
    for (final (hour, minute, expected) in [
      (0, 0, yesterday),
      (1, 30, yesterday),
      (3, 59, yesterday),
      (4, 0, date),
      (12, 0, date),
    ]) {
      final instant = date
          .add(Duration(hours: hour, minutes: minute))
          .subtract(istOffset);
      expect(routineDate(instant), expected);
    }
  });

  test('sleep, GATE CS and gaming validate and keep their clock durations', () {
    Map<String, dynamic> row(
      String id,
      String start,
      String end,
      String category, {
      bool crosses = false,
    }) => {
      'id': id,
      'name': id,
      'start_time': start,
      'end_time': end,
      'category': category,
      if (crosses) 'crosses_midnight': true,
    };
    final sleep = row('sleep', '04:00', '12:00', 'sleep');
    final gate = row('gate', '23:45', '01:30', 'study', crosses: true);
    final gaming = row('gaming', '01:30', '04:00', 'gaming');
    final routine = {
      'name': 'Test',
      'activities': [
        gaming,
        sleep,
        gate,
        row('fill', '12:00', '23:45', 'personal'),
      ],
    };
    final rows = Timetable.parseRoutine(routine);
    expect(rows.map((activity) => activity.id), [
      'sleep',
      'fill',
      'gate',
      'gaming',
    ]);
    expect(rows.map((activity) => activity.minutes), [480, 705, 105, 150]);
    expect(rows[2].ends(saturday), rows[3].starts(saturday));
    expect(routineDate(rows[3].starts(saturday)), saturday);
    expect(rows[3].ends(saturday), dayStart(sunday));
    expect(clockTime(rows[3].reminder(saturday)), '1:25 AM');
    expect(
      () => Activity.parse({...gaming, 'crosses_midnight': true}),
      throwsFormatException,
    );
    expect(
      () => Activity.parse(row('invalid', '03:59', '04:01', 'study')),
      throwsFormatException,
    );
    final legacy = {
      'name': 'Saved',
      'activities': [row('sleep', '02:00', '10:00', 'sleep')],
    };
    expect(() => Timetable.parseRoutine(legacy), throwsFormatException);
    final saved = Timetable.parseSavedRoutine(legacy).single;
    expect(saved.minutes, 480);
    expect(
      saved.starts(saturday),
      dayStart(saturday).subtract(const Duration(hours: 2)),
    );
  });

  group('Sleep-based timetable boundaries', () {
    Json routine(String sleepStart, String sleepEnd) => {
      'name': 'Test day',
      'activities': [
        {
          'id': 'awake',
          'name': 'Awake',
          'category': 'personal',
          'start_time': sleepEnd,
          'end_time': sleepStart,
        },
        {
          'id': 'rest',
          'name': 'Primary sleep',
          'category': 'sleep',
          'start_time': sleepStart,
          'end_time': sleepEnd,
        },
      ],
    };

    Json combined(String start, String end) => {
      for (final mode in importedModes) mode.key: routine(start, end),
    };

    test('sorts by Sleep start and keeps the final endpoint at 1440', () {
      for (final (start, end, cutoff, duration) in [
        ('04:00', '14:00', 240, 600),
        ('06:00', '15:00', 360, 540),
        ('23:00', '07:00', 1380, 480),
        ('00:00', '09:00', 0, 540),
      ]) {
        final table = Timetable('test', saturday, sunday, combined(start, end));
        final activities = table.routines[Mode.regular]!;
        expect(table.dayStartMinutes, cutoff);
        expect(activities.map((activity) => activity.id), ['rest', 'awake']);
        expect(activities.first.start, 0);
        expect(activities.first.minutes, duration);
        expect(activities.last.end, 1440);
        expect(activities.last.ends(saturday), dayStart(sunday, cutoff));
        expect(Timetable.fromJson(table.toJson()).dayStartMinutes, cutoff);
      }
    });

    test('rejects missing Sleep, duplicate Sleep, gaps and mode conflicts', () {
      Json bad(Object? Function(Json) mutate) {
        final table = combined('06:00', '15:00');
        mutate(table['regular'] as Json);
        return table;
      }

      for (final (table, message) in [
        (
          bad((mode) => mode['activities'].removeLast()),
          'A Sleep activity is required',
        ),
        (
          bad((mode) => mode['activities'][0]['category'] = 'sleep'),
          'primary Sleep',
        ),
        (
          bad((mode) => mode['activities'][0]['start_time'] = '16:00'),
          'Missing time',
        ),
        (
          bad((mode) => mode['activities'][1]['end_time'] = '06:00'),
          'Invalid duration',
        ),
      ]) {
        final inspection = TimetableValidation.inspect(jsonEncode(table));
        expect(inspection.data, isNull);
        expect(inspection.routines[Mode.regular]?.error, contains(message));
      }
      final mismatch = {
        ...combined('06:00', '15:00'),
        'sunday': routine('04:00', '14:00'),
      };
      final inspection = TimetableValidation.inspect(jsonEncode(mismatch));
      expect(inspection.data, isNull);
      expect(inspection.error, contains('Regular Day (06:00)'));
      expect(inspection.error, contains('Sunday (04:00)'));
      expect(() => Timetable.validate(mismatch), throwsFormatException);
    });

    test(
      'switches active version at its own boundary and retains saved activity timing',
      () async {
        var now = dayStart(saturday, 360);
        final repository = MemoryRepository();
        final store = RoutineStore(
          repository,
          autoRefresh: false,
          clock: () => now,
        );
        addTearDown(store.dispose);
        await store.start();
        await store.import(
          Timetable('first', saturday, saturday, combined('06:00', '15:00')),
        );
        await store.import(
          Timetable('second', sunday, sunday, combined('04:00', '14:00')),
        );
        expect(store.today, saturday);
        final first = store.day(saturday);
        await store.toggle(first, first.activities.first, true);

        now = dayStart(sunday, 240).subtract(const Duration(minutes: 1));
        store.tick();
        expect(store.today, saturday);
        expect(
          store.day(saturday).activities.last.status(saturday, now, false),
          ActivityStatus.inProgress,
        );
        now = dayStart(sunday, 240);
        store.tick();
        expect(store.today, sunday);
        expect(store.activeDayStartMinutes, 240);
        expect(
          store.day(saturday).activities.first.starts(saturday),
          dayStart(saturday, 360),
        );
        expect(store.day(saturday).completed, {'rest'});
        expect(store.day(sunday).activities.first.starts(sunday), now);

        final restarted = RoutineStore(
          repository,
          autoRefresh: false,
          clock: () => now,
        );
        addTearDown(restarted.dispose);
        await restarted.start();
        expect(restarted.today, sunday);
        expect(
          restarted.day(saturday).activities.first.starts(saturday),
          dayStart(saturday, 360),
        );
      },
    );
  });

  test('clock formats distinguish midnight, noon and cross-midnight slots', () {
    final start = dayStart(saturday);
    final midnight = start.add(const Duration(hours: 20));
    final noon = start.add(const Duration(hours: 8));
    expect(clockTime(midnight), '12:00 AM');
    expect(clockTime(midnight, ClockFormat.twentyFourHour), '00:00');
    expect(clockTime(noon), '12:00 PM');
    expect(clockTime(noon, ClockFormat.twentyFourHour), '12:00');
    expect(clockTime(start, ClockFormat.twentyFourHour), '04:00');
    final night = Activity.parse({
      'id': 'night',
      'name': 'Night study',
      'category': 'study',
      'start_time': '22:00',
      'end_time': '04:00',
      'crosses_midnight': true,
    });
    expect(night.slot(saturday), '10:00 PM – 4:00 AM');
    expect(night.slot(saturday, ClockFormat.twentyFourHour), '22:00 – 04:00');
    expect(night.ends(saturday), dayStart(sunday));
    expect(
      night.reminder(saturday),
      night.starts(saturday).subtract(reminderLead),
    );
  });

  test(
    'time format is retained offline and a stale edit cannot replace a newer setting',
    () async {
      final repo = MemoryRepository(cloud: true)
        ..remote = {
          'settings': {'theme': 'light'},
          'templates': [],
          'days': {},
        };
      final original = RoutineStore(repo, autoRefresh: false);
      addTearDown(original.dispose);
      await original.start();
      expect(original.clockFormat, ClockFormat.twelveHour);
      repo.connected = false;
      await original.setClockFormat(ClockFormat.twentyFourHour);
      expect(original.clockFormat, ClockFormat.twentyFourHour);
      expect(original.pendingCount, 1);
      final restarted = RoutineStore(repo, autoRefresh: false);
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(restarted.clockFormat, ClockFormat.twentyFourHour);
      repo.connected = true;
      await restarted.refresh();
      expect(restarted.pendingCount, 0);
      expect(repo.remote['settings']['time_format'], '24h');
      expect(repo.remote['settings']['theme'], 'light');
      await original.refresh();
      expect(original.clockFormat, ClockFormat.twentyFourHour);
      repo.connected = false;
      await restarted.setClockFormat(ClockFormat.twelveHour);
      repo.remote['settings']['time_format_version'] = 2;
      repo.remote['settings']['time_format_operation'] = 'newer-remote';
      repo.connected = true;
      await restarted.refresh();
      expect(restarted.pendingCount, 0);
      expect(restarted.clockFormat, ClockFormat.twentyFourHour);
      expect(restarted.issue, contains('another device'));
    },
  );

  test('mode options enforce Sunday defaults and always allow Cheat Day', () {
    expect(Mode.options(saturday), [Mode.regular, Mode.dayOff, Mode.cheatDay]);
    expect(Mode.options(sunday), [Mode.sunday, Mode.cheatDay]);
  });

  test('sample parses into exactly three 24-hour timetables', () {
    final data = Timetable.validate(sample);
    expect(
      data.keys,
      unorderedEquals([Mode.regular, Mode.dayOff, Mode.sunday]),
    );
    expect(
      data.values.map((rows) => rows.fold(0, (sum, a) => sum + a.minutes)),
      [1440, 1440, 1440],
    );
    expect(
      data[Mode.regular]!
          .where((a) => a.study)
          .fold(0, (sum, a) => sum + a.minutes),
      360,
    );
    expect(
      data[Mode.dayOff]!
          .where((a) => a.study)
          .fold(0, (sum, a) => sum + a.minutes),
      420,
    );
  });

  test('rejects malformed JSON, missing routines, and invalid dates', () {
    expect(() => Timetable.decode('[x'), throwsFormatException);
    expect(
      () => Timetable.validate({...sample}..remove('day_off')),
      throwsFormatException,
    );
    expect(
      () => Timetable.validate({...sample, 'cheat_day': {}}),
      throwsFormatException,
    );
    expect(() => timetable(sunday, saturday), throwsFormatException);
  });

  for (final (label, index, changes) in [
    ('invalid time', 0, {'start_time': '25:00'}),
    ('duplicate ID', 1, {'id': 'sleep'}),
    ('overlap', 1, {'start_time': '09:00'}),
    ('negative duration', 1, {'end_time': '08:00'}),
    ('missing crossing flag', 11, {'crosses_midnight': false}),
    ('invalid category', 1, {'category': 'unknown'}),
  ]) {
    test('rejects $label', () {
      final data = jsonClone(sample);
      final activities = (data['regular']['activities'] as List).cast<Json>();
      activities[index].addAll(changes);
      expect(() => Timetable.validate(data), throwsFormatException);
    });
  }

  test(
    'gaming lasts six hours into Sunday and statuses use the same boundaries',
    () {
      final gaming = Timetable.validate(sample)[Mode.regular]!.last;
      expect(gaming.minutes, 360);
      expect(gaming.ends(saturday), dayStart(sunday));
      expect(
        gaming.status(
          saturday,
          gaming.starts(saturday).subtract(const Duration(seconds: 1)),
          false,
        ),
        ActivityStatus.upcoming,
      );
      expect(
        gaming.status(saturday, gaming.starts(saturday), false),
        ActivityStatus.inProgress,
      );
      expect(
        gaming.status(saturday, gaming.ends(saturday), false),
        ActivityStatus.missed,
      );
      expect(
        gaming.status(saturday, gaming.ends(saturday), true),
        ActivityStatus.completed,
      );
    },
  );

  test(
    '4 AM appointment reminder fires at 3:55 AM one routine day earlier',
    () {
      final sleep = Timetable.validate(sample)[Mode.sunday]!.first;
      expect(
        sleep.starts(sunday).difference(sleep.reminder(sunday)),
        const Duration(minutes: 5),
      );
      expect(clockTime(sleep.reminder(sunday)), '3:55 AM');
      expect(routineDate(sleep.reminder(sunday)), saturday);
    },
  );

  test('inclusive date ranges overlap at an endpoint', () {
    final version = timetable(saturday, sunday);
    expect(version.covers(saturday), isTrue);
    expect(version.covers(sunday), isTrue);
    expect(version.overlaps(timetable(sunday, sunday)), isTrue);
    expect(
      version.overlaps(
        timetable(
          sunday.add(const Duration(days: 1)),
          sunday.add(const Duration(days: 1)),
        ),
      ),
      isFalse,
    );
  });

  test('Cheat Day leaves the denominator and study streak unchanged', () {
    final study = Timetable.validate(sample)[Mode.regular]![1];
    final monday = sunday.add(const Duration(days: 1));
    final stats = Performance([
      RoutineDay(saturday, Mode.regular, [study], completed: {study.id}),
      RoutineDay(sunday, Mode.cheatDay, []),
      RoutineDay(monday, Mode.regular, [study], completed: {study.id}),
    ], dayStart(monday));
    expect(stats.completion, 1);
    expect(stats.scheduled, 2);
    expect(stats.streak, 2);
    expect(stats.modeCount(Mode.cheatDay), 1);
    expect(stats.studied, study.minutes * 2);
    expect(Performance([], dayStart(monday)).completion, 0);
  });

  test(
    'demo preserves historical progress, rejects overlap, and resets only today',
    () async {
      var now = dayStart(saturday);
      final repo = MemoryRepository();
      final store = RoutineStore(repo, clock: () => now, autoRefresh: false);
      addTearDown(store.dispose);
      await store.start();
      await store.import(timetable(saturday, sunday));
      final day = store.day(saturday);
      await store.toggle(day, day.activities.first, true);
      await expectLater(
        store.import(timetable(saturday, sunday)),
        throwsStateError,
      );
      now = dayStart(sunday).subtract(const Duration(minutes: 10));
      store.tick();
      final forecast = upcomingReminders(store).first;
      expect(forecast.date, sunday);
      expect(clockTime(forecast.time), '3:55 AM');
      now = dayStart(sunday);
      store.tick();
      final history = store.day(saturday);
      await store.toggle(history, history.activities.first, false);
      expect(store.day(saturday).count, 0);
      final today = store.day(sunday);
      await store.toggle(today, today.activities.first, true);
      final pinned = store.day(sunday);
      expect(pinned.count, 1);
      await store.changeMode(pinned, Mode.cheatDay);
      final rest = store.day(sunday);
      expect(rest.activities, isEmpty);
      expect(rest.generation, pinned.generation + 1);
      expect(rest.count, 0);
      expect(store.day(saturday).count, 0);
      expect(upcomingReminders(store), isEmpty);
      await expectLater(
        store.changeMode(pinned, Mode.sunday),
        throwsStateError,
      );
    },
  );

  test(
    'identical, partial and contained dates are rejected while adjacent dates are allowed',
    () async {
      final store = RoutineStore(
        MemoryRepository(),
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      await store.import(timetable(saturday, sunday));
      final monday = sunday.add(const Duration(days: 1));
      for (final conflict in [
        timetable(saturday, sunday, id: 'identical'),
        timetable(sunday, monday, id: 'partial'),
        timetable(sunday, sunday, id: 'contained'),
      ]) {
        await expectLater(store.import(conflict), throwsStateError);
      }
      await store.import(timetable(monday, monday, id: 'adjacent'));
      expect(store.templateFor(sunday)?.id, 'sample');
      expect(store.templateFor(monday)?.id, 'adjacent');
    },
  );

  test(
    'delete requires an online acknowledgement and discards stale local operations',
    () async {
      final repo = MemoryRepository(cloud: true);
      final first = timetable(saturday, saturday);
      final second = timetable(sunday, sunday, id: 'second');
      repo.remote = {
        'templates': [first.toJson(), second.toJson()],
        'days': {
          dateKey(saturday): {
            'id': 'row',
            'routine_type': 'regular',
            'routine_template_id': first.id,
            'generation': 1,
            'routine_snapshot': sample['regular'],
            'completed': [],
            'revisions': {},
          },
        },
      };
      final store = RoutineStore(
        repo,
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      repo.connected = false;
      final day = store.day(saturday);
      await store.toggle(day, day.activities.first, true);
      await expectLater(
        store.deleteTimetable(first),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Connect to the internet to delete this timetable.',
          ),
        ),
      );
      expect(store.templateFor(saturday)?.id, first.id);
      expect(store.day(saturday).count, 1);
      // Let the failed delete's background refresh finish while still offline.
      await Future<void>.delayed(Duration.zero);
      expect(store.syncing, isFalse);
      repo.connected = true;
      expect(await store.deleteTimetable(first), (days: 1, logs: 1));
      expect(store.templateFor(saturday), isNull);
      expect(store.hasSavedDay(saturday), isFalse);
      expect(store.templateFor(sunday)?.id, second.id);
      expect(store.exportProgress()['pending_completion_changes'], isEmpty);
      expect(repo.attempted, isEmpty);
    },
  );

  test(
    'permanent demo deletion clears historical analytics and survives restart',
    () async {
      final repo = MemoryRepository();
      final routine = timetable(saturday, sunday);
      final retained = timetable(
        sunday.add(const Duration(days: 1)),
        sunday.add(const Duration(days: 2)),
        id: 'retained',
      );
      final historical = saturday.subtract(const Duration(days: 1));
      Json savedDay(String id, Object? template) => {
        'id': id,
        'routine_type': 'regular',
        'routine_template_id': template,
        'routine_snapshot': sample['regular'],
        'generation': 1,
        'completed': ['full_stack'],
      };
      repo.memory = {
        'data': {
          'templates': [routine.toJson(), retained.toJson()],
          'days': {
            dateKey(saturday): savedDay('linked', routine.id),
            dateKey(historical): {
              ...savedDay('orphan', null),
              'historical_template_id': 'deleted-earlier',
            },
          },
          'settings': {'theme': 'light'},
        },
      };
      RoutineStore open() => RoutineStore(
        repo,
        clock: () => dayStart(saturday).add(const Duration(hours: 6)),
        autoRefresh: false,
      );
      final store = open();
      await store.start();
      expect(store.hasSavedDay(historical), isFalse);
      expect(store.historicalAnalytics.total.completed, 1);
      expect(store.day(sunday).activities, isNotEmpty);
      await store.deleteTimetable(routine);
      expect(store.historicalAnalytics.days, isEmpty);
      expect(store.day(sunday).activities, isEmpty);
      expect(store.templates.single.id, retained.id);
      expect(store.light, isTrue);
      store.dispose();
      final restarted = open();
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(restarted.historicalAnalytics.days, isEmpty);
      expect(restarted.hasSavedDay(saturday), isFalse);
      expect(restarted.day(sunday).activities, isEmpty);
      expect(restarted.templates.single.id, retained.id);
      await restarted.deleteTimetable(retained);
      expect(restarted.templates, isEmpty);
    },
  );

  test(
    'past import materializes analytics before any date is opened',
    () async {
      final repo = MemoryRepository();
      final current = DateTime.utc(2026, 12, 17);
      final start = DateTime.utc(2026, 12, 10);
      final end = DateTime.utc(2026, 12, 11);
      final historical = timetable(start, end);
      RoutineStore open() => RoutineStore(
        repo,
        clock: () => dayStart(current),
        autoRefresh: false,
      );
      final store = open();
      await store.start();
      expect(store.historicalAnalytics.days, isEmpty);
      await store.import(historical);
      expect(store.historicalAnalytics.days.map((day) => day.date), [
        start,
        end,
      ]);
      expect(store.historicalAnalytics.total.planned, 8);
      expect(store.historicalAnalytics.total.completed, 0);
      expect(store.historicalAnalytics.total.missed, 8);
      expect(store.hasSavedDay(start), isTrue);
      expect(store.hasSavedDay(end), isTrue);
      final day = store.day(start);
      final study = day.activities.firstWhere(
        (activity) => activity.category == Category.study,
      );
      await store.toggle(day, study, true);
      await expectLater(store.import(historical), throwsStateError);
      expect(store.historicalAnalytics.total.completed, 1);
      final future = current.add(const Duration(days: 1));
      await store.import(timetable(future, future, id: 'future'));
      expect(store.day(future).activities, isNotEmpty);
      expect(store.hasSavedDay(future), isFalse);
      expect(store.historicalAnalytics.total.planned, 8);
      store.dispose();
      final reopened = open();
      addTearDown(reopened.dispose);
      await reopened.start();
      expect(reopened.historicalAnalytics.total.completed, 1);
      expect(reopened.historicalAnalytics.total.missed, 7);
      await reopened.deleteTimetable(historical);
      expect(reopened.historicalAnalytics.days, isEmpty);
    },
  );

  test(
    'cloud import publishes its authoritative snapshot even if the next pull fails',
    () async {
      final date = saturday.subtract(const Duration(days: 1));
      final imported = timetable(date, date, id: 'server-id');
      final repo = MemoryRepository(cloud: true)
        ..importedSnapshot = {
          'templates': [imported.toJson()],
          'days': {
            dateKey(date): {
              'id': 'server-day',
              'routine_template_id': imported.id,
              'routine_type': 'regular',
              'routine_snapshot': sample['regular'],
              'generation': 1,
              'completed': [],
            },
          },
        };
      final store = RoutineStore(
        repo,
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      repo.connected = false;
      await expectLater(
        store.import(imported),
        throwsA(isA<SocketException>()),
      );
      expect(store.templates, isEmpty);
      repo.connected = true;
      repo.snapshotAvailable = false;
      await store.import(imported);
      expect(store.day(date).templateId, 'server-id');
      expect(store.historicalAnalytics.total.planned, 4);
      final persisted = await repo.load();
      expect((persisted['data']['days'] as Map).keys, [dateKey(date)]);
    },
  );

  test(
    'offline queue survives restart and surfaces stale generation rejection',
    () async {
      final repo = MemoryRepository(cloud: true);
      repo.remote = {
        'templates': [timetable(saturday, sunday).toJson()],
        'days': {
          dateKey(saturday): {
            'id': 'row',
            'generation': 1,
            'routine_type': 'regular',
            'routine_snapshot': sample['regular'],
            'completed': [],
            'revisions': {},
          },
        },
      };
      final store = RoutineStore(
        repo,
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      await store.start();
      repo.connected = false;
      final today = store.day(saturday);
      await store.toggle(today, today.activities.first, true);
      expect(store.day(saturday).count, 1);
      expect(store.syncLabel, contains('Pending Sync'));
      store.dispose();
      (repo.remote['days'] as Json)[dateKey(saturday)] = {
        'id': 'row',
        'generation': 2,
        'routine_type': 'cheat_day',
        'completed': [],
      };
      repo.connected = true;
      final restarted = RoutineStore(
        repo,
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(repo.attempted.single['p_generation'], 1);
      expect(restarted.issue, contains('rejected'));
      expect(restarted.day(saturday).activities, isEmpty);
      expect(restarted.exportProgress()['pending_completion_changes'], isEmpty);
    },
  );

  test(
    'cached timetable supports completion before a cloud day is initialized',
    () async {
      final repo = MemoryRepository(cloud: true)..connected = false;
      repo.memory = {
        'data': {
          'templates': [timetable(saturday, sunday).toJson()],
        },
      };
      final store = RoutineStore(
        repo,
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      final today = store.day(saturday);
      expect(today.id, isNull);
      await store.toggle(today, today.activities.first, true);
      expect(store.day(saturday).count, 1);
      final operation =
          (store.exportProgress()['pending_completion_changes'] as List).single;
      expect(operation['p_generation'], 1);
      expect(operation['p_template'], 'sample');
      expect(operation['p_mode'], 'regular');
    },
  );

  test(
    'historical completion survives restart, syncs, and updates analytics',
    () async {
      final repo = MemoryRepository(cloud: true);
      repo.remote = {
        'templates': [timetable(saturday, sunday).toJson()],
        'days': {
          dateKey(saturday): {
            'id': 'past',
            'generation': 1,
            'routine_type': 'regular',
            'routine_template_id': 'sample',
            'routine_snapshot': sample['regular'],
            'completed': <String>[],
            'revisions': <String, int>{},
          },
        },
      };
      final first = RoutineStore(
        repo,
        clock: () => dayStart(sunday),
        autoRefresh: false,
      );
      await first.start();
      repo.connected = false;
      final prior = first.day(saturday);
      final study = prior.activities.firstWhere((activity) => activity.study);
      await first.toggle(prior, study, true);
      final stats = Performance([first.day(saturday)], first.now);
      expect(stats.studied, 120);
      expect(stats.missed, prior.activities.length - 1);
      first.dispose();
      final restarted = RoutineStore(
        repo,
        clock: () => dayStart(sunday),
        autoRefresh: false,
      );
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(restarted.day(saturday).count, 1);
      repo.connected = true;
      await restarted.refresh();
      expect(repo.attempted.single['p_date'], dateKey(saturday));
      expect(restarted.day(saturday).count, 1);
      await restarted.toggle(restarted.day(saturday), study, false);
      expect(restarted.day(saturday).count, 0);
      expect(repo.attempted.last['p_revision'], 1);
    },
  );

  test(
    'future dates reject completion and historical modes remain immutable',
    () async {
      final store = RoutineStore(
        MemoryRepository(),
        clock: () => dayStart(saturday),
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      await store.import(timetable(saturday, sunday));
      final future = store.day(sunday);
      await store.toggle(future, future.activities.first, true);
      expect(store.day(sunday).completed, isEmpty);
      expect(store.hasSavedDay(sunday), isFalse);
      final friday = saturday.subtract(const Duration(days: 1));
      await store.import(timetable(friday, friday, id: 'earlier'));
      final history = store.day(friday);
      expect(history.templateId, 'earlier');
      expect(store.day(saturday).templateId, 'sample');
      await expectLater(
        store.changeMode(history, Mode.dayOff),
        throwsStateError,
      );
      expect(store.day(friday).mode, Mode.regular);
    },
  );

  test('subjects combine revision, repeated sessions and canonical colors', () {
    final routines = Timetable.validate(sample);
    final regular = routines[Mode.regular]!;
    final revision = routines[Mode.sunday]!;
    final custom = Activity(
      'design',
      'Interface Design',
      0,
      30,
      Category.study,
    );
    final stats = Performance([
      RoutineDay(
        saturday,
        Mode.regular,
        [...regular, custom, custom],
        completed: {'full_stack'},
      ),
      RoutineDay(
        sunday,
        Mode.sunday,
        revision,
        completed: {'full_stack_revision'},
      ),
      RoutineDay(sunday.add(const Duration(days: 1)), Mode.regular, regular),
    ], dayStart(sunday));
    expect(stats.subjects[StudySubject.fullStack], (planned: 240, done: 240));
    expect(stats.subjects.keys, StudySubject.values);
    expect(studySubject('Interface Design'), isNull);
    expect(stats.planned, 13 * 60);
    final scheme = routineTheme(Brightness.dark).colorScheme;
    expect(
      subjectColor('Full Stack Revision', scheme),
      subjectColor('Full Stack', scheme),
    );
    expect(
      subjectColor('Interface Design', scheme),
      subjectColor('interface design', scheme),
    );
  });

  test('subject totals follow the timetable across modes and midnight', () {
    final overnight = Activity.parse({
      'id': 'gate_study',
      'name': 'GATE CS Study',
      'start_time': '23:45',
      'end_time': '01:30',
      'category': 'study',
      'crosses_midnight': true,
    });
    const shared = [
      Activity(
        'project',
        'full-stack PROJECT (session 2)',
        600,
        660,
        Category.study,
      ),
      Activity(
        'fs_revision',
        'Full Stack Revision',
        360,
        375,
        Category.revision,
      ),
      Activity('fs_1', 'Full Stack Study — Part 1', 375, 450, Category.study),
      Activity(
        'fs_2',
        ' Full  Stack Study – Part 2 ',
        480,
        570,
        Category.study,
      ),
    ];
    final days = [
      for (final mode in [Mode.regular, Mode.dayOff, Mode.sunday])
        RoutineDay(
          saturday.add(Duration(days: mode.index)),
          mode,
          [
            ...shared,
            const Activity(
              'dsa_revision',
              'DSA Revision',
              960,
              975,
              Category.revision,
            ),
            Activity(
              'dsa_study',
              'DSA Study',
              975,
              mode == Mode.regular ? 1020 : 1080,
              Category.study,
            ),
            const Activity(
              'gate_revision',
              'GATE-CS Revision',
              1170,
              1185,
              Category.revision,
            ),
            overnight,
          ],
          completed: {'fs_revision', 'fs_1', 'gate_study'},
        ),
    ];
    final now = dayStart(days.last.date);
    for (final day in days) {
      final stats = Performance([day], now);
      final dsa = day.mode == Mode.regular ? 60 : 120;
      expect(stats.subjects.keys, StudySubject.values);
      expect(stats.subjects.values.toList(), [
        (planned: 180, done: 90),
        (planned: 60, done: 0),
        (planned: dsa, done: 0),
        (planned: 120, done: 105),
      ]);
      expect(stats.planned, 360 + dsa);
      expect(stats.studied, 195);
      expect(stats.completed, 3);
      expect(day.completed, {'fs_revision', 'fs_1', 'gate_study'});
    }
    final period = Performance(days, now);
    expect(period.subjects[StudySubject.fullStack], (planned: 540, done: 270));
    expect(period.planned, 23 * 60);
    expect(period.studied, 3 * 195);
    final empty = Performance([RoutineDay(saturday, Mode.regular, [])], now);
    expect(empty.subjects, isEmpty);
    expect(empty.planned, 0);
    expect(empty.studied, 0);
  });

  test(
    'overlap validation is half-open and catches cross-midnight intersections',
    () {
      Map<String, dynamic> activity(
        String id,
        String start,
        String end, {
        bool crosses = false,
      }) => {
        'id': id,
        'name': id,
        'category': 'study',
        'start_time': start,
        'end_time': end,
        if (crosses) 'crosses_midnight': true,
      };
      final overnight = activity('gaming', '22:00', '02:00', crosses: true);
      for (final second in [
        activity('late', '23:00', '01:00', crosses: true),
        activity('contained', '01:00', '01:30'),
        activity('duplicate', '22:00', '02:00', crosses: true),
      ]) {
        expect(
          () => Timetable.parseRoutine({
            'name': 'Regular Day',
            'activities': [
              {...activity('sleep', '04:00', '10:00'), 'category': 'sleep'},
              overnight,
              second,
            ],
          }),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('gaming'),
            ),
          ),
        );
      }
      final adjacent = [
        {...activity('sleep', '04:00', '10:00'), 'category': 'sleep'},
        activity('first', '10:00', '12:00'),
        activity('second', '12:00', '04:00', crosses: true),
      ];
      expect(
        Timetable.validate({
          for (final mode in importedModes)
            mode.key: {'name': mode.label, 'activities': adjacent},
        }).length,
        3,
      );
      expect(
        () => Activity.parse(activity('zero', '02:00', '02:00', crosses: true)),
        throwsFormatException,
      );
    },
  );

  test('compact duration formatting uses only nonzero units', () {
    for (final (minutes, label) in [
      (0, '0m'),
      (5, '5m'),
      (30, '30m'),
      (60, '1h'),
      (75, '1h 15m'),
      (90, '1h 30m'),
      (120, '2h'),
      (480, '8h'),
      (720, '12h'),
    ]) {
      expect(formatDuration(minutes), label);
    }
  });

  test('version details use inclusive days and stored activity totals', () {
    final version = timetable(saturday, sunday);
    expect(version.coveredDays, 2);
    expect(version.activityCount, 32);
    expect(version.routines.length, 3);
    expect(version.daysRemainingOn(saturday), 2);
    expect(version.daysRemainingOn(sunday), 1);
    expect(
      version.statusOn(saturday.subtract(const Duration(days: 1))),
      TimetableStatus.upcoming,
    );
    expect(version.statusOn(sunday), TimetableStatus.active);
    expect(
      version.statusOn(sunday.add(const Duration(days: 1))),
      TimetableStatus.expired,
    );
  });

  test(
    'today reminders exclude past times and the next routine even before its boundary',
    () async {
      var now = dayStart(saturday).add(const Duration(hours: 8));
      final store = RoutineStore(
        MemoryRepository(),
        clock: () => now,
        autoRefresh: false,
      );
      addTearDown(store.dispose);
      await store.start();
      await store.import(timetable(saturday, sunday));
      final timeline = alarmTimeline(store);
      expect(timeline.first.date, saturday);
      expect(timeline.first.activity.category, isNot(Category.sleep));
      expect(timeline.where((item) => item.date == sunday), [timeline.last]);
      expect(timeline.last.activity.category, Category.sleep);
      expect(
        timeline.map((item) => item.time),
        orderedEquals(timeline.map((item) => item.time).toList()..sort()),
      );
      final list = upcomingTodayReminders(store);
      expect(list, isNotEmpty);
      expect(
        list.every((item) => item.date == saturday && item.time.isAfter(now)),
        isTrue,
      );
      expect(
        list.map((item) => item.time),
        orderedEquals(list.map((item) => item.time).toList()..sort()),
      );
      now = dayStart(sunday).subtract(const Duration(minutes: 6));
      store.tick();
      expect(upcomingTodayReminders(store), isEmpty);
      expect(upcomingReminders(store).first.date, sunday);
      expect(clockTime(upcomingReminders(store).first.time), '3:55 AM');
      now = dayStart(sunday);
      store.tick();
      expect(
        upcomingTodayReminders(store).every((item) => item.date == sunday),
        isTrue,
      );
      expect(
        upcomingTodayReminders(
          store,
        ).any((item) => item.activity.id == 'sleep'),
        isFalse,
      );
      await store.changeMode(store.day(sunday), Mode.cheatDay);
      expect(upcomingTodayReminders(store), isEmpty);
    },
  );

  test(
    'live validation detects only structural root keys in incomplete input',
    () {
      final result = TimetableValidation.inspect(
        '{"regular":{"name":"day_off","object":{"sunday":',
      );
      expect(result.syntax, JsonSyntax.incomplete);
      expect(result.detected, 1);
      expect(result.routines[Mode.regular]?.state, RoutineCheck.incomplete);
      expect(result.routines[Mode.dayOff]?.state, RoutineCheck.missing);
      expect(result.data, isNull);
      final more = TimetableValidation.inspect(
        '{"regular":{},"day_off":{},"sunday":',
      );
      expect(more.detected, 3);
      expect(
        more.routines.values.every(
          (routine) => routine.state == RoutineCheck.incomplete,
        ),
        isTrue,
      );
      expect(TimetableValidation.inspect('').syntax, JsonSyntax.waiting);
      expect(
        TimetableValidation.inspect('{"regular": BAD}').syntax,
        JsonSyntax.invalid,
      );
    },
  );

  test('live validation requires all three structurally valid routines', () {
    final valid = TimetableValidation.inspect(jsonEncode(sample));
    expect(valid.data, isNotNull);
    expect(valid.routines[Mode.regular]?.count, 12);
    expect(valid.routines[Mode.sunday]?.count, 8);
    final missing = TimetableValidation.inspect(
      jsonEncode({...sample}..remove('day_off')),
    );
    expect(missing.detected, 2);
    expect(missing.data, isNull);
    final extra = TimetableValidation.inspect(
      jsonEncode({...sample, 'cheat_day': {}}),
    );
    expect(extra.error, contains('cheat_day'));
    expect(extra.data, isNull);
    final duplicate = TimetableValidation.inspect(
      jsonEncode(sample).replaceFirst('{', '{"regular":{},'),
    );
    expect(duplicate.routines[Mode.regular]?.state, RoutineCheck.invalid);
    expect(duplicate.data, isNull);
  });

  test(
    'live activity errors identify invalid arrays, IDs, time and overlap',
    () {
      final invalid = jsonClone(sample);
      invalid['regular']['activities'] = [];
      final empty = TimetableValidation.inspect(jsonEncode(invalid));
      expect(empty.routines[Mode.regular]?.error, contains('needs activities'));
      for (final (index, field, value, expected) in [
        (1, 'id', 'sleep', 'Duplicate activity ID'),
        (
          1,
          'start_time',
          'invalid',
          'Activity full_stack: Times must use HH:mm',
        ),
        (1, 'start_time', '09:00', 'overlaps'),
      ]) {
        final data = jsonClone(sample);
        data['regular']['activities'][index][field] = value;
        final result = TimetableValidation.inspect(jsonEncode(data));
        expect(result.routines[Mode.regular]?.state, RoutineCheck.invalid);
        expect(result.routines[Mode.regular]?.error, contains(expected));
        expect(result.data, isNull);
      }
    },
  );
}
