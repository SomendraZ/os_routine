import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:routine_os/services/reminders.dart';
import 'package:routine_os/data/repository.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:routine_os/state/routine_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'changing clock format replaces future reminder text at the same trigger time',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final date = routineDate(DateTime.now()).add(const Duration(days: 2));
      final store = RoutineStore(
        RoutineRepository(SharedPreferencesAsync(), null, 'demo'),
        autoRefresh: false,
        clock: () => dayStart(date),
      );
      final reminders = Reminders(() {});
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        reminders.dispose();
        store.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });
      await store.start();
      await store.import(
        Timetable('future', date, date, {
          for (final mode in [Mode.regular, Mode.dayOff, Mode.sunday])
            mode.key: {
              'name': mode.label,
              'activities': [
                {
                  'id': 'sleep',
                  'name': 'Sleep',
                  'category': 'sleep',
                  'start_time': '04:00',
                  'end_time': '12:00',
                },
                {
                  'id': 'personal',
                  'name': 'Personal time',
                  'category': 'personal',
                  'start_time': '12:00',
                  'end_time': '22:00',
                },
                {
                  'id': 'break',
                  'name': 'Break',
                  'category': 'break',
                  'start_time': '02:00',
                  'end_time': '04:00',
                },
                {
                  'id': 'night',
                  'name': 'Night study',
                  'category': 'study',
                  'start_time': '22:00',
                  'end_time': '02:00',
                  'crosses_midnight': true,
                },
              ],
            },
        }),
      );
      await store.updateSettings({
        'activity_reminders': {
          'sleep': false,
          'personal': false,
          'break': false,
        },
      });
      final pending = <int, Map>{};
      var scheduled = 0;
      var cancelled = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'areNotificationsEnabled':
          case 'canScheduleExactNotifications':
          case 'initialize':
            return true;
          case 'getNotificationAppLaunchDetails':
            return null;
          case 'pendingNotificationRequests':
            return pending.values.toList();
          case 'zonedSchedule':
            final arguments = call.arguments as Map;
            pending[arguments['id'] as int] = arguments;
            scheduled++;
            return null;
          case 'cancel':
            pending.remove((call.arguments as Map)['id']);
            cancelled++;
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });

      await reminders.reconcile(store);
      final original = pending.values.single;
      expect(original['body'], contains('10:00 PM – 2:00 AM'));
      expect(original['scheduledDateTime'], isNotNull);
      final before = reminderPlanKey(store);
      await store.setClockFormat(ClockFormat.twentyFourHour);
      expect(reminderPlanKey(store), isNot(before));
      await reminders.reconcile(store);
      expect(pending.values.single['body'], contains('22:00 – 02:00'));
      expect(
        pending.values.single['scheduledDateTime'],
        original['scheduledDateTime'],
      );
      expect(cancelled, 1);
      await reminders.reconcile(store);
      expect(pending, hasLength(1));
      expect(scheduled, 2);
      final version = store.templates.single;
      final next = date.add(const Duration(days: 1));
      await store.import(Timetable('retained', next, next, version.json));
      await reminders.reconcile(store);
      expect(pending, hasLength(2));
      final retained = pending.values.singleWhere(
        (request) => (request['payload'] as String).contains(dateKey(next)),
      );
      await store.deleteTimetable(version);
      await reminders.reconcile(store);
      expect(pending.values.single, retained);
      expect(cancelled, 2);
      await reminders.reconcile(store);
      expect(scheduled, 3);
    },
  );

  test(
    'permission status stays independent and reminder failures can retry',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final reminders = Reminders(() {});
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        reminders.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      var initializationFails = true;
      var pendingLookupFails = true;
      var exactAllowed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'areNotificationsEnabled':
            return true;
          case 'canScheduleExactNotifications':
            return exactAllowed;
          case 'initialize':
            if (initializationFails) {
              throw PlatformException(code: 'invalid_icon');
            }
            return true;
          case 'getNotificationAppLaunchDetails':
            return null;
          case 'pendingNotificationRequests':
            if (pendingLookupFails) {
              throw PlatformException(code: 'pending_error');
            }
            return <Object>[];
          default:
            throw MissingPluginException(call.method);
        }
      });

      await reminders.reconcile(null);
      expect(reminders.allowed, isTrue);
      expect(reminders.exact, isFalse);
      expect(reminders.initializationError, isNotNull);
      expect(reminders.permissionError, isNull);
      expect(reminders.schedulingError, isNull);

      initializationFails = false;
      exactAllowed = true;
      await reminders.reconcile(null);
      expect(reminders.exact, isTrue);
      expect(reminders.initializationError, isNull);
      expect(reminders.schedulingError, isNotNull);

      pendingLookupFails = false;
      await reminders.reconcile(null);
      expect(reminders.schedulingError, isNull);
    },
  );
}
