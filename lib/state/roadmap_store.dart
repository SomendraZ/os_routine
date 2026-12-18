import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repository.dart';
import '../data/roadmap_repository.dart';
import '../domain/roadmap.dart';

class RoadmapBook {
  RoadmapBook(this.row)
    : definition = RoadmapDefinition.validate(
        roadmapObject(row['definition'], 'Definition'),
      ),
      progress = roadmapObject(row['progress'], 'Progress');

  final Json row;
  final RoadmapDefinition definition;
  final Json progress;
  String get id => row['id'] as String;
  int get version => row['version'] as int;
  TopicProgress topic(String node) => TopicProgress(
    (progress[node] as Map?)?.cast<String, dynamic>() ?? const {},
  );

  Json get backup => {
    'kind': 'routineos_roadmap_progress',
    'backup_version': 1,
    'definition': definition.data,
    'progress': {
      for (final entry in progress.entries)
        entry.key: (roadmapObject(entry.value, 'Progress')..remove('token')),
    },
  };
}

class RoadmapStore extends ChangeNotifier {
  RoadmapStore(this.repository);
  final RoadmapRepository repository;
  List<RoadmapBook> _books = [];
  List<Json> _pending = [];
  Map<(String, int, String), Json> _pendingTopics = {};
  Future<void> _local = Future.value();
  Future<void>? _sync;
  bool _disposed = false;
  bool loading = true;
  bool managing = false;
  bool syncing = false;
  bool offline = false;
  String? _notice;
  String? _syncIssue;
  String? get issue => _syncIssue ?? _notice;
  bool get canDismissIssue =>
      !_cacheFailed && _syncIssue == null && _notice != null;
  bool _cacheFailed = false;
  bool _hasSnapshot = false;
  bool get hasSnapshot => _hasSnapshot;
  bool get cacheError => _cacheFailed;
  String? get syncError => _syncIssue;
  DateTime? lastSuccessfulSync;
  final List<Json> _conflicts = [];
  int get conflictCount => _conflicts.length;

  List<RoadmapBook> get books => List.unmodifiable(_books);
  int get pendingCount => _pending.length;
  String get syncLabel => _cacheFailed
      ? 'Local storage error'
      : repository.demo
      ? 'Local demo'
      : syncing
      ? 'Synchronizing'
      : offline
      ? 'Offline or server unavailable'
      : _syncIssue != null
      ? 'Sync error'
      : _pending.isNotEmpty
      ? '${_pending.length} pending'
      : _hasSnapshot
      ? 'Up to date'
      : 'Waiting to sync';

  void _setPending(List<Json> pending) {
    _pending = pending;
    _pendingTopics = {
      for (final item in pending)
        (
          item['p_id'] as String,
          item['p_version'] as int,
          item['p_node'] as String,
        ): item,
    };
  }

  RoadmapBook? book(String id) =>
      _books.where((book) => book.id == id).firstOrNull;

  TopicProgress topic(RoadmapBook book, String node) {
    final pending = _pendingTopics[(book.id, book.version, node)];
    if (pending == null) return book.topic(node);
    return TopicProgress({
      ...book.topic(node).data,
      ...roadmapObject(pending['p_values'], 'Pending progress'),
      'token': pending['p_operation'],
      if (pending['queued_at'] case final String stamp) ...{
        'updated_at': stamp,
        if (book.topic(node).data['completed_at'] == null &&
            pending['p_values']['learning'] == 2)
          'completed_at': stamp,
      },
    });
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    try {
      final raw = await repository.load();
      if (raw != null) {
        final cached = roadmapObject(jsonDecode(raw), 'Roadmap cache');
        _books = _decodeBooks(cached['books']);
        _hasSnapshot = cached['verified_snapshot'] == true || _books.isNotEmpty;
        _conflicts.addAll((cached['conflicts'] as List? ?? []).cast<Json>());
        _setPending(
          (cached['pending'] as List)
              .map((item) => roadmapObject(item, 'Queued progress'))
              .toList(),
        );
      }
    } catch (error, stack) {
      _cacheFailed = true;
      _report(
        'Could not read the saved roadmap cache. Changes are disabled to protect pending progress.',
        error,
        stack,
      );
    } finally {
      loading = false;
      _emit();
    }
    await refresh();
  }

  List<RoadmapBook> _decodeBooks(Object? data) => (data as List)
      .map((row) => RoadmapBook(roadmapObject(row, 'Roadmap')))
      .toList();

  Future<void> _commit(List<RoadmapBook> books, List<Json> pending) async {
    await repository.save(
      jsonEncode({
        'books': books.map((book) => book.row).toList(),
        'pending': pending,
        'conflicts': _conflicts,
        'verified_snapshot': _hasSnapshot,
      }),
    );
    _books = books;
    _setPending(pending);
    _emit();
  }

