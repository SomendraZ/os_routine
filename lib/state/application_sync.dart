import '../data/repository.dart';
import 'roadmap_store.dart';
import 'routine_store.dart';

enum ProgressExport {
  complete('Complete progress', 'Routine and Roadmap data.'),
  routine(
    'Routine progress',
    'Daily activities, study hours and historical records.',
  ),
  roadmap(
    'Roadmap progress',
    'Completed topics, understanding and revision status.',
  );

  const ProgressExport(this.label, this.description);
  final String label, description;
  String get type => '${name}_progress';
  bool get includesRoutine => this != roadmap;
  bool get includesRoadmap => this != routine;
}

class ApplicationSync {
  const ApplicationSync(this.routine, this.roadmap);
  final RoutineStore routine;
  final RoadmapStore roadmap;

  bool get syncing =>
      routine.syncing || roadmap.syncing || routine.busy || roadmap.managing;
  int get pending => routine.pendingCount + roadmap.pendingCount;
  String get routineStatus => _status(
    routine.demo,
    routine.syncing || routine.busy,
    routine.offline,
    routine.pendingCount,
    routine.cacheError ||
        routine.syncError != null ||
        routine.conflictCount > 0,
    routine.lastSuccessfulSync,
  );
  String get roadmapStatus => _status(
    roadmap.repository.demo,
    roadmap.syncing || roadmap.managing,
    roadmap.offline,
    roadmap.pendingCount,
    roadmap.cacheError ||
        roadmap.syncError != null ||
        roadmap.conflictCount > 0,
    roadmap.lastSuccessfulSync,
  );
  String _status(
    bool demo,
    bool working,
    bool offline,
    int pending,
    bool failed,
    DateTime? success,
  ) {
    if (working) return 'Syncing';
    if (offline) return 'Offline';
    if (failed) return 'Sync failed';
    if (pending > 0) return 'Pending changes';
    if (demo) return 'Local demo';
    return success == null ? 'Waiting to sync' : 'Synced';
  }

  String get status {
    final states = [routineStatus, roadmapStatus];
    for (final label in [
      'Syncing',
      'Sync failed',
      'Offline',
      'Pending changes',
      'Waiting to sync',
      'Local demo',
    ]) {
      if (states.contains(label)) return label;
    }
    return 'Synced';
  }

  DateTime? get lastSuccessful {
    final left = routine.lastSuccessfulSync;
    final right = roadmap.lastSuccessfulSync;
    if (left == null || right == null) return null;
    return left.isBefore(right) ? left : right;
  }

  Future<void> refresh() async {
    await Future.wait([routine.refresh(), roadmap.refresh()]);
  }

  Json export(ProgressExport selection) {
    if (routine.repository.owner != roadmap.repository.owner) {
      throw StateError(
        'The active account changed. Reopen Settings before exporting.',
      );
    }
    if (selection.includesRoutine &&
        (routine.loading ||
            routine.disposed ||
            routine.cacheError ||
            !routine.demo && !routine.hasSnapshot)) {
      throw StateError(
        'Routine data is unavailable. Sync this account before exporting Routine progress.',
      );
    }
    if (selection.includesRoadmap &&
        (roadmap.loading ||
            roadmap.cacheError ||
            !roadmap.repository.demo && !roadmap.hasSnapshot)) {
      throw StateError(
        'Roadmap data is unavailable. Sync this account before exporting Roadmap progress.',
      );
    }
    return jsonClone({
      'schema_version': 2,
      'application': 'RoutineOS',
      'export_type': selection.type,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'timezone': 'Asia/Kolkata',
      'synchronization': {
        'status': switch (selection) {
          ProgressExport.complete => status,
          ProgressExport.routine => routineStatus,
          ProgressExport.roadmap => roadmapStatus,
        },
        'pending_changes':
            (selection.includesRoutine ? routine.pendingCount : 0) +
            (selection.includesRoadmap ? roadmap.pendingCount : 0),
        if (selection.includesRoutine)
          'routine': {
            'status': routineStatus,
            'remote_verified_this_session': routine.lastSuccessfulSync != null,
            'unapplied_changes': routine.conflictCount,
          },
        if (selection.includesRoadmap)
          'roadmap': {
            'status': roadmapStatus,
            'remote_verified_this_session': roadmap.lastSuccessfulSync != null,
            'unapplied_changes': roadmap.conflictCount,
          },
      },
      if (selection.includesRoutine) 'routine': routine.progressSnapshot(),
      if (selection.includesRoadmap) 'roadmap': roadmap.progressSnapshot(),
    });
  }
}
