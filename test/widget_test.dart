import 'dart:async';
import 'dart:io';
import 'package:fl_chart/fl_chart.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:routine_os/features/dashboard.dart';
import 'package:routine_os/state/routine_store.dart';
import 'package:provider/provider.dart';
import 'package:routine_os/features/home.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:routine_os/app.dart';
import 'package:routine_os/features/auth.dart';
import 'package:routine_os/theme/routine_theme.dart';
import 'package:routine_os/theme/subjects.dart';
import 'package:routine_os/theme/brand.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:routine_os/data/repository.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final day = DateTime.utc(2026, 12, 12);
const localDemo = 'Local demo. Your data stays on this device.';

Future<void> start(
  WidgetTester tester, {
  bool sample = false,
  DateTime? today,
  DateTime? now,
  List<Timetable>? versions,
  Json? savedDays,
  String? theme,
}) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final storage = SharedPreferencesAsync();
  if (versions != null) {
    await RoutineRepository(storage, null, 'demo').save({
      'data': {
        'templates': versions.map((item) => item.toJson()).toList(),
        'days': ?savedDays,
      },
    });
  } else if (sample) {
    final source = File(
      'assets/templates/default_routines.json',
    ).readAsStringSync();
    await RoutineRepository(storage, null, 'demo').save({
      'data': {
        'templates': [
          Timetable(
            'test',
            day,
            day.add(const Duration(days: 7)),
            Timetable.decode(source),
          ).toJson(),
        ],
      },
    });
  }
  if (theme != null) {
    final repo = RoutineRepository(storage, null, 'demo');
    final cached = await repo.load();
    final data = cached['data'] as Json? ?? {};
    await repo.save({
      ...cached,
      'data': {
        ...data,
        'settings': {'theme': theme},
      },
    });
  }
  await tester.pumpWidget(
    RoutineApp(
      storage: storage,
      clock: () => now ?? dayStart(today ?? day).add(const Duration(hours: 8)),
      autoRefresh: false,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void expectMondayGrid(
  WidgetTester tester,
  Finder calendar,
  List<String> headers,
) {
  Finder texts(String value) =>
      find.descendant(of: calendar, matching: find.text(value));
  final columns = [
    for (final (index, header) in headers.indexed)
      tester.getCenter(
        texts(
          header,
        ).at(headers.take(index).where((item) => item == header).length),
      ),
  ];
  for (final (index, header) in columns.indexed) {
    final date = tester.getCenter(texts('${7 + index}').first);
    expect(date.dx, closeTo(header.dx, 1));
    expect(date.dy, greaterThan(header.dy));
    if (index > 0) expect(header.dx, greaterThan(columns[index - 1].dx));
  }
}

Future<void> pickDate(WidgetTester tester, String label, String date) async {
  await tapVisible(tester, find.text(label));
  await finishDate(tester, date);
}

Future<void> finishDate(WidgetTester tester, String date) async {
  await tester.tap(
    find
        .descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text(date),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

Timetable version(String id, int first, int last, String prefix) {
  final data = Timetable.decode(
    File('assets/templates/default_routines.json').readAsStringSync(),
  );
  for (final mode in [Mode.regular, Mode.dayOff, Mode.sunday]) {
    data[mode.key]['activities'][0]['name'] = '$prefix ${mode.key}';
  }
  return Timetable(
    id,
    DateTime.utc(2026, 12, first),
    DateTime.utc(2026, 12, last),
    data,
  );
}

class RecordingSharePlatform extends SharePlatform {
  ShareParams? last;
  @override
  Future<ShareResult> share(ShareParams params) async {
    last = params;
    return const ShareResult('test', ShareResultStatus.success);
  }
}

void main() {
  testWidgets('calendar legend centers all labels on one line at 320 px', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester, sample: true);
    await tapVisible(
      tester,
      find.widgetWithText(NavigationDestination, 'Calendar'),
    );
    final calendar = find.byType(TableCalendar<void>);
    expect(
      tester.widget<TableCalendar<void>>(calendar).startingDayOfWeek,
      StartingDayOfWeek.monday,
    );
    expectMondayGrid(tester, calendar, const [
      'Mon',
      'Tue',
      'Wed',
      'Thu',
      'Fri',
      'Sat',
      'Sun',
    ]);
    final legend = find.byKey(const ValueKey('routine-legend'));
    final labels = [
      for (final mode in Mode.values)
        tester.getRect(
          find.descendant(of: legend, matching: find.text(mode.label)),
        ),
    ];
    expect(labels.map((label) => label.center.dy).toSet(), hasLength(1));
    expect((labels.first.left + labels.last.right) / 2, closeTo(164, 4));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    await tester.pumpAndSettle();
    for (final mode in Mode.values) {
      expect(
        find.descendant(of: legend, matching: find.text(mode.label)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'clock selection updates Settings, Home, Calendar and timetable preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 950);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await start(tester, sample: true);
      Finder destination(String name) =>
          find.widgetWithText(NavigationDestination, name);
      await tapVisible(tester, destination('Settings'));
      expect(find.text('Timezone'), findsNothing);
      expect(find.text('Time format'), findsOneWidget);
      expect(find.text('Starts at 4:00 AM'), findsOneWidget);
      await tapVisible(tester, find.text('24h'));
      expect(find.text('24-hour format'), findsOneWidget);
      expect(find.text('Starts at 04:00'), findsOneWidget);
      await tapVisible(tester, find.text('Routine Manager'));
      await tapVisible(tester, find.text('View Timetable'));
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining(RegExp(r'\b\d\d:\d\d\s+–')),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining(RegExp(r'\b(?:AM|PM)\b')),
        ),
        findsNothing,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapVisible(tester, destination('Home'));
      expect(find.text('12:00 IST'), findsOneWidget);
      await tapVisible(tester, destination('Calendar'));
      expect(find.textContaining(RegExp(r'\b\d\d:\d\d\s+–')), findsWidgets);
      final saved = await RoutineRepository(
        SharedPreferencesAsync(),
        null,
        'demo',
      ).load();
      expect(saved['data']['settings']['time_format'], '24h');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'JSON import validates dates and routines, then waits for confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1050);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? clipboard;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await start(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Import Timetable'));
      await tester.pumpAndSettle();
      expect(find.text('Use default timetable'), findsNothing);
      await tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Import Timetable'),
      );
      final editor = find.byType(TextField);
      final preview = find.widgetWithText(FilledButton, 'Validate & Preview');
      expect(tester.widget<TextField>(editor).controller!.text, isEmpty);
      expect(tester.widget<TextField>(editor).decoration!.hintText, isNull);
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      await tapVisible(tester, find.text('Copy JSON Syntax'));
      expect(find.text('JSON syntax copied.'), findsOneWidget);
      final example = Timetable.decode(clipboard!);
      expect(example.keys, ['regular', 'day_off', 'sunday']);
      for (final activities in Timetable.validate(example).values) {
        expect(activities.first.category, Category.sleep);
        expect(activities.first.dayStartMinutes, 360);
        expect(activities.last.end, Duration.minutesPerDay);
      }
      expect(tester.widget<TextField>(editor).controller!.text, isEmpty);

      await tester.enterText(editor, '{"regular":');
      await tester.pump(const Duration(milliseconds: 299));
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      await tester.pump(const Duration(milliseconds: 2));
      expect(find.text('1/3 detected'), findsOneWidget);
      expect(find.text('Incomplete JSON'), findsOneWidget);
      await tester.enterText(editor, '{"regular": BAD}');
      await tester.pump(const Duration(milliseconds: 301));
      expect(find.text('Invalid JSON'), findsOneWidget);
      final sample = File(
        'assets/templates/default_routines.json',
      ).readAsStringSync();
      await tester.enterText(editor, sample);
      await tester.pump(const Duration(milliseconds: 301));
      expect(find.text('3/3 detected'), findsOneWidget);
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      final startButton = find.widgetWithText(InkWell, 'Start date');
      final endButton = find.widgetWithText(InkWell, 'End date');
      final decoratedStart = find.descendant(
        of: startButton,
        matching: find.byType(InputDecorator),
      );
      final decoration = tester
          .widget<InputDecorator>(decoratedStart)
          .decoration;
      expect(decoration.floatingLabelBehavior, FloatingLabelBehavior.always);
      expect(decoration.enabledBorder, isA<OutlineInputBorder>());
      final dateButtonSize = tester.getSize(startButton);
      expect(tester.getSize(endButton), dateButtonSize);
      expect(
        tester.getTopLeft(endButton).dy,
        tester.getTopLeft(startButton).dy,
      );
      final picker = find.byType(DatePickerDialog);
      const pickerHeaders = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
      await tapVisible(tester, find.text('Start date'));
      expectMondayGrid(tester, picker, pickerHeaders);
      await finishDate(tester, '12');
      await tapVisible(tester, find.text('End date'));
      expectMondayGrid(tester, picker, pickerHeaders);
      expect(
        tester
            .widget<DatePickerDialog>(find.byType(DatePickerDialog))
            .firstDate
            .day,
        12,
      );
      await finishDate(tester, '19');
      expect(tester.getSize(startButton), dateButtonSize);
      expect(tester.getSize(endButton), dateButtonSize);
      expect(
        tester.getTopLeft(endButton).dy,
        tester.getTopLeft(startButton).dy,
      );
      expect(find.text('12 Dec 2026'), findsOneWidget);
      expect(find.text('19 Dec 2026'), findsOneWidget);
      expect(tester.widget<FilledButton>(preview).onPressed, isNotNull);

      final repo = RoutineRepository(SharedPreferencesAsync(), null, 'demo');
      expect((await repo.load())['data'], isNull);
      await tapVisible(tester, preview);
      expect(find.text('Confirm timetable import'), findsOneWidget);
      expect(find.text('8 days'), findsOneWidget);
      expect(find.text('24h'), findsOneWidget);
      await tapVisible(tester, find.widgetWithText(Tab, 'Sunday'));
      expect(find.text('Full Stack Revision'), findsOneWidget);
      expect((await repo.load())['data'], isNull);
      await tapVisible(tester, find.text('Back'));
      expect((await repo.load())['data'], isNull);
      await tapVisible(tester, preview);
      await tapVisible(tester, find.text('Confirm import'));
      expect(find.text('Active'), findsOneWidget);
      expect(((await repo.load())['data']['templates'] as List).length, 1);
      await tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Import Timetable'),
      );
      await tester.enterText(find.byType(TextField), sample);
      await tester.pump(const Duration(milliseconds: 301));
      await pickDate(tester, 'Start date', '19');
      await pickDate(tester, 'End date', '20');
      expect(find.text('Timetable overlaps'), findsOneWidget);
      expect(tester.widget<FilledButton>(preview).onPressed, isNull);
      expect(find.text('Confirm replacement'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Happening now'), findsOneWidget);
    },
  );

  testWidgets(
    'version cards show their own schedules and exports in dark and light layouts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 930);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previousShare = SharePlatform.instance;
      final share = RecordingSharePlatform();
      SharePlatform.instance = share;
      addTearDown(() => SharePlatform.instance = previousShare);
      await start(
        tester,
        versions: [
          version('expired', 10, 11, 'Expired'),
          version('active', 12, 19, 'Active'),
          version('upcoming', 20, 21, 'Upcoming'),
        ],
      );
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Settings'),
      );
      final management = find.byKey(const ValueKey('Data management'));
      expect(
        tester
            .widgetList<ListTile>(
              find.descendant(of: management, matching: find.byType(ListTile)),
            )
            .map((tile) => (tile.title! as Text).data),
        [
          'Routine Manager',
          'Roadmap Manager',
          'Synchronization',
          'Export progress data',
        ],
      );
      await tapVisible(tester, find.text('Routine Manager'));
      await tapVisible(tester, find.text('Delete').first);
      expect(find.text('Delete Routine'), findsOneWidget);
      await tapVisible(tester, find.text('Cancel'));
      expect(find.text('Delete'), findsNWidgets(3));
      expect(
        find.text('Manage your scheduled routines and date ranges.'),
        findsOneWidget,
      );
      expect(find.text('12 activities · 6h study'), findsWidgets);
      expect(find.text('12 activities · 7h study'), findsWidgets);
      expect(find.text('8 activities · 6h revision'), findsWidgets);
      for (final (index, label) in [
        (0, 'Upcoming'),
        (1, 'Active'),
        (2, 'Expired'),
      ]) {
        expect(find.text(label), findsOneWidget);
        await tapVisible(tester, find.text('View Timetable').at(index));
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.text('View timetable'), findsOneWidget);
        expect(find.text('$label regular'), findsOneWidget);
        final tabBar = find.byType(TabBar);
        final tabBounds = tester.getRect(tabBar);
        for (final tab in ['Regular Day', 'Day Off', 'Sunday']) {
          final labelBounds = tester.getRect(find.widgetWithText(Tab, tab));
          expect(labelBounds.left, greaterThanOrEqualTo(tabBounds.left));
          expect(labelBounds.right, lessThanOrEqualTo(tabBounds.right));
        }
        await tapVisible(tester, find.widgetWithText(Tab, 'Day Off'));
        expect(find.text('$label day_off'), findsOneWidget);
        await tapVisible(tester, find.widgetWithText(Tab, 'Sunday'));
        expect(find.text('$label sunday'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
      }
      await tapVisible(tester, find.text('Export JSON').first);
      expect(
        Timetable.decode(
          (await share.last!.files!.single.readAsString()),
        )['regular']['activities'][0]['name'],
        'Upcoming regular',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Dark Mode'));
      tester.view.physicalSize = const Size(1440, 1000);
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Routine Manager'));
      await tapVisible(tester, find.text('View Timetable').first);
      expect(
        Theme.of(tester.element(find.byType(Dialog))).brightness,
        Brightness.light,
      );
      expect(find.text('Time slot'), findsOneWidget);
      expect(find.text('Duration'), findsOneWidget);
      expect(find.text('6h'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Delete').first);
      await tapVisible(tester, find.text('Delete Permanently'));
      expect(find.text('Delete Routine'), findsNothing);
      expect(find.text('Delete'), findsNWidgets(2));
      expect(find.text('Routine permanently deleted.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('safe empty state with six navigation destinations', (
    tester,
  ) async {
    await start(tester);
    expect(find.text(localDemo), findsOneWidget);
    expect(find.text('No routine configured.'), findsOneWidget);
    expect(find.byType(DropdownButton<Mode>), findsNothing);
    expect(
      find.widgetWithText(FilledButton, 'Import Timetable'),
      findsOneWidget,
    );
    for (final label in [
      'Home',
      'Calendar',
      'Roadmap',
      'Analytics',
      'Alarms',
      'Settings',
    ]) {
      expect(find.widgetWithText(NavigationDestination, label), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(NavigationDestination, 'Calendar'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selected-calendar-date')), findsNothing);
    expect(find.text('No schedule for today'), findsOneWidget);
    expect(find.text('Daily Completion'), findsNothing);
    expect(find.byType(TimelineEntry), findsNothing);
    expect(find.byType(DropdownButton<Mode>), findsNothing);
  });

  testWidgets('Home uses timetable coverage at the 4 AM IST boundary', (
    tester,
  ) async {
    final boundary = dayStart(day);
    await start(
      tester,
      sample: true,
      now: boundary.subtract(const Duration(minutes: 1)),
    );
    expect(find.byType(DropdownButton<Mode>), findsNothing);
    expect(find.text('No routine configured.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await start(tester, sample: true, now: boundary);
    expect(find.byType(DropdownButton<Mode>), findsOneWidget);
    expect(find.text('No routine configured.'), findsNothing);
  });

  testWidgets(
    'Settings refreshes Android permissions and sends one test at a time',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 950);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      AndroidFlutterLocalNotificationsPlugin.registerWith();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var notifications = false;
      var exact = false;
      final requests = <String>[];
      var sends = 0;
      final delivery = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
            return true;
          case 'areNotificationsEnabled':
            return notifications;
          case 'canScheduleExactNotifications':
            return exact;
          case 'requestNotificationsPermission':
          case 'requestExactAlarmsPermission':
            requests.add(call.method);
            return false;
          case 'pendingNotificationRequests':
            return <Object>[];
          case 'show':
            sends++;
            await delivery.future;
            return null;
          default:
            return null;
        }
      });

      await start(tester);
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Settings'),
      );
      expect(find.text('Denied'), findsNWidgets(2));
      expect(find.text('Activity reminders'), findsNothing);
      expect(find.text('Send test'), findsNothing);
      await tapVisible(tester, find.text('Request notifications'));
      expect(requests, ['requestNotificationsPermission']);

      notifications = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Granted'), findsOneWidget);
      expect(find.text('Request notifications'), findsNothing);
      await tapVisible(tester, find.text('Request alarms & reminders'));
      expect(requests, [
        'requestNotificationsPermission',
        'requestExactAlarmsPermission',
      ]);

      exact = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Allowed'), findsOneWidget);
      expect(find.text('Request alarms & reminders'), findsNothing);
      expect(find.text('All notification permissions granted'), findsOneWidget);

      final button = find.text('Send test');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      expect(find.text('Sending'), findsOneWidget);
      await tester.tap(find.text('Sending'));
      expect(sends, 1);
      delivery.complete();
      await tester.pumpAndSettle();
      expect(find.text('Test notification sent.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tapVisible(tester, find.byTooltip('Switch to light mode'));
      expect(find.text('All notification permissions granted'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tapVisible(tester, find.text('Notification settings'));
      expect(find.text('Permissions'), findsNothing);
      final master = find.widgetWithText(SwitchListTile, 'Activity reminders');
      await tapVisible(tester, master);
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Settings'),
      );
      final send = find.ancestor(of: button, matching: find.byType(TextButton));
      expect(tester.widget<TextButton>(send).onPressed, isNull);
    },
  );

  testWidgets('global theme toggle preserves navigation and matches Settings', (
    tester,
  ) async {
    await start(tester, sample: true);
    expect(find.byTooltip('Reminder settings'), findsNothing);
    expect(find.byType(MetricsGrid), findsNothing);
    await tapVisible(tester, find.byTooltip('Switch to light mode'));
    expect(find.byTooltip('Switch to dark mode'), findsOneWidget);
    expect(
      Theme.of(
        tester.element(find.byType(PlannedStudyCard)),
      ).colorScheme.primary,
      const Color(0xFF047857),
    );
    await tapVisible(
      tester,
      find.widgetWithText(NavigationDestination, 'Settings'),
    );
    final setting = find.widgetWithText(SwitchListTile, 'Dark Mode');
    expect(tester.widget<SwitchListTile>(setting).value, isFalse);
    await tapVisible(tester, find.byTooltip('Switch to dark mode'));
    expect(tester.widget<SwitchListTile>(setting).value, isTrue);
    expect(find.byTooltip('Switch to light mode'), findsOneWidget);
  });

  testWidgets('all primary pages share the same branded header', (
    tester,
  ) async {
    await start(tester);
    final brand = find.byType(BrandWordmark);
    final logo = find.byType(BrandMark).first;
    final theme = find.byType(ThemeToggle);
    final brandBounds = tester.getRect(brand);
    final logoBounds = tester.getRect(logo);
    final themeBounds = tester.getRect(theme);
    for (final label in [
      'Home',
      'Calendar',
      'Roadmap',
      'Analytics',
      'Alarms',
      'Settings',
    ]) {
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, label),
      );
      expect(brand, findsOneWidget);
      expect(tester.getRect(logo), logoBounds);
      expect(tester.getRect(brand), brandBounds);
      expect(tester.getRect(theme), themeBounds);
      expect(find.byTooltip('Reminder settings'), findsNothing);
    }
    expect(find.text('Preparation starts'), findsNothing);
    await tapVisible(tester, find.byTooltip('Switch to light mode'));
    expect(find.byTooltip('Switch to dark mode'), findsOneWidget);
    expect(find.text('Dark Mode'), findsOneWidget);
  });

  testWidgets(
    'Alarms preserves upcoming preferences across navigation and themes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await start(tester, sample: true);
      final alarms = find.widgetWithText(NavigationDestination, 'Alarms');
      await tapVisible(tester, alarms);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.bySemanticsLabel('Reminder for Sleep'), findsOneWidget);
      final scroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('alarms')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(scroll, const Offset(0, -120));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(scroll).position.pixels;
      expect(offset, greaterThan(0));
      expect(
        PageStorage.of(
          tester.element(scroll),
        ).readState(tester.element(scroll)),
        offset,
      );
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Home'),
      );
      await tapVisible(tester, alarms);
      expect(tester.state<ScrollableState>(scroll).position.pixels, offset);
      await tapVisible(tester, find.byTooltip('Switch to light mode'));
      await tapVisible(tester, find.byTooltip('Switch to dark mode'));
      expect(tester.takeException(), isNull);
      final master = find.widgetWithText(SwitchListTile, 'Activity reminders');
      final sound = find.widgetWithText(SwitchListTile, 'Sound');
      final vibration = find.widgetWithText(SwitchListTile, 'Vibration');
      final preference = find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Reminder for DSA',
        ),
        matching: find.byType(Switch),
      );

      await tapVisible(tester, sound);
      await tapVisible(tester, preference);
      expect(tester.widget<Switch>(preference).value, isFalse);
      await tapVisible(tester, master);
      expect(tester.widget<Switch>(preference).onChanged, isNull);
      expect(tester.widget<SwitchListTile>(sound).onChanged, isNull);
      expect(tester.widget<SwitchListTile>(vibration).onChanged, isNull);
      expect(tester.widget<SwitchListTile>(vibration).value, isTrue);

      await tapVisible(tester, master);
      expect(tester.widget<SwitchListTile>(sound).value, isFalse);
      expect(tester.widget<SwitchListTile>(sound).onChanged, isNotNull);
      expect(tester.widget<SwitchListTile>(vibration).onChanged, isNotNull);
      expect(tester.widget<Switch>(preference).value, isFalse);
      await tapVisible(tester, preference);
      expect(tester.widget<Switch>(preference).value, isTrue);

      expect(tester.widget<Switch>(preference).value, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'earlier timetable supports historical edits and Daily Analytics',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(780, 1400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final earlier = DateTime.utc(2026, 12, 9);
      final unconfigured = DateTime.utc(2026, 12, 10);
      await start(
        tester,
        today: unconfigured,
        versions: [version('earlier', 1, 9, 'Early')],
      );
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Calendar'),
      );
      expect(find.text('09 Dec 2026'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('routine-dot-2026-12-01')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('routine-dot-2026-12-09')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('routine-dot-2026-12-10')),
        findsNothing,
      );
      final calendar = tester.widget<TableCalendar<void>>(
        find.byType(TableCalendar<void>),
      );
      expect(calendar.enabledDayPredicate!(earlier), isTrue);
      expect(calendar.enabledDayPredicate!(unconfigured), isFalse);
      calendar.onDaySelected!(unconfigured, unconfigured);
      await tester.pumpAndSettle();
      expect(find.text('09 Dec 2026'), findsOneWidget);
      calendar.onDaySelected!(earlier, earlier);
      await tester.pumpAndSettle();
      final completion = find.descendant(
        of: find.widgetWithText(TimelineEntry, 'Full Stack Study'),
        matching: find.byType(Switch),
      );
      expect(find.text('No schedule for today'), findsNothing);
      await tapVisible(tester, completion);
      expect(tester.widget<Switch>(completion).value, isTrue);
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Analytics'),
      );
      await tapVisible(tester, find.byTooltip('Previous day'));
      expect(find.text('Wed, 9 Dec 2026'), findsOneWidget);
      expect(find.text('1/1 blocks · 0 missed'), findsOneWidget);
      final chart = tester.widget<BarChart>(find.byType(BarChart)).data;
      expect(chart.minY, 0);
      expect(chart.maxY, 1);
      expect(chart.gridData.horizontalInterval, 1);
      expect(
        chart.barGroups
            .map((group) => group.barRods.map((rod) => rod.toY).toList())
            .toList(),
        [
          [1, 1],
          [1, 0],
          [1, 0],
          [1, 0],
        ],
      );
      expect(find.text('FS Project'), findsWidgets);
      expect(
        tester
            .widgetList<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .map((bar) => bar.value),
        containsAll([1.0, 0.0]),
      );
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Calendar'),
      );
      await tapVisible(tester, completion);
      expect(tester.widget<Switch>(completion).value, isFalse);
      await tapVisible(
        tester,
        find.widgetWithText(NavigationDestination, 'Analytics'),
      );
      final fullStackSummary = find
          .ancestor(
            of: find.text('Full Stack'),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Row &&
                  widget.children.length == 3 &&
                  widget.children.first is Expanded &&
                  widget.children.last is Expanded,
            ),
          )
          .last;
      expect(
        find.descendant(
          of: fullStackSummary,
          matching: find.textContaining('0/1 blocks'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('routine change uses a modal and cancel preserves completion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester, sample: true);
    expect(find.text('Happening now'), findsOneWidget);
    await tapVisible(tester, find.text('Mark as complete'));
    await tester.pumpAndSettle();
    expect(find.text('Mark incomplete'), findsOneWidget);

    await tapVisible(tester, find.byType(DropdownButton<Mode>));
    await tester.tap(find.text('Cheat Day').last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Change routine?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Mark incomplete'), findsOneWidget);

    await tapVisible(tester, find.byType(DropdownButton<Mode>));
    await tester.tap(find.text('Cheat Day').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & Reset'));
    await tester.pumpAndSettle();
    expect(find.text('Enjoy your Cheat Day!'), findsOneWidget);
    expect(find.byType(DropdownButton<Mode>), findsOneWidget);
    expect(find.text("Today's Timeline"), findsNothing);
    await tapVisible(tester, find.text('Calendar'));
    expect(
      find.byKey(const ValueKey('routine-dot-2026-12-12')),
      findsOneWidget,
    );
  });

  testWidgets('wide web layout presents the same six destinations on a rail', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester);
    expect(
      tester
          .widget<NavigationRail>(find.byType(NavigationRail))
          .destinations
          .length,
      6,
    );
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets(
    'Home places the study donut alongside Now on desktop and below on phones',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 950);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await start(tester, sample: true);
      final now = find.text('Happening now');
      final study = find.text('Planned study by subject');
      expect(find.byType(PieChart), findsOneWidget);
      expect(
        tester
            .widget<PieChart>(find.byType(PieChart))
            .data
            .sections
            .map((section) => section.value),
        [120, 60, 60, 120],
      );
      for (final label in [
        'Full Stack · 2h',
        'Full Stack Project · 1h',
        'DSA · 1h',
        'GATE CS · 2h',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(
        tester.getSize(find.byType(PlannedStudyCard)).height,
        lessThan(500),
      );
      expect(
        tester.getTopLeft(study).dx,
        greaterThan(tester.getTopLeft(now).dx),
      );
      expect(
        find.descendant(
          of: find.byType(PlannedStudyCard),
          matching: find.text('6h'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(DropdownButton<Mode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day Off').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Reset'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(PlannedStudyCard),
          matching: find.text('7h'),
        ),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(320, 950);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(study).dy,
        greaterThan(tester.getTopLeft(now).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final theme in ['light', 'dark']) {
    testWidgets('Home study legend aligns at each width in $theme mode', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
      });
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(320, 950);
      await start(tester, sample: true, theme: theme);
      const labels = [
        'Full Stack · 2h',
        'Full Stack Project · 1h',
        'DSA · 1h',
        'GATE CS · 2h',
      ];
      for (final (width, twoRows) in [
        (320.0, true),
        (390.0, true),
        (768.0, false),
        (1440.0, false),
      ]) {
        tester.view.physicalSize = Size(width, 950);
        await tester.pumpAndSettle();
        final entries = [for (final label in labels) find.text(label)];
        final positions = entries.map(tester.getTopLeft).toList();
        expect(positions[0].dy, positions[1].dy, reason: 'width $width');
        expect(positions[2].dy, positions[3].dy, reason: 'width $width');
        expect(positions[0].dx, lessThan(positions[1].dx));
        if (twoRows) {
          expect(positions[0].dy, lessThan(positions[2].dy));
          expect(positions[0].dx, positions[2].dx);
          expect(positions[1].dx, positions[3].dx);
        } else {
          expect(positions[0].dy, positions[2].dy);
          expect(positions[1].dx, lessThan(positions[2].dx));
          expect(positions[2].dx, lessThan(positions[3].dx));
        }
        final card = tester.getRect(find.byType(PlannedStudyCard));
        final first = tester.getRect(entries.first);
        final lastInFirstRow = tester.getRect(entries[twoRows ? 1 : 3]);
        const iconAndGap = 16.0;
        expect(
          (first.left - iconAndGap + lastInFirstRow.right) / 2,
          closeTo(card.center.dx, 2),
        );
        if (width == 390) {
          expect(
            lastInFirstRow.left - iconAndGap - first.right,
            greaterThan(16),
          );
        }
        for (final entry in entries) {
          final rect = tester.getRect(entry);
          expect(rect.right, lessThan(card.right));
          expect(rect.height, tester.getSize(entries.first).height);
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('Dark Mode matches the full theme and survives a restart', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'Dark Mode');
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(Theme.of(tester.element(toggle)).brightness, Brightness.light);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      RoutineApp(storage: SharedPreferencesAsync(), autoRefresh: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(
      Theme.of(tester.element(toggle)).colorScheme.surface,
      const Color(0xFFFAF9F5),
    );
  });

  for (var count = 0; count <= 4; count++) {
    testWidgets('Analytics fits $count scheduled subject groups', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(count.isEven ? 320 : 780, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final template = version('analytics', 12, 12, 'Analytics');
      final data = jsonClone(template.json);
      const ids = ['full_stack', 'dsa', 'gate', 'project'];
      const subjects = ['Full Stack', 'DSA', 'GATE CS', 'FS Project'];
      for (final activity in data['regular']['activities'] as List) {
        if (ids.skip(count).contains(activity['id'])) {
          activity['category'] = 'free_time';
        }
      }
      final savedDays = <String, dynamic>{};
      if (count == 4) {
        for (var offset = 1; offset <= 125; offset++) {
          final key = dateKey(day.subtract(Duration(days: offset)));
          savedDays[key] = {
            'id': key,
            'routine_type': 'regular',
            'routine_template_id': template.id,
            'routine_snapshot': data['regular'],
            'generation': 1,
            'completed': offset == 125 ? ids : ['full_stack'],
          };
        }
      }
      await start(
        tester,
        versions: [Timetable(template.id, day, day, data)],
        savedDays: savedDays,
        theme: count.isEven ? 'dark' : 'light',
      );
      if (count.isEven) {
        await tapVisible(
          tester,
          find.widgetWithText(NavigationDestination, 'Analytics'),
        );
      } else {
        await tapVisible(tester, find.text('Analytics').last);
      }
      final chartFinder = find.byWidgetPredicate(
        (widget) =>
            widget is BarChart &&
            widget.key != const ValueKey('daily-study-block-trend'),
      );
      if (count == 0) {
        expect(chartFinder, findsNothing);
        expect(find.text('No study blocks scheduled.'), findsNWidgets(2));
      } else {
        final chart = tester.widget<BarChart>(chartFinder).data;
        final scheme = Theme.of(tester.element(chartFinder)).colorScheme;
        expect(chart.barGroups, hasLength(count));
        for (final (index, group) in chart.barGroups.indexed) {
          final color = subjectColor(
            index == 3 ? 'Full Stack Project' : subjects[index],
            scheme,
          );
          expect(group.barsSpace, 0);
          expect(group.barRods.first.width, group.barRods.last.width);
          expect(group.barRods.first.toY, 1);
          expect(group.barRods.last.toY, 0);
          expect(group.barRods.first.color, color.withValues(alpha: .3));
          expect(group.barRods.last.color, color);
          expect(find.text(subjects[index]), findsNWidgets(2));
        }
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.horizontal,
          ),
          findsNothing,
        );
      }
      const tooltipKey = ValueKey('analytics-completion-tooltip');
      final tooltip = find.byKey(tooltipKey);
      if (count == 4) {
        expect(find.text('Full Stack Project'), findsNothing);
        await tester.ensureVisible(chartFinder);
        await tester.pumpAndSettle();
        final plot = tester.getRect(chartFinder);
        final rods = tester
            .widget<BarChart>(chartFinder)
            .data
            .barGroups
            .last
            .barRods;
        final center = plot.left + plot.width * .875;
        final planned = Offset(center - rods.first.width / 2, plot.center.dy);
        final completed = Offset(center + rods.last.width / 2, plot.bottom - 2);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(planned);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: tooltip, matching: find.text('FS Project')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tooltip, matching: find.text('0/1')),
          findsOneWidget,
        );
        expect(tester.widget<Material>(tooltip).color!.a, 1);
        expect(
          tester.getRect(tooltip).right,
          lessThanOrEqualTo(tester.view.physicalSize.width),
        );
        await mouse.moveTo(completed);
        await tester.pumpAndSettle();
        expect(tooltip, findsOneWidget);
        expect(
          find.descendant(of: tooltip, matching: find.text('FS Project')),
          findsOneWidget,
        );
        await mouse.moveTo(Offset.zero);
        await mouse.removePointer();
        await tester.pumpAndSettle();
        expect(tooltip, findsNothing);
      }
      expect(find.text('Planned Blocks'), findsNothing);
      expect(find.text('Completed Blocks'), findsNothing);
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.widgetWithText(ChoiceChip, 'All Time'));
      final metrics = find.byType(MetricsGrid);
      expect(metrics, findsOneWidget);
      expect(
        find.descendant(of: metrics, matching: find.byType(Panel)),
        findsNWidgets(2),
      );
      expect(find.text('Planned Study Blocks'), findsNothing);
      expect(find.text('Completed Study Blocks'), findsNothing);
      final ratio = tester.widget<Text>(
        find.descendant(
          of: metrics,
          matching: find.text(count == 4 ? '128/504' : '0/$count'),
        ),
      );
      final denominator =
          (ratio.textSpan! as TextSpan).children!.single as TextSpan;
      expect(denominator.style!.fontSize, lessThan(ratio.style!.fontSize!));
      expect(denominator.style!.color!.a, lessThan(ratio.style!.color!.a));
      if (count == 4) {
        final cumulative = tester.widget<BarChart>(chartFinder).data;
        expect(cumulative.barGroups.first.barRods.first.toY, 126);
        expect(cumulative.barGroups.first.barRods.last.toY, 125);
        expect(cumulative.gridData.horizontalInterval, 32);
      }
      final trendFinder = find.byKey(const ValueKey('daily-study-block-trend'));
      expect(trendFinder, findsOneWidget);
      final trend = tester.widget<BarChart>(trendFinder).data;
      expect(trend.barGroups, hasLength(count == 4 ? 126 : 1));
      final lastRod = trend.barGroups.last.barRods.single;
      expect(lastRod.toY, 0);
      expect(lastRod.backDrawRodData.toY, count);
      expect(lastRod.backDrawRodData.show, isTrue);
      if (count == 4) {
        final full = trend.barGroups.first.barRods.single;
        expect(full.toY, 4);
        expect(full.backDrawRodData.toY, 4);
        expect(trend.barGroups[1].barRods.single.toY, 1);
        await tester.ensureVisible(trendFinder);
        await tester.pumpAndSettle();
        final plot = tester.getRect(trendFinder);
        final slot = plot.width / trend.barGroups.length;
        for (final (index, completed) in [4, 1].indexed) {
          await tester.tapAt(
            Offset(plot.left + (index + .5) * slot, plot.center.dy),
          );
          await tester.pumpAndSettle();
          expect(
            find.descendant(of: tooltip, matching: find.text('$completed/4')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: tooltip,
              matching: find.text('${4 - completed}'),
            ),
            findsOneWidget,
          );
          final progress = tester.widget<LinearProgressIndicator>(
            find.descendant(
              of: tooltip,
              matching: find.byType(LinearProgressIndicator),
            ),
          );
          expect(progress.value, completed / 4);
        }
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(tooltip, findsNothing);
      }
      if (count == 1) {
        await tester.ensureVisible(trendFinder);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(trendFinder));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: tooltip, matching: find.text('Sat, 12 Dec 2026')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tooltip, matching: find.text('0/1')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tooltip, matching: find.text('Missed blocks')),
          findsOneWidget,
        );
        final progress = tester.widget<LinearProgressIndicator>(
          find.descendant(
            of: tooltip,
            matching: find.byType(LinearProgressIndicator),
          ),
        );
        expect(progress.value, 0);
        expect(
          progress.color,
          Theme.of(
            tester.element(trendFinder),
          ).extension<RoutineChartTheme>()!.completed,
        );
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(tooltip, findsNothing);
      }
      final historyDate = find.text('Saturday, 12 Dec 2026');
      expect(historyDate, findsOneWidget);
      final historyCard = find.byWidget(
        tester.element(historyDate).findAncestorWidgetOfExactType<Card>()!,
      );
      final historyBars = find.descendant(
        of: historyCard,
        matching: find.byType(LinearProgressIndicator),
      );
      expect(historyBars, findsNWidgets(count));
      for (final bar in tester.widgetList<LinearProgressIndicator>(
        historyBars,
      )) {
        expect(bar.value, 0);
        expect(bar.minHeight, 4);
        expect(bar.backgroundColor!.a, greaterThan(0));
        expect(bar.backgroundColor!.withValues(alpha: 1), bar.color);
      }
      expect(
        find.descendant(of: historyCard, matching: find.textContaining('%')),
        findsNothing,
      );
      expect(
        find.descendant(of: historyCard, matching: find.text('0/$count')),
        findsNothing,
      );
      expect(
        find.descendant(of: historyCard, matching: find.byType(Divider)),
        findsNothing,
      );
      for (final subject in subjects.take(count)) {
        expect(find.text(subject), findsNWidgets(count == 4 ? 22 : 3));
      }
      for (final subject in subjects.skip(count)) {
        expect(find.text(subject), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('open All Time Analytics updates after a historical import', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(780, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester);
    await tapVisible(
      tester,
      find.widgetWithText(NavigationDestination, 'Analytics'),
    );
    final allTime = find.widgetWithText(ChoiceChip, 'All Time');
    await tapVisible(tester, allTime);
    expect(find.text('No historical records available.'), findsOneWidget);
    final store = tester.element(allTime).read<RoutineStore>();
    await store.import(version('imported', 10, 11, 'Imported'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(allTime).selected, isTrue);
    expect(find.text('0/8'), findsOneWidget);
    expect(find.text('Thursday, 10 Dec 2026'), findsOneWidget);
    expect(find.text('Friday, 11 Dec 2026'), findsOneWidget);
    await tapVisible(tester, find.text('Thursday, 10 Dec 2026'));
    expect(find.text('Thu, 10 Dec 2026'), findsOneWidget);
    expect(find.text('0/4'), findsOneWidget);
  });

  testWidgets('Calendar moves to the nearest assigned date after deletion', (
    tester,
  ) async {
    final past = version('past', 10, 10, 'Past');
    final future = version('future', 14, 14, 'Future');
    await start(tester, versions: [past, future]);
    await tapVisible(
      tester,
      find.widgetWithText(NavigationDestination, 'Calendar'),
    );
    final grid = find.byType(TableCalendar<void>);
    final selected = find.byKey(const ValueKey('selected-calendar-date'));
    expect(tester.widget<Text>(selected).data, '10 Dec 2026');
    final calendar = tester.widget<TableCalendar<void>>(grid);
    expect(calendar.enabledDayPredicate!(day), isFalse);
    expect(calendar.enabledDayPredicate!(future.from), isTrue);
    final store = tester.element(grid).read<RoutineStore>();
    await store.deleteTimetable(past);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(selected).data, '14 Dec 2026');
    expect(
      tester.widget<TableCalendar<void>>(grid).enabledDayPredicate!(past.from),
      isFalse,
    );
    await store.deleteTimetable(future);
    await tester.pumpAndSettle();
    expect(selected, findsNothing);
    expect(find.text('Daily Completion'), findsNothing);
    expect(find.byType(TimelineEntry), findsNothing);
  });

  testWidgets('Calendar can edit history and Analytics shows the correction', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(780, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await start(tester, sample: true, today: DateTime.utc(2026, 12, 13));
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    final calendar = tester.widget<TableCalendar<void>>(
      find.byType(TableCalendar<void>),
    );
    calendar.onDaySelected!(day, day);
    await tester.pumpAndSettle();
    final timeline = find.widgetWithText(TimelineEntry, 'Full Stack Study');
    final completion = find.descendant(
      of: timeline,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(completion);
    await tester.tap(completion);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(completion).value, isTrue);
    expect(find.text('1/1 blocks · 0 missed'), findsOneWidget);
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Daily'), findsOneWidget);
    for (final period in ['Weekly', 'Monthly']) {
      expect(find.widgetWithText(ChoiceChip, period), findsNothing);
    }
    expect(find.text('Sun, 13 Dec 2026'), findsOneWidget);
    expect(find.byType(BarChart), findsNothing);
    expect(find.text('0/0'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == 'Next day',
            ),
          )
          .onPressed,
      isNull,
    );
    await tapVisible(tester, find.byTooltip('Previous day'));
    expect(find.text('Sat, 12 Dec 2026'), findsOneWidget);
    expect(find.text('1/1 blocks · 0 missed'), findsOneWidget);
    await tapVisible(tester, find.byTooltip('Next day'));
    expect(find.text('Sun, 13 Dec 2026'), findsOneWidget);
    await tapVisible(tester, find.widgetWithText(ChoiceChip, 'All Time'));
    expect(find.text('Daily Performance History'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('daily-study-block-trend')),
      findsOneWidget,
    );
    expect(find.text('Daily Completion Trend'), findsNothing);
    for (final label in [
      'Current streak',
      'Longest streak',
      'Total study days',
      'Perfect study days',
    ]) {
      expect(find.text(label), findsNothing);
    }
    await tapVisible(tester, find.text('Saturday, 12 Dec 2026'));
    expect(find.byKey(const ValueKey('daily-study-block-trend')), findsNothing);
    expect(find.text('Sat, 12 Dec 2026'), findsOneWidget);
    await tapVisible(tester, find.text('Today'));
    expect(find.text('Sun, 13 Dec 2026'), findsOneWidget);
    expect(find.text('Choose date'), findsNothing);
    final todayLabel = find.text('Today');
    final todayCard = find.byWidget(
      tester.element(todayLabel).findAncestorWidgetOfExactType<Card>()!,
    );
    final dateLabel = find.text('Sun, 13 Dec 2026');
    final dateCard = find.byWidget(
      tester.element(dateLabel).findAncestorWidgetOfExactType<Card>()!,
    );
    expect(tester.getSize(todayCard).height, tester.getSize(dateCard).height);
    expect(
      tester.getRect(todayCard).left,
      greaterThan(tester.getRect(dateCard).right),
    );
    expect(
      tester.getCenter(dateLabel).dx,
      closeTo(tester.getCenter(dateCard).dx, 1),
    );
    final todayIcon = find.descendant(
      of: todayCard,
      matching: find.byType(Icon),
    );
    expect(
      tester.getCenter(todayIcon).dy,
      lessThan(tester.getCenter(todayLabel).dy),
    );
    final activeColor = tester.widget<Card>(todayCard).color;
    expect(
      activeColor,
      Theme.of(tester.element(todayLabel)).colorScheme.primaryContainer,
    );
    await tapVisible(tester, dateLabel);
    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(dateOnly(picker.firstDate), DateTime.utc(2026, 12, 12));
    expect(dateOnly(picker.lastDate), DateTime.utc(2026, 12, 13));
    await finishDate(tester, '12');
    expect(
      tester.element(todayLabel).findAncestorWidgetOfExactType<Card>()!.color,
      isNull,
    );
    expect(find.text('Sat, 12 Dec 2026'), findsOneWidget);
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    final monday = DateTime.utc(2026, 12, 14);
    calendar.onDaySelected!(monday, monday);
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'Sage navigation and screens fit all representative widths in $brightness',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.view.physicalSize = const Size(360, 950);
        await start(tester, sample: true, theme: brightness.name);
        for (final width in [360.0, 390.0, 768.0, 1024.0, 1440.0]) {
          tester.view.physicalSize = Size(width, 950);
          tester.platformDispatcher.textScaleFactorTestValue = width <= 390
              ? 1.5
              : 1.0;
          await tester.pumpAndSettle();
          final navigation = width < 1000
              ? find.byType(NavigationBar)
              : find.byType(NavigationRail);
          expect(navigation, findsOneWidget);
          const destinations = [
            'Home',
            'Calendar',
            'Analytics',
            'Roadmap',
            'Alarms',
            'Settings',
          ];
          final labels = width < 1000
              ? tester
                    .widget<NavigationBar>(navigation)
                    .destinations
                    .cast<NavigationDestination>()
                    .map((item) => item.label)
              : tester
                    .widget<NavigationRail>(navigation)
                    .destinations
                    .map((item) => (item.label as Text).data);
          expect(labels, destinations);
          for (final label in destinations) {
            await tapVisible(
              tester,
              width < 1000
                  ? find.widgetWithText(NavigationDestination, label)
                  : find
                        .descendant(of: navigation, matching: find.text(label))
                        .last,
            );
            expect(
              width < 1000
                  ? tester.widget<NavigationBar>(navigation).selectedIndex
                  : tester.widget<NavigationRail>(navigation).selectedIndex,
              destinations.indexOf(label),
            );
            final subtitle = switch (label) {
              'Calendar' => 'Review routines and update completed activities.',
              'Roadmap' => 'Track your learning and progress.',
              'Analytics' =>
                'Track your daily study block progress and completion.',
              'Alarms' => 'Activity reminder settings',
              'Settings' => 'Manage your preferences and app settings.',
              _ => null,
            };
            if (subtitle != null) {
              expect(
                find.descendant(
                  of: find.byType(PageHeading),
                  matching: find.text(subtitle),
                ),
                findsOneWidget,
              );
            }
            expect(
              tester.takeException(),
              isNull,
              reason: '$label at $width in $brightness',
            );
          }
        }
      },
    );

    testWidgets('Auth layouts render and validate in $brightness', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final client = GoTrueClient(
        url: 'http://127.0.0.1:54321/auth/v1',
        autoRefreshToken: false,
      );
      addTearDown(client.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: routineTheme(brightness),
          home: AuthScreen(auth: client, recovery: false, onRecovered: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BrandMark), findsOneWidget);
      await tapVisible(tester, find.widgetWithText(FilledButton, 'Sign in'));
      expect(find.text('Enter your email address.'), findsOneWidget);
      await tapVisible(tester, find.text('Create an account'));
      expect(find.text('Full name'), findsOneWidget);
      await tapVisible(tester, find.text('Back to sign in'));
      await tapVisible(tester, find.text('Forgot password?'));
      expect(
        find.widgetWithText(FilledButton, 'Reset your password'),
        findsOneWidget,
      );
      expect(find.text('Password'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