  Future<void> _write(Future<void> Function() action) {
    final next = _local.then((_) async {
      if (_disposed || _cacheFailed) {
        throw StateError('Roadmap storage is unavailable.');
      }
      await action();
    });
    _local = next.then((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> updateTopic(String bookId, String node, Json changes) async {
    if (managing || loading || _cacheFailed) {
      throw StateError('Roadmap changes are unavailable right now.');
    }
    await _write(() async {
      final current = book(bookId);
      final leaf = current?.definition.leaves[node];
      if (current == null || leaf == null) {
        throw StateError('This topic no longer exists.');
      }
      final previous = topic(current, node);
      final values = TopicProgress.validateBackup({
        ...previous.values,
        if (!previous.completed) 'understanding': 0,
        ...changes,
      });
      _validatePractice(leaf, previous, values);
      if (mapEquals(previous.values, values)) return;
      final operation = roadmapUuid();
      if (repository.demo) {
        await _commit([
          for (final item in _books)
            if (item.id == bookId)
              _localProgress(current, {
                node: (values: values, operation: operation),
              })
            else
              item,
        ], _pending);
      } else {
        await _commit(_books, [
          ..._pending,
          {
            'p_id': bookId,
            'p_version': current.version,
            'p_node': node,
            'p_expected': previous.token,
            'p_operation': operation,
            'p_values': values,
            'base': previous.values,
            'base_revision_events':
                (previous.data['history'] as List?)?.length ?? 0,
            'chained': _pendingTopics.containsKey((
              bookId,
              current.version,
              node,
            )),
            'queued_at': DateTime.now().toUtc().toIso8601String(),
          },
        ]);
      }
    });
    unawaited(refresh());
  }

  void _validatePractice(
    RoadmapNode node,
    TopicProgress previous,
    Json values,
  ) {
    final old = previous.values;
    for (final field in ['python', 'cpp', 'practical', 'problems', 'pyqs']) {
      if (!node.applies(field) && values[field] != old[field]) {
        throw StateError('That practice field does not apply to ${node.name}.');
      }
    }
  }

  RoadmapBook _localProgress(
    RoadmapBook current,
    Map<String, ({Json values, String operation})> updates,
  ) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    return RoadmapBook({
      ...current.row,
      'progress': {
        ...current.progress,
        for (final entry in updates.entries)
          entry.key: _localRecord(
            current.topic(entry.key),
            entry.value.values,
            entry.value.operation,
            timestamp,
          ),
      },
    });
  }

  Json _localRecord(
    TopicProgress previous,
    Json values,
    String operation,
    String timestamp,
  ) {
    final next = TopicProgress(values);
    final changed = previous.revision != next.revision;
    return {
      ...values,
      'token': operation,
      'updated_at': timestamp,
      'completed_at':
          previous.data['completed_at'] ?? (next.completed ? timestamp : null),
      'last_revised_at': changed && next.revision == 3
          ? timestamp
          : previous.data['last_revised_at'],
      'history': [
        ...previous.data['history'] as List? ?? [],
        if (changed) {'revision': next.revision, 'at': timestamp},
      ],
    };
  }

  Future<void> refresh() {
    if (repository.demo || _disposed || loading || _cacheFailed || managing) {
      return Future.value();
    }
    return _sync ??= _refresh().whenComplete(() {
      _sync = null;
      if (_pending.isNotEmpty && _syncIssue == null) unawaited(refresh());
    });
  }

  Future<void> _refresh() async {
    syncing = true;
    _emit();
    try {
      final handled = <String>{};
      final rejected = <String>{};
      await _local;
      // Include edits made while another operation is on the network.
      while (!_disposed) {
        final operation = _pending
            .where((item) => !handled.contains(item['p_operation']))
            .firstOrNull;
        if (operation == null) break;
        final token = operation['p_operation'] as String;
        try {
          final base = operation['base'] as Map?;
          final proposed = TopicProgress.validateBackup(operation['p_values']);
          final changedCompletion =
              base != null &&
              (base['learning'] != proposed['learning'] ||
                  base['understanding'] != proposed['understanding']);
          final patch = <String, dynamic>{
            if (base != null)
              for (final key in [
                'revision',
                'python',
                'cpp',
                'practical',
                'problems',
                'pyqs',
              ])
                if (base[key] != proposed[key]) key: proposed[key],
            if (changedCompletion) ...{
              'learning': proposed['learning'],
              'understanding': proposed['understanding'],
            },
          };
          Future<TopicProgress?> latestProgress() async {
            final current =
                _decodeBooks(await repository.rpc('roadmap_snapshot', {}))
                    .where(
                      (book) =>
                          book.id == operation['p_id'] &&
                          book.version == operation['p_version'],
                    )
                    .firstOrNull;
            final node = operation['p_node'] as String;
            return current != null &&
                    current.definition.leaves.containsKey(node)
                ? current.topic(node)
                : null;
          }

          var outbound = operation;
          if (operation['chained'] == true && base != null) {
            final latest = await latestProgress();
            if (latest != null && latest.token == operation['p_expected']) {
              outbound = {
                ...operation,
                'p_values': {...latest.values, ...patch},
              };
            }
          }
          var result = await _push(outbound);
          // Never replay a stale completion/rating change. A standalone revision
          // toggle can be rebased without touching the remote completion state.
          if (result == 'conflict' &&
              patch.length == 1 &&
              patch.containsKey('revision')) {
            final latest = await latestProgress();
            if (latest != null &&
                latest.revision == base!['revision'] &&
                ((latest.data['history'] as List?)?.length ?? 0) ==
                    operation['base_revision_events']) {
              result = await _push({
                ...operation,
                'p_expected': latest.token,
                'p_values': {...latest.values, ...patch},
              });
            }
          }
          if (result != 'applied') rejected.add(token);
        } catch (error, stack) {
          if (error is! PostgrestException || error.code != 'P0001') rethrow;
          debugPrint('Roadmap progress rejected: $error\n$stack');
          rejected.add(token);
        }
        handled.add(token);
      }
      final snapshot = _decodeBooks(
        await repository.rpc('roadmap_snapshot', {}),
      );
      await _write(() async {
        final previousCount = _conflicts.length;
        final verified = _hasSnapshot;
        _hasSnapshot = true;
        _conflicts.addAll(
          _pending.where((op) => rejected.contains(op['p_operation'])),
        );
        try {
          await _commit(snapshot, [
            for (final operation in _pending)
              if (!handled.contains(operation['p_operation'])) operation,
          ]);
        } catch (_) {
          _hasSnapshot = verified;
          _conflicts.removeRange(previousCount, _conflicts.length);
          rethrow;
        }
      });
      if (rejected.isNotEmpty) {
        _notice =
            '${rejected.length} queued edits could not sync because a topic changed, was removed, or was rejected. The latest saved progress is shown.';
      }
      offline = false;
      _syncIssue = null;
      if (pendingCount == 0 && conflictCount == 0) {
        lastSuccessfulSync = DateTime.now().toUtc();
      }
    } catch (error, stack) {
      offline = RoadmapRepository.isConnectionFailure(error);
      _syncIssue = RoadmapRepository.isMissingMigration(error)
          ? 'Apply the Study Roadmaps migration to enable roadmap sync.'
          : 'Could not sync roadmaps. Pending edits are saved on this device.';
      debugPrint('Roadmap sync: $error\n$stack');
    } finally {
      syncing = false;
      _emit();
    }
  }

  Future<Object?> _push(Json operation) =>
      repository.rpc('roadmap_save_progress', {
        for (final entry in operation.entries)
          if (entry.key.startsWith('p_')) entry.key: entry.value,
        'p_values': TopicProgress.validateBackup(operation['p_values']),
      });

  Json progressSnapshot() {
    Json counts(Iterable<RoadmapNode> nodes, RoadmapBook book) {
      final states = {
        for (final node in nodes)
          if (node.leaf) node.id: topic(book, node.id),
      }.values;
      return {
        'total': states.length,
        'completed': states.where((state) => state.completed).length,
        'needs_revision': states.where((state) => state.needsRevision).length,
        'understanding': {
          for (final rating in Understanding.values)
            rating.name: states.where((state) => state.rating == rating).length,
        },
      };
    }

    Json record(Json operation) => {
      'roadmap_id': operation['p_id'],
      'version': operation['p_version'],
      'node_id': operation['p_node'],
      ...TopicProgress.validateBackup(operation['p_values']),
      if (operation['queued_at'] case final String stamp) 'queued_at': stamp,
    };
    return {
      'roadmap_definitions': [
        for (final book in _books)
          {
            'id': book.id,
            'version': book.version,
            'created_at': book.row['created_at'],
            'updated_at': book.row['updated_at'],
            'definition': book.definition.data,
          },
      ],
      'topic_progress': [
        for (final book in _books)
          for (final id in {
            ...book.progress.keys,
            ..._pendingTopics.keys
                .where((key) => key.$1 == book.id && key.$2 == book.version)
                .map((key) => key.$3),
          })
            _exportTopic(book, id),
      ],
      'pending_topic_changes': _pending.map(record).toList(),
      'unapplied_topic_changes': _conflicts.map(record).toList(),
      'summary': [
        for (final book in _books)
          {
            'roadmap_id': book.id,
            'overall': counts(book.definition.nodes, book),
            'subjects': [
              for (final node in book.definition.nodes)
                if (node.type == 'subject')
                  {'node_id': node.id, ...counts(node.descendants, book)},
            ],
          },
      ],
    };
  }

  Json _exportTopic(RoadmapBook book, String id) {
    final state = topic(book, id);
    return {
      'roadmap_id': book.id,
      'node_id': id,
      'archived': !book.definition.leaves.containsKey(id),
      ...state.values,
      'understanding': state.rating?.code ?? 0,
      'completed': state.completed,
      'needs_revision': state.needsRevision,
      'sync_state': _pendingTopics.containsKey((book.id, book.version, id))
          ? 'pending'
          : repository.demo
          ? 'local'
          : 'synced',
      for (final field in [
        'completed_at',
        'last_revised_at',
        'updated_at',
        'history',
      ])
        if (state.data.containsKey(field)) field: state.data[field],
    };
  }

  void dismissIssue() {
    _notice = null;
    _emit();
  }

  void _report(String message, Object error, StackTrace stack) {
    _notice = message;
    debugPrint('Roadmap: $message\n$error\n$stack');
    _emit();
  }

  Future<void> _manage(
    Future<void> Function() action, {
    bool deleting = false,
  }) async {
    if (managing || loading || _cacheFailed) {
      throw StateError('Roadmap storage is busy or unavailable.');
    }
    managing = true;
    _emit();
    try {
      await _local;
      if (!repository.demo) {
        if (_sync != null) await _sync;
        if (!deleting && _pending.isNotEmpty) await _refresh();
        if (!deleting && _pending.isNotEmpty) {
          throw StateError(
            'Sync pending topic edits before changing the roadmap.',
          );
        }
      }
      await action();
      if (!repository.demo) await _refresh();
    } finally {
      managing = false;
      _emit();
    }
  }

  Future<void> saveDefinition(
    RoadmapDefinition? definition, {
    RoadmapBook? current,
  }) => _manage(() async {
    if (current != null && book(current.id)?.version != current.version) {
      throw StateError(
        'This roadmap changed. Refresh and review the operation again.',
      );
    }
    if (definition == null && current == null) {
      throw StateError('Choose a roadmap to delete.');
    }
    if (!repository.demo) {
      await repository.rpc('roadmap_manage', {
        'p_id': current?.id,
        'p_version': current?.version,
        'p_definition': definition?.data,
      });
    }
    if (definition == null) {
      final deletedId = current!.id;
      await _write(
        () => _commit(
          _books.where((item) => item.id != deletedId).toList(),
          _pending
              .where((operation) => operation['p_id'] != deletedId)
              .toList(),
        ),
      );
      return;
    }
    if (!repository.demo) return;
    await _write(() async {
      final canonical = jsonEncode(definition.data);
      if (current == null &&
              _books.any(
                (item) => jsonEncode(item.definition.data) == canonical,
              ) ||
          current != null && jsonEncode(current.definition.data) == canonical) {
        return;
      }
      final timestamp = DateTime.now().toUtc().toIso8601String();
      final next = RoadmapBook({
        'id': current?.id ?? roadmapUuid(),
        'version': (current?.version ?? 0) + 1,
        'created_at': current?.row['created_at'] ?? timestamp,
        'updated_at': timestamp,
        'definition': definition.data,
        'progress': current?.progress ?? {},
      });
      await _commit([
        for (final item in _books) item.id == current?.id ? next : item,
        if (current == null) next,
      ], _pending);
    });
  }, deleting: definition == null);

  Future<void> restore(
    RoadmapBook current,
    Map<String, Json> values,
  ) => _manage(() async {
    if (book(current.id)?.version != current.version) {
      throw StateError('The definition changed. Review the backup again.');
    }
    final latest = book(current.id)!;
    final updates = <String, ({Json values, String operation})>{};
    for (final entry in values.entries) {
      final node = latest.definition.leaves[entry.key];
      final previous = latest.topic(entry.key);
      if (node == null || previous.token != current.topic(entry.key).token) {
        throw StateError(
          'Progress changed. Refresh and review the backup again.',
        );
      }
      final validated = TopicProgress.validateBackup(entry.value);
      _validatePractice(node, previous, validated);
      updates[entry.key] = (values: validated, operation: roadmapUuid());
    }
    if (repository.demo) {
      await _write(
        () => _commit([
          for (final item in _books)
            if (item.id == current.id) _localProgress(item, updates) else item,
        ], _pending),
      );
      return;
    }
    await repository.rpc('roadmap_restore', {
      'p_id': current.id,
      'p_version': current.version,
      'p_entries': [
        for (final entry in updates.entries)
          {
            'node': entry.key,
            'operation': entry.value.operation,
            'expected': current.topic(entry.key).token,
            'values': entry.value.values,
          },
      ],
    });
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
