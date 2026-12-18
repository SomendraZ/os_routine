import 'package:supabase_flutter/supabase_flutter.dart';

import 'repository.dart';

class RoadmapRepository {
  RoadmapRepository(this.routine);
  final RoutineRepository routine;
  bool get demo => routine.demo;
  String get owner => routine.owner;
  String get _key => 'routine_os.roadmap.v1.$owner';

  Future<String?> load() => routine.storage.getString(_key);
  Future<void> save(String value) => routine.storage.setString(_key, value);

  Future<Object?> rpc(String name, Json values) async {
    final client = routine.client!;
    if (client.auth.currentUser?.id != owner) {
      throw StateError('The active roadmap account changed.');
    }
    final Object? result = await client.rpc(
      name,
      params: {...values, 'p_owner': owner},
    );
    if (client.auth.currentUser?.id != owner) {
      throw StateError('The active roadmap account changed.');
    }
    return result;
  }

  static bool isMissingMigration(Object error) =>
      error is PostgrestException && error.code == 'PGRST202';

  static bool isConnectionFailure(Object error) =>
      error is! PostgrestException ||
      (error.code?.startsWith('08') ?? false) ||
      const {
        '57014',
        'PGRST000',
        'PGRST001',
        'PGRST002',
        'PGRST003',
      }.contains(error.code);
}
