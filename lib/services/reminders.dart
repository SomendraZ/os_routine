import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import '../domain/routine.dart';
import '../state/routine_store.dart';

typedef Reminder = ({DateTime date, Activity activity, DateTime time});

Iterable<Reminder> _reminderPlan(
  RoutineStore store, {
  int from = 0,
  int days = 7,
  bool includeDisabled = false,
}) sync* {
  if (!store.enabled && !includeDisabled) return;
  for (var offset = from; offset < days; offset++) {
    final date = store.today.add(Duration(days: offset));
    for (final activity in store.day(date).activities) {
      if (includeDisabled || store.reminderEnabled(activity.id)) {
        yield (date: date, activity: activity, time: activity.reminder(date));
      }
    }
  }
}

List<Reminder> upcomingReminders(
  RoutineStore store, {
  bool includeDisabled = false,
}) => _reminderPlan(
  store,
  includeDisabled: includeDisabled,
).where((reminder) => reminder.time.isAfter(store.now)).toList();

List<Reminder> upcomingTodayReminders(
  RoutineStore store, {
  bool includeDisabled = false,
}) =>
    _reminderPlan(
        store,
        days: 1,
        includeDisabled: includeDisabled,
      ).where((reminder) => reminder.time.isAfter(store.now)).toList()
      ..sort((a, b) => a.time.compareTo(b.time));

/// The display cycle starts after today's primary sleep and ends at the
/// primary sleep of the next applicable routine day.
List<Reminder> alarmTimeline(RoutineStore store) {
  final today = store.today;
  final tomorrow = today.add(const Duration(days: 1));
  final current = store.day(today).activities;
  final next = store.day(tomorrow).activities;
  final sleep = _primarySleep(current);
  final nextSleep = _primarySleep(next);
  final wake = sleep?.ends(today);

  return [
    for (final activity in current)
      if (wake == null || !activity.starts(today).isBefore(wake))
        (date: today, activity: activity, time: activity.reminder(today)),
    if (nextSleep != null)
      (date: tomorrow, activity: nextSleep, time: nextSleep.reminder(tomorrow)),
  ]..sort((a, b) => a.time.compareTo(b.time));
}

Activity? _primarySleep(List<Activity> activities) {
  final sleep = activities.where(
    (activity) => activity.category == Category.sleep,
  );
  return sleep.length == 1 ? sleep.single : null;
}

String reminderPlanKey(RoutineStore store) => jsonEncode([
  store.enabled,
  store.sound,
  store.vibration,
  for (final reminder in _reminderPlan(store, from: -1))
    _reminderKey(store, reminder),
]);

List<Object> _reminderKey(
  RoutineStore store,
  Reminder reminder, [
  ClockFormat? format,
]) => [
  store.repository.owner,
  dateKey(reminder.date),
  store.day(reminder.date).mode.key,
  reminder.time.millisecondsSinceEpoch,
  reminder.activity.id,
  reminder.activity.name,
  reminder.activity.end,
  (format ?? store.clockFormat).key,
];

