import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:routine_os/features/syllabus_tree.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:routine_os/data/repository.dart';
import 'package:routine_os/data/roadmap_repository.dart';
import 'package:routine_os/domain/roadmap.dart';
import 'package:routine_os/domain/routine.dart';
import 'package:routine_os/state/application_sync.dart';
import 'package:routine_os/state/routine_store.dart';
import 'package:routine_os/features/progress_export.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:routine_os/features/roadmap.dart';
import 'package:routine_os/features/roadmap_manager.dart';
import 'package:routine_os/state/roadmap_store.dart';
import 'package:routine_os/theme/routine_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Json node(String id, String type, String name, [List<Json>? children]) => {
  'id': id,
  'type': type,
  'name': name,
  'children': ?children,
};

Json fixture({
  String title = 'My roadmap',
  String binaryName = 'Binary search',
  bool includeBounds = true,
}) => {
  'schema_version': 2,
  'title': title,
  'tracks': [
    for (final entry in roadmapTracks.entries.toList().reversed)
      {
        'id': entry.key,
        'name': entry.value,
        'children': switch (entry.key) {
          'dsa' => [
            node('search', 'subject', 'Searching', [
              node('binary', 'chapter', binaryName, [
                {
                  ...node('iterative', 'topic', 'Iterative binary search'),
                  'implementation_languages': ['cpp', 'python'],
                  'problems': true,
                },
                if (includeBounds)
                  node('theory', 'topic', 'Bounds', [
                    node('bounds', 'subtopic', 'Lower and upper bounds'),
                  ]),
              ]),
            ]),
          ],
          'full_stack' => [
            node('js', 'subject', 'JavaScript', [
              {...node('promises', 'topic', 'Promises'), 'practical': true},
            ]),
          ],
          'full_stack_project' => [
            node('project', 'subject', 'Planning', [
              node('requirements', 'topic', 'Define requirements'),
            ]),
          ],
          _ => [
            node('gate_os', 'subject', 'Operating Systems', [
              {...node('deadlock', 'topic', 'Deadlock'), 'pyqs': true},
            ]),
          ],
        },
      },
  ],
};

RoutineRepository localRepo() {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  return RoutineRepository(SharedPreferencesAsync(), null, 'demo');
}

class FakeRoadmapCloud extends RoadmapRepository {
  FakeRoadmapCloud(super.routine);
  bool connected = true;
  bool serverFailure = false;
  final server = <Json>[];
  final receipts = <String>{};

  @override
  bool get demo => false;

  @override
  Future<Object?> rpc(String name, Json values) async {
    if (!connected) throw StateError('Test connection unavailable.');
    if (serverFailure) {
      throw const PostgrestException(
        code: '42501',
        message: 'Snapshot denied.',
      );
    }
    if (name == 'roadmap_snapshot') return jsonDecode(jsonEncode(server));
    if (name != 'roadmap_save_progress') {
      throw StateError('Unexpected RPC $name.');
    }
    final token = values['p_operation'] as String;
    if (receipts.contains(token)) return 'applied';
    final exists = server
        .where((book) => book['id'] == values['p_id'])
        .firstOrNull;
    if (exists == null) return 'removed';
    final progress = exists['progress'] as Json;
    final id = values['p_node'] as String;
    if (exists['version'] != values['p_version'] ||
        progress[id]?['token'] != values['p_expected']) {
      return 'conflict';
    }
    progress[id] = {...values['p_values'] as Json, 'token': token};
    receipts.add(token);
    return 'applied';
  }
}

Json cloudBook() => {
  'id': 'cloud_book',
  'version': 1,
  'created_at': '2026-12-10T00:00:00Z',
  'updated_at': '2026-12-10T00:00:00Z',
  'definition': RoadmapDefinition.validate(fixture()).data,
  'progress': <String, dynamic>{},
};

class SyncRoutineRepository extends RoutineRepository {
  SyncRoutineRepository(SharedPreferencesAsync storage)
    : super(storage, null, 'demo');
  bool connected = true;
  int fetches = 0;
  Json remote = {
    'templates': [],
    'days': {},
    'settings': {},
    'activity_logs': [],
  };
  @override
  bool get demo => false;
  @override
  Future<Json> snapshot(String date) async {
    fetches++;
    if (!connected) throw Exception('offline');
    return jsonClone(remote);
  }

  @override
  Future<void> mutate(String name, Json params) async {
    final day = (remote['days'] as Json)[params['p_date']] as Json;
    final ids = (day['completed'] as List).toSet();
    if (params['p_completed'] == true) {
      ids.add(params['p_activity']);
    } else {
      ids.remove(params['p_activity']);
    }
    day['completed'] = ids.toList();
  }
}

class ProgressShare extends SharePlatform {
  ShareParams? last;
  bool fail = false;
  @override
  Future<ShareResult> share(ShareParams params) async {
    if (fail) throw StateError('File delivery failed.');
    last = params;
    return const ShareResult('sent', ShareResultStatus.success);
  }
}

Json sampleRoutines() => {
  for (final mode in [Mode.regular, Mode.dayOff, Mode.sunday])
    mode.key: {
      'name': mode.label,
      'activities': [
        {
          'id': 'sleep',
          'name': 'Sleep',
          'category': 'sleep',
          'start_time': '04:00',
          'end_time': '10:00',
        },
        {
          'id': 'study',
          'name': 'Study session',
          'category': 'study',
          'start_time': '10:00',
          'end_time': '11:00',
        },
        {
          'id': 'personal',
          'name': 'Personal time',
          'category': 'personal',
          'start_time': '11:00',
          'end_time': '04:00',
          'crosses_midnight': true,
        },
      ],
    },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'unified sync awaits both stores and exports coherent pending work',
    () async {
      final storage = localRepo().storage;
      final routineRepo = SyncRoutineRepository(storage);
      final roadmapRepo = FakeRoadmapCloud(routineRepo)
        ..server.add(cloudBook());
      final date = DateTime.utc(2026, 12, 12);
      final table = Timetable('test-table', date, date, sampleRoutines());
      routineRepo.remote = {
        ...routineRepo.remote,
        'templates': [table.toJson()],
        'days': {
          dateKey(date): {
            'id': 'test-day',
            'routine_type': 'regular',
            'generation': 1,
            'routine_template_id': table.id,
            'routine_snapshot': table.json['regular'],
            'completed': [],
            'revisions': {},
          },
        },
      };
      final routine = RoutineStore(
        routineRepo,
        autoRefresh: false,
        clock: () => dayStart(date),
      );
      final roadmap = RoadmapStore(roadmapRepo);
      addTearDown(routine.dispose);
      addTearDown(roadmap.dispose);
      final sync = ApplicationSync(routine, roadmap);
      expect(sync.status, 'Waiting to sync');
      expect(() => sync.export(ProgressExport.complete), throwsStateError);
      await Future.wait([routine.start(), roadmap.start()]);
      expect(sync.status, 'Synced');
      expect(sync.lastSuccessful, isNotNull);
      roadmapRepo.serverFailure = true;
      await sync.refresh();
      expect(sync.routineStatus, 'Synced');
      expect(sync.roadmapStatus, 'Sync failed');
      expect(sync.status, 'Sync failed');
      roadmapRepo.serverFailure = false;
      final initialFetches = routineRepo.fetches;
      roadmapRepo.connected = false;
      await roadmap.updateTopic('cloud_book', 'iterative', {
        'learning': 2,
        'understanding': 3,
        'revision': 1,
      });
      await sync.refresh();
      expect(routineRepo.fetches, initialFetches + 1);
      expect(sync.status, 'Offline');
      expect(sync.pending, 1);
      routineRepo.connected = false;
      final day = routine.day(date);
      final study = day.activities.singleWhere(
        (activity) => activity.id == 'study',
      );
      await routine.toggle(day, study, true);
      expect(sync.pending, 2);
      final export =
          jsonDecode(jsonEncode(sync.export(ProgressExport.complete))) as Json;
      expect(export['export_type'], 'complete_progress');
      expect(export['synchronization']['pending_changes'], 2);
      expect(
        export['routine']['daily_routines'].single['completed_activity_ids'],
        ['study'],
      );
      final activityLogs = export['routine']['activity_logs'] as List;
      expect(
        activityLogs.singleWhere((log) => log['activity_id'] == 'study'),
        containsPair('sync_state', 'pending'),
      );
      final topic = export['roadmap']['topic_progress'].single as Json;
      expect(topic, containsPair('node_id', 'iterative'));
      expect(topic, containsPair('understanding', 3));
      expect(topic, containsPair('needs_revision', true));
      expect(topic, isNot(contains('token')));
      expect(
        export['roadmap']['roadmap_definitions'].single['definition']['tracks'],
        hasLength(4),
      );
      expect(sync.export(ProgressExport.routine), isNot(contains('roadmap')));
      expect(sync.export(ProgressExport.roadmap), isNot(contains('routine')));
      routineRepo.connected = true;
      roadmapRepo.connected = true;
      await sync.refresh();
      expect(sync.pending, 0);
      expect(sync.status, 'Synced');

      roadmapRepo.connected = false;
      await roadmap.updateTopic('cloud_book', 'iterative', {'revision': 0});
      final server = roadmapRepo.server.single['progress'] as Json;
      server['iterative'] = {
        ...server['iterative'] as Json,
        'token': 'server-unchecked',
        'learning': 0,
        'understanding': 0,
      };
      roadmapRepo.connected = true;
      await sync.refresh();
      final merged = roadmap.books.single.topic('iterative');
      expect(merged.completed, isFalse);
      expect(merged.understanding, 0);
      expect(merged.needsRevision, isFalse);
    },
  );

  testWidgets('progress export opens a selector and shares selected JSON', (
    tester,
  ) async {
    final repo = localRepo();
    final routine = RoutineStore(repo, autoRefresh: false);
    final roadmap = RoadmapStore(RoadmapRepository(repo));
    addTearDown(routine.dispose);
    addTearDown(roadmap.dispose);
    await Future.wait([routine.start(), roadmap.start()]);
    await roadmap.saveDefinition(RoadmapDefinition.validate(fixture()));
    final original = SharePlatform.instance;
    final share = ProgressShare()..fail = true;
    SharePlatform.instance = share;
    addTearDown(() => SharePlatform.instance = original);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openProgressExport(
                context,
                ApplicationSync(routine, roadmap),
              ),
              child: const Text('Open export'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open export'));
    await tester.pumpAndSettle();
    expect(find.byType(RadioListTile<ProgressExport>), findsNWidgets(3));
    expect(
      tester
          .widget<RadioGroup<ProgressExport>>(
            find.byType(RadioGroup<ProgressExport>),
          )
          .groupValue,
      ProgressExport.complete,
    );
    await tester.tap(find.text('Roadmap progress'));
    await tester.tap(find.widgetWithText(FilledButton, 'Export'));
    await tester.pumpAndSettle();
    expect(find.text('File delivery failed.'), findsOneWidget);
    share.fail = false;
    await tester.tap(find.widgetWithText(FilledButton, 'Export'));
    await tester.pumpAndSettle();
    expect(share.last?.fileNameOverrides, ['routineos_roadmap_progress.json']);
    final data =
        jsonDecode(await share.last!.files!.single.readAsString()) as Json;
    expect(data, isNot(contains('routine')));
    expect(
      data['roadmap']['roadmap_definitions'].single['definition']['title'],
      'My roadmap',
    );
  });

  test(
    'canonical track order, recursive leaves, and rejected malformed definitions',
    () {
      final parsed = RoadmapDefinition.parse(jsonEncode(fixture()));
      expect(parsed.tracks.keys, roadmapTracks.keys);
      expect(
        parsed.leaves.keys,
        containsAll([
          'iterative',
          'bounds',
          'promises',
          'requirements',
          'deadlock',
        ]),
      );
      expect(parsed.leaves.keys, isNot(contains('theory')));
      expect(parsed.leaves['iterative']!.applies('python'), isTrue);
      expect(parsed.leaves['iterative']!.applies('cpp'), isTrue);
      expect(parsed.leaves['bounds']!.applies('python'), isFalse);
      final source = jsonEncode(fixture());
      for (final invalid in [
        source.replaceAll('"bounds"', '"iterative"'),
        source.replaceAll('"subtopic"', '"chapter"'),
        source.replaceAll('"python"', '"javascript"'),
        source.replaceAll('"schema_version":2', '"schema_version":4'),
        source.replaceAll('"title":"My roadmap"', '"title":""'),
        source.replaceAll(
          '"name":"DSA"',
          '"name":"DSA","target_date":"2027-02-30"',
        ),
        '{malformed',
      ]) {
        expect(() => RoadmapDefinition.parse(invalid), throwsFormatException);
      }
    },
  );

  test(
    'version one preserves topics and nested subtopics from legacy keys',
    () {
      final parsed = RoadmapDefinition.validate({
        'schema_version': 1,
        'name': 'Legacy roadmap',
        'tracks': {
          for (final entry in roadmapTracks.entries)
            entry.key: {
              'title': entry.value,
              'topics': [
                {
                  'id': '${entry.key}_original',
                  'name': 'Legacy topic',
                  'subtopics': [
                    {'id': '${entry.key}_child', 'name': 'Legacy subtopic'},
                  ],
                },
              ],
            },
        },
      });
      expect(parsed.data['schema_version'], 2);
      expect(parsed.nodes.where((node) => node.type == 'topic').length, 4);
      expect(parsed.leaves.length, 4);
      expect(parsed.leaves['dsa_child']!.name, 'Legacy subtopic');
    },
  );

  test(
    'leaf aggregation, weak and revision filters, and nested search preserve ancestors',
    () {
      final parsed = RoadmapDefinition.validate(fixture());
      final track = parsed.tracks['dsa']!;
      TopicProgress progress(String id) => id == 'bounds'
          ? const TopicProgress({
              'learning': 2,
              'understanding': 1,
              'revision': 1,
            })
          : const TopicProgress({});
      expect(roadmapTotals(track.descendants, progress), (
        completed: 1,
        total: 2,
      ));
      final result = RoadmapBranch.build(
        track.children,
        progress,
        query: 'upper bounds',
        filter: RoadmapFilter.weak,
      );
      expect(result.single.node.id, 'search');
      expect(
        result.single.children.single.children.single.children.single.node.id,
        'bounds',
      );
      expect(result.single.totals, (completed: 1, total: 2));
      expect(
        RoadmapBranch.build(
          track.children,
          progress,
          filter: RoadmapFilter.needsRevision,
        ).single.totals.total,
        2,
      );
      expect(
        RoadmapBranch.build(
          track.children,
          progress,
          filter: RoadmapFilter.strong,
        ),
        isEmpty,
      );
      expect(
        RoadmapBranch.build(
          track.children,
          progress,
          filter: RoadmapFilter.average,
        ),
        isEmpty,
      );
      expect(roadmapTotals([], progress), (completed: 0, total: 0));
    },
  );

  test(
    'derived counts follow actual node types and reverse with leaf changes',
    () {
      final root = RoadmapNode(
        node('subject', 'subject', 'Subject', [
          node('chapter', 'chapter', 'Chapter', [
            node('topic', 'topic', 'Topic', [
              node('group', 'subtopic', 'Subtopic group', [
                node('deep', 'subtopic', 'Nested leaf'),
              ]),
              node('sibling', 'subtopic', 'Sibling leaf'),
            ]),
          ]),
          node('direct', 'topic', 'Direct leaf'),
        ]),
      );
      final completed = <String>{'deep'};
      TopicProgress state(String id) => TopicProgress({
        'learning': completed.contains(id) ? 2 : 0,
        'understanding': 2,
      });
      RoadmapBranch summary({
        String query = '',
        RoadmapFilter filter = RoadmapFilter.all,
      }) => RoadmapBranch.build(
        [root],
        state,
        query: query,
        filter: filter,
      ).single;
      expect(
        summary().completionLabel,
        '0/1 chapter · 0/2 topics · 2/3 subtopics',
      );
      expect(summary().totals, (completed: 1, total: 3));
      final filtered = summary(
        query: 'Nested leaf',
        filter: RoadmapFilter.weak,
      );
      expect(filtered.completionLabel, summary().completionLabel);
      final topic = filtered.children.single.children.single;
      expect(topic.children.single.children.single.node.id, 'deep');
      expect(topic.completed, isFalse);
      completed.add('sibling');
      expect(
        summary().completionLabel,
        '1/1 chapter · 1/2 topics · 3/3 subtopics',
      );
      expect(summary().completed, isFalse);
      completed.add('direct');
      expect(summary().completed, isTrue);
      expect(summary().totals, (completed: 3, total: 3));
      completed.remove('deep');
      expect(
        summary().completionLabel,
        '0/1 chapter · 1/2 topics · 1/3 subtopics',
      );
      expect(summary().completed, isFalse);
      final empty = RoadmapNode(node('empty', 'subject', 'Empty'));
      expect(RoadmapBranch.build([empty], state).single.completed, isFalse);
      final flat = RoadmapNode(
        node('flat', 'subject', 'Flat', [
          node('direct', 'topic', 'Direct leaf'),
        ]),
      );
      expect(
        RoadmapBranch.build([flat], state).single.completionLabel,
        '1/1 topic',
      );
    },
  );

  test(
    'clears every rating at the store boundary and persists after restart',
    () async {
      final repo = RoadmapRepository(localRepo());
      final store = RoadmapStore(repo);
      addTearDown(store.dispose);
      await store.start();
      await store.saveDefinition(RoadmapDefinition.validate(fixture()));
      final id = store.books.single.id;
      await store.updateTopic(id, 'iterative', {
        'revision': 1,
        'python': true,
        'problems': 3,
      });
      for (final rating in Understanding.values) {
        await store.updateTopic(id, 'iterative', {
          'learning': 2,
          'understanding': rating.code,
        });
        expect(store.books.single.topic('iterative').rating, rating);
        await store.updateTopic(id, 'iterative', {'learning': 0});
        final state = store.books.single.topic('iterative');
        expect(state.completed, isFalse);
        expect(state.understanding, 0);
        expect(state.rating, isNull);
        expect(state.needsRevision, isTrue);
      }
      final restarted = RoadmapStore(repo);
      addTearDown(restarted.dispose);
      await restarted.start();
      final state = restarted.books.single.topic('iterative');
      expect(state.understanding, 0);
      expect(state.needsRevision, isTrue);
      expect(state.checked('python'), isTrue);
      expect(state.count('problems'), 3);

      const legacy = TopicProgress({'learning': 1, 'understanding': 3});
      expect(RoadmapFilter.average.matches(legacy), isFalse);
    },
  );

  test('legacy queued uncheck clears its stale rating on replay', () async {
    final cloud = FakeRoadmapCloud(localRepo());
    final book = cloudBook();
    final progress = const TopicProgress({
      'learning': 2,
      'understanding': 3,
      'revision': 1,
      'python': true,
    }).values;
    (book['progress'] as Json)['iterative'] = {...progress, 'token': 'before'};
    cloud.server.add(book);
    await cloud.save(
      jsonEncode({
        'books': [book],
        'pending': [
          {
            'p_id': 'cloud_book',
            'p_version': 1,
            'p_node': 'iterative',
            'p_expected': 'before',
            'p_operation': 'uncheck',
            'p_values': {...progress, 'learning': 0},
          },
        ],
      }),
    );
    final store = RoadmapStore(cloud);
    addTearDown(store.dispose);
    await store.start();
    expect(store.pendingCount, 0);
    final state = store.books.single.topic('iterative');
    expect(state.completed, isFalse);
    expect(state.understanding, 0);
    expect(state.needsRevision, isTrue);
    expect(state.checked('python'), isTrue);
    expect((book['progress'] as Json)['iterative']['understanding'], 0);
  });

  test(
    'demo updates preserve archived history and delete only the chosen roadmap',
    () async {
      final repo = localRepo();
      final store = RoadmapStore(RoadmapRepository(repo));
      addTearDown(store.dispose);
      await store.start();
      final definition = RoadmapDefinition.validate(fixture());
      await store.saveDefinition(definition);
      await store.saveDefinition(definition);
      await store.saveDefinition(
        RoadmapDefinition.validate(fixture(title: 'Second')),
      );
      expect(store.books, hasLength(2));
      final id = store.books.first.id;
      await store.updateTopic(id, 'iterative', {'python': true, 'problems': 4});
      await store.updateTopic(id, 'bounds', {
        'learning': 2,
        'understanding': 1,
        'revision': 3,
      });
      final stored = store.book(id)!;
      expect(stored.topic('iterative').checked('python'), isTrue);
      expect(stored.topic('iterative').checked('cpp'), isFalse);
      expect(stored.topic('iterative').completed, isFalse);
      expect(stored.topic('bounds').data['last_revised_at'], isNotNull);
      await expectLater(
        store.updateTopic(id, 'iterative', {'problems': -1}),
        throwsFormatException,
      );

      final revised = RoadmapDefinition.validate(
        fixture(binaryName: 'Search methods', includeBounds: false),
      );
      await store.saveDefinition(revised, current: stored);
      expect(store.book(id)!.definition.leaves, isNot(contains('bounds')));
      expect(store.book(id)!.topic('bounds').completed, isTrue);
      expect(store.book(id)!.topic('iterative').count('problems'), 4);
      await store.saveDefinition(definition, current: store.book(id));
      expect(store.book(id)!.definition.leaves, contains('bounds'));
      expect(store.book(id)!.topic('bounds').data['history'], hasLength(1));

      await repo.save({
        'data': {'sentinel': 42},
      });
      await store.saveDefinition(null, current: store.book(id));
      expect(store.books.single.definition.title, 'Second');
      expect((await repo.load())['data'], {'sentinel': 42});
    },
  );

  test(
    'offline queue survives restart and never overwrites another device',
    () async {
      final cloud = FakeRoadmapCloud(localRepo())..server.add(cloudBook());
      final original = RoadmapStore(cloud);
      await original.start();
      cloud.connected = false;
      await original.updateTopic('cloud_book', 'iterative', {'learning': 2});
      await original.updateTopic('cloud_book', 'iterative', {'python': true});
      await original.updateTopic('cloud_book', 'promises', {'learning': 1});
      await original.refresh();
      expect(original.pendingCount, 3);
      expect(
        original.topic(original.books.single, 'iterative').checked('python'),
        isTrue,
      );
      original.dispose();

      final restarted = RoadmapStore(cloud);
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(restarted.pendingCount, 3);
      final remote = cloud.server.single['progress'] as Json;
      remote['iterative'] = {'token': 'remote', 'learning': 1, 'cpp': true};
      cloud.connected = true;
      await restarted.refresh();
      expect(restarted.pendingCount, 0);
      expect(restarted.issue, contains('2 queued edits'));
      expect(restarted.books.single.topic('iterative').checked('cpp'), isTrue);
      expect(
        restarted.books.single.topic('iterative').checked('python'),
        isFalse,
      );
      expect(restarted.books.single.topic('promises').learning, 1);
    },
  );

  test(
    'legacy ratings and revision statuses map independently of completion',
    () {
      for (final (code, rating) in [
        (0, null),
        (1, Understanding.weak),
        (2, Understanding.weak),
        (3, Understanding.average),
        (4, Understanding.strong),
        (5, Understanding.strong),
      ]) {
        final progress = TopicProgress({'learning': 2, 'understanding': code});
        expect(progress.completed, isTrue);
        expect(progress.rating, rating);
        expect(progress.needsRevision, isFalse);
      }
      for (final code in [0, 1, 2, 3]) {
        final progress = TopicProgress({'learning': 1, 'revision': code});
        expect(progress.completed, isFalse);
        expect(progress.needsRevision, code == 1 || code == 2);
      }
    },
  );

  testWidgets(
    'Roadmap Manager previews the read-only tree and confirms deletion on wide screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = RoadmapStore(RoadmapRepository(localRepo()));
      addTearDown(store.dispose);
      await store.start();
      await store.saveDefinition(RoadmapDefinition.validate(fixture()));
      await store.saveDefinition(
        RoadmapDefinition.validate(fixture(title: 'Keep this roadmap')),
      );
      final id = store.books.first.id;
      await store.updateTopic(id, 'bounds', {
        'learning': 2,
        'understanding': 4,
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            theme: routineTheme(Brightness.light),
            home: const RoadmapManager(),
          ),
        ),
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('View Roadmap').first);
      expect(find.byType(Dialog), findsOneWidget);
      final dialog = find.byType(Dialog);
      Finder inDialog(String label) =>
          find.descendant(of: dialog, matching: find.text(label));
      await tap(inDialog('DSA'));
      for (final (label, closed, open) in [
        ('Searching', LucideIcons.package, LucideIcons.packageOpen),
        ('Binary search', LucideIcons.folder, LucideIcons.folderOpen),
        ('Bounds', LucideIcons.book, LucideIcons.bookOpen),
      ]) {
        final row = find.ancestor(
          of: inDialog(label),
          matching: find.byType(SyllabusTile),
        );
        expect(
          find.descendant(of: row, matching: find.byIcon(closed)),
          findsOneWidget,
        );
        await tap(inDialog(label));
        expect(
          find.descendant(of: row, matching: find.byIcon(open)),
          findsOneWidget,
        );
      }
      expect(
        inDialog('0/1 chapter · 1/2 topics · 1/1 subtopic'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.getTopLeft(inDialog('Lower and upper bounds')).dx,
        greaterThan(tester.getTopLeft(inDialog('Bounds')).dx),
      );
      expect(inDialog('Lower and upper bounds'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      await tap(inDialog('Full Stack Project'));
      expect(inDialog('Planning'), findsOneWidget);
      final projectRow = find.ancestor(
        of: inDialog('Planning'),
        matching: find.byType(SyllabusTile),
      );
      expect(
        find.descendant(
          of: projectRow,
          matching: find.byIcon(LucideIcons.book),
        ),
        findsOneWidget,
      );
      expect(inDialog('Searching'), findsNothing);
      await tap(inDialog('Close'));
      await tap(find.text('Delete').first);
      expect(find.textContaining('My roadmap'), findsWidgets);
      await tap(find.text('Cancel'));
      expect(store.books, hasLength(2));
      await tap(find.text('Delete').first);
      await tap(find.widgetWithText(FilledButton, 'Delete Roadmap'));
      expect(store.books.single.definition.title, 'Keep this roadmap');
      expect(store.book(id), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'adaptive tree lines and leaf controls fit long names at 320 px',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final root = RoadmapNode(
        node(
          'organization',
          'subject',
          'Computer Organization and Architecture',
          [
            node(
              'control',
              'chapter',
              'Hardwired and microprogrammed control unit design',
              [
                node(
                  'protocol',
                  'topic',
                  'HTTP/HTTPS, methods, headers and status codes',
                  [
                    node(
                      'long-leaf',
                      'subtopic',
                      'Common subexpression elimination',
                    ),
                  ],
                ),
              ],
            ),
            node('short', 'topic', 'Independent topic'),
          ],
        ),
      );
      TopicProgress progress(String id) =>
          const TopicProgress({'learning': 2, 'understanding': 4});
      final branches = RoadmapBranch.build([root], progress);
      final filtered = RoadmapBranch.build(
        [root],
        progress,
        query: 'Independent',
      );
      expect(filtered.single.containerDepth, 3);
      final rows = SyllabusRow.visible(branches, (_) => true);
      final leaf = rows.firstWhere((row) => row.branch.node.id == 'long-leaf');
      final colors = routineTheme(Brightness.dark).colorScheme;
      for (final scale in [1.0, 1.8]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: routineTheme(Brightness.dark),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: const Size(320, 650),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ListView(
                    children: [
                      for (final row in rows)
                        SyllabusTile(
                          row: row,
                          editable: true,
                          onCompletion: (_) {},
                          badge: row == leaf ? const Text('Strong') : null,
                          trailing: row == leaf
                              ? IconButton(
                                  tooltip: 'Revision',
                                  onPressed: () {},
                                  icon: const Icon(LucideIcons.rotateCcw),
                                )
                              : null,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final leafTitle = find.text('Common subexpression elimination');
        await tester.scrollUntilVisible(leafTitle, 140);
        await tester.pumpAndSettle();
        final tile = find.ancestor(
          of: find.text('Common subexpression elimination'),
          matching: find.byType(SyllabusTile),
        );
        final lines = tester
            .widgetList<ColoredBox>(
              find.descendant(of: tile, matching: find.byType(ColoredBox)),
            )
            .map((widget) => widget.color);
        expect(
          lines,
          containsAll([
            colors.primary.withValues(alpha: 0.44),
            infoTone(colors).withValues(alpha: 0.44),
            lavenderTone(colors).withValues(alpha: 0.44),
          ]),
        );
        final badge = tester.getCenter(find.text('Strong'));
        final revision = tester.getCenter(find.byTooltip('Revision'));
        expect(badge.dx, lessThan(revision.dx));
        expect(revision.dy, badge.dy);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'syllabus distribution follows roadmap selection and handles empty tracks',
    (tester) async {
      final store = RoadmapStore(RoadmapRepository(localRepo()));
      addTearDown(store.dispose);
      await store.start();
      await store.saveDefinition(RoadmapDefinition.validate(fixture()));
      final empty = fixture(title: 'Empty syllabus');
      for (final track in empty['tracks'] as List) {
        (track as Map)['children'] = [];
      }
      await store.saveDefinition(RoadmapDefinition.validate(empty));
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(home: const Scaffold(body: RoadmapPage())),
        ),
      );
      expect(find.text('40.0%'), findsOneWidget);
      final first = store.books.first;
      await store.updateTopic(first.id, 'iterative', {
        'learning': 2,
        'understanding': 2,
        'revision': 1,
      });
      await tester.pumpAndSettle();
      expect(find.text('40.0%'), findsOneWidget);
      final picker = find.byType(DropdownButtonFormField<String>);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Empty syllabus').last);
      await tester.pumpAndSettle();
      expect(find.text('0.0%'), findsNWidgets(4));
      expect(find.text('0 subjects'), findsOneWidget);
      expect(find.text('4 tracks'), findsOneWidget);
      await store.saveDefinition(null, current: store.books.last);
      await tester.pumpAndSettle();
      expect(find.text('40.0%'), findsOneWidget);
      await store.saveDefinition(null, current: first);
      await tester.pumpAndSettle();
      expect(find.text('Syllabus distribution'), findsNothing);
      expect(find.text('No roadmap configured.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Roadmap empty, import and DSA controls fit a 320 px screen in $brightness',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 900);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final store = RoadmapStore(RoadmapRepository(localRepo()));
        addTearDown(store.dispose);
        await store.start();
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: store,
            child: MaterialApp(
              theme: routineTheme(brightness),
              home: const Scaffold(body: RoadmapPage()),
            ),
          ),
        );
        expect(find.text('No roadmap configured.'), findsOneWidget);
        await tester.tap(find.text('Import Roadmap'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Import Roadmap'));
        await tester.pumpAndSettle();
        final editor = find.byType(TextField);
        expect(find.text('Choose JSON file'), findsNothing);
        expect(
          find.text(
            'Paste your roadmap JSON below. Include all four required tracks.',
          ),
          findsOneWidget,
        );
        expect(find.text('Waiting for input'), findsOneWidget);
        await tester.enterText(
          editor,
          '{"schema_version":2,"tracks":[{"id":"full_stack"',
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('1/4 detected'), findsOneWidget);
        final duplicate = fixture();
        final tracks = duplicate['tracks'] as List;
        final fullStackTrack = tracks.last as Map;
        final subjects = fullStackTrack['children'] as List;
        subjects.add(subjects.first);
        await tester.enterText(editor, jsonEncode(duplicate));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('Duplicate ID'), findsOneWidget);
        await tester.enterText(editor, jsonEncode(fixture()));
        await tester.pump(const Duration(milliseconds: 300));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final preview = find.text('Validate & Preview');
        await tester.ensureVisible(preview);
        await tester.pumpAndSettle();
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Import Roadmap'));
        await tester.pumpAndSettle();
        expect(store.books, hasLength(1));
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Syllabus distribution'), findsOneWidget);
        expect(find.text('Total tasks'), findsOneWidget);
        expect(find.text('4 subjects'), findsOneWidget);
        expect(find.text('4 tracks'), findsOneWidget);
        expect(find.text('40.0%'), findsOneWidget);
        expect(find.text('20.0%'), findsNWidgets(3));
        Finder course(String label) => find.descendant(
          of: find.byType(CourseSelector),
          matching: find.text(label),
        );
        final fullStack = tester.getTopLeft(course('Full Stack'));
        final project = tester.getTopLeft(course('Full Stack Project'));
        final dsa = tester.getTopLeft(course('DSA'));
        expect(project.dx, fullStack.dx);
        expect(project.dy, greaterThan(fullStack.dy));
        expect(dsa.dy, fullStack.dy);
        await tester.ensureVisible(course('DSA'));
        await tester.pumpAndSettle();
        await tester.tap(course('DSA'));
        await tester.pumpAndSettle();
        expect(find.text('40.0%'), findsOneWidget);
        expect(find.byTooltip('Sort topics'), findsNothing);
        final filter = find.byTooltip('Filter topics');
        await tester.ensureVisible(filter);
        await tester.pumpAndSettle();
        await tester.tap(filter);
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<RoadmapFilter>), findsNWidgets(7));
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        final search = find.widgetWithText(TextField, 'Search syllabus...');
        await tester.ensureVisible(search);
        await tester.pumpAndSettle();
        await tester.enterText(search, 'Iterative binary');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final topic = find.text('Iterative binary search');
        await tester.scrollUntilVisible(
          topic,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        final checkbox = find.byType(Checkbox);
        Future<void> tapControl(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        TopicProgress state() => store.books.single.topic('iterative');
        await tapControl(checkbox);
        await tester.pumpAndSettle();
        final modal = find.byType(AlertDialog);
        expect(modal, findsOneWidget);
        final okay = find.widgetWithText(FilledButton, 'Okay');
        expect(tester.widget<FilledButton>(okay).onPressed, isNull);
        expect(find.byType(Radio<Understanding>), findsNWidgets(3));
        final batteryIcons = [
          for (final icon in [
            LucideIcons.batteryLow,
            LucideIcons.batteryMedium,
            LucideIcons.batteryFull,
          ])
            tester.getCenter(find.byIcon(icon)),
        ];
        expect(batteryIcons.map((offset) => offset.dx).toSet(), hasLength(1));
        expect(batteryIcons[0].dy, lessThan(batteryIcons[1].dy));
        expect(batteryIcons[1].dy, lessThan(batteryIcons[2].dy));
        await tapControl(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(state().completed, isFalse);
        expect(state().rating, isNull);
        final revision = find.byTooltip(
          'Mark Iterative binary search for revision',
        );
        await tapControl(revision);
        await tester.pumpAndSettle();
        expect(state().needsRevision, isTrue);
        await tapControl(checkbox);
        await tester.pumpAndSettle();
        await tapControl(find.text('Strong'));
        await tapControl(okay);
        await tester.pumpAndSettle();
        expect(state().completed, isTrue);
        expect(state().rating, Understanding.strong);
        expect(state().needsRevision, isTrue);
        await tapControl(topic);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<RadioGroup<Understanding>>(
                find.byType(RadioGroup<Understanding>),
              )
              .groupValue,
          Understanding.strong,
        );
        await tapControl(find.text('Average'));
        await tapControl(okay);
        await tester.pumpAndSettle();
        expect(state().rating, Understanding.average);
        await tapControl(checkbox);
        await tester.pumpAndSettle();
        expect(state().completed, isFalse);
        expect(state().understanding, 0);
        expect(state().needsRevision, isTrue);
        expect(find.text('Average'), findsNothing);
        expect(find.text('Average: 0'), findsOneWidget);
        expect(find.text('0%'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await tester.tap(
          find.byTooltip('Clear revision for Iterative binary search'),
        );
        await tester.pumpAndSettle();
        expect(state().needsRevision, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