class Reminders extends ChangeNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  final VoidCallback openHome;
  Reminders(this.openHome);
  static bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  AndroidFlutterLocalNotificationsPlugin get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()!;
  bool? allowed;
  bool? exact;
  String? permissionError;
  String? initializationError;
  String? schedulingError;
  bool _requesting = false;
  Future<void> _work = Future.value();
  Future<void>? _initializing;
  bool _disposed = false;

  void _log(String operation, Object error, StackTrace stack) {
    debugPrint('RoutineOS reminders: $operation: $error\n$stack');
  }

  Future<void> _ensureInitialized() async {
    try {
      await (_initializing ??= _initialize());
      initializationError = null;
    } catch (error, stack) {
      _initializing = null;
      initializationError = 'Android reminders could not be initialized.';
      _log('Initialize notifications', error, stack);
      rethrow;
    }
  }

  Future<void> _initialize() async {
    tz_data.initializeTimeZones();
    final initialized = await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_routine_reminder'),
      ),
      onDidReceiveNotificationResponse: (_) => openHome(),
    );
    if (initialized != true) {
      throw StateError('Android notification plugin did not initialize');
    }
    try {
      if ((await _plugin.getNotificationAppLaunchDetails())
              ?.didNotificationLaunchApp ??
          false) {
        openHome();
      }
    } catch (error, stack) {
      _log('Read notification launch details', error, stack);
    }
  }

  Future<void> _refreshPermissions() async {
    final errors = <String>[];
    try {
      allowed =
          await _android.areNotificationsEnabled() ??
          (throw StateError('Missing notification permission result'));
    } catch (error, stack) {
      allowed = null;
      errors.add('Could not check Android notification permission.');
      _log('Check notification permission', error, stack);
    }
    try {
      exact =
          await _android.canScheduleExactNotifications() ??
          (throw StateError('Missing exact alarm permission result'));
    } catch (error, stack) {
      exact = null;
      errors.add('Could not check Android exact alarm access.');
      _log('Check exact alarm access', error, stack);
    }
    permissionError = errors.isEmpty ? null : errors.join(' ');
  }

  Future<String?> request(
    RoutineStore store, {
    required bool exactAlarm,
  }) async {
    if (!android || _requesting) return null;
    _requesting = true;
    String? message;
    try {
      if (exactAlarm && exact == false) {
        await _android.requestExactAlarmsPermission();
      } else if (!exactAlarm && allowed == false) {
        await _android.requestNotificationsPermission();
      }
    } catch (error, stack) {
      message =
          'Could not request Android permissions. Open Android Settings to update them.';
      _log('Request Android permissions', error, stack);
    } finally {
      _requesting = false;
      if (!_disposed) await reconcile(store);
    }
    return message;
  }

  NotificationDetails _details(bool sound, bool vibration) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          'routine_reminders_${sound ? 1 : 0}${vibration ? 1 : 0}',
          'Routine reminders',
          icon: 'ic_routine_reminder',
          playSound: sound,
          enableVibration: vibration,
          importance: Importance.high,
          priority: Priority.high,
        ),
      );

  Future<String?> sendTest(RoutineStore store) async {
    if (!android || !store.enabled) return 'Activity reminders are off.';
    await _refreshPermissions();
    try {
      if (allowed != true) {
        return permissionError ?? 'Allow Android notifications to send a test.';
      }
      try {
        await _ensureInitialized();
      } catch (_) {
        return initializationError;
      }
      await _plugin.show(
        0,
        'RoutineOS test notification',
        'Activity reminder notifications are working.',
        _details(store.sound, store.vibration),
        payload: 'routineos_test',
      );
      return null;
    } catch (error, stack) {
      _log('Send test notification', error, stack);
      return 'Could not send the test notification.';
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> reconcile(RoutineStore? store) {
    if (!android) return Future.value();
    _work = _work.then((_) async {
      if (_disposed) return;
      try {
        await _refreshPermissions();
        try {
          await _ensureInitialized();
        } catch (_) {
          return;
        }
        if (_disposed ||
            (store?.loading ?? false) ||
            (store?.disposed ?? false)) {
          return;
        }
        if (store != null && store.enabled && allowed == null) {
          await _cancelRemovedReminders(store);
          return;
        }
        try {
          await _schedule(store, useExact: exact == true);
        } on PlatformException catch (error, stack) {
          if (exact != true || error.code != 'exact_alarms_not_permitted') {
            rethrow;
          }
          _log('Exact alarm access changed during scheduling', error, stack);
          await _refreshPermissions();
          if (exact == true || allowed == null) rethrow;
          await _schedule(store, useExact: false);
        }
        schedulingError = null;
      } catch (error, stack) {
        schedulingError =
            'Android reminders could not be scheduled or updated.';
        _log('Reconcile scheduled notifications', error, stack);
      } finally {
        if (!_disposed) notifyListeners();
      }
    });
    return _work;
  }

  Future<void> _cancelRemovedReminders(RoutineStore store) async {
    final active = {
      for (final reminder in _reminderPlan(store, from: -1))
        jsonEncode(_reminderKey(store, reminder).take(7).toList()),
    };
    for (final request in await _plugin.pendingNotificationRequests()) {
      final payload = request.payload;
      if (payload == null) continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(payload);
      } on FormatException {
        continue;
      }
      // Ignore clock format and scheduling options while permissions are unknown.
      if (decoded is List &&
          decoded.length >= 10 &&
          decoded.first == store.repository.owner &&
          !active.contains(jsonEncode(decoded.take(7).toList()))) {
        await _plugin.cancel(request.id);
      }
    }
  }

  Future<void> _schedule(RoutineStore? store, {required bool useExact}) async {
    final sound = store?.sound ?? false;
    final vibration = store?.vibration ?? false;
    final now = store?.now ?? DateTime.now().toUtc();
    final format = store?.clockFormat ?? ClockFormat.twelveHour;
    final desired = <String, Reminder>{};
    final delayedKeys = <String, String>{};
    if (store != null && allowed == true) {
      // Keep approximate alarms that may still be delivered after their
      // nominal time. Only future reminders can be rescheduled.
      for (final reminder in _reminderPlan(store, from: -1)) {
        final parts = _reminderKey(store, reminder, format);
        final key = jsonEncode([...parts, sound, vibration, useExact]);
        desired[key] = reminder;
        if (!reminder.time.isAfter(now)) {
          final base = parts.take(parts.length - 1);
          delayedKeys[jsonEncode([...base, sound, vibration, useExact])] = key;
          for (final oldFormat in ClockFormat.values) {
            delayedKeys[jsonEncode([
                  ...base,
                  oldFormat.key,
                  sound,
                  vibration,
                  useExact,
                ])] =
                key;
          }
        }
      }
    }
    final pending = await _plugin.pendingNotificationRequests();
    final ids = <int>{};
    final retained = <String>{};
    for (final request in pending) {
      final payload = request.payload;
      final key = desired.containsKey(payload) ? payload : delayedKeys[payload];
      if (key != null && retained.add(key)) {
        ids.add(request.id);
      } else {
        await _plugin.cancel(request.id);
      }
    }
    final zone = tz.getLocation('Asia/Kolkata');
    final details = _details(sound, vibration);
    var nextId = 1;
    for (final entry in desired.entries) {
      if (ids.length >= 200) break;
      final reminder = entry.value;
      if (retained.contains(entry.key) ||
          !reminder.time.isAfter(now) ||
          !reminder.time.isAfter(DateTime.now().toUtc())) {
        continue;
      }
      while (ids.contains(nextId)) {
        nextId++;
      }
      await _plugin.zonedSchedule(
        nextId,
        'RoutineOS · Upcoming: ${reminder.activity.name}',
        'Starting in ${formatDuration(reminderLead.inMinutes)}. ${reminder.activity.slot(reminder.date, format)} · ${displayDate(reminder.date)}',
        tz.TZDateTime.from(reminder.time, zone),
        details,
        androidScheduleMode: useExact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: entry.key,
      );
      ids.add(nextId);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
