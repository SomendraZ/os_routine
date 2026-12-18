import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef Json = Map<String, dynamic>;
Json jsonClone(Json source) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(source)) as Map);

class RoutineRepository {
  RoutineRepository(this.storage, this.client, this.owner);
  final SharedPreferencesAsync storage;
  final SupabaseClient? client;
  final String owner;
  String get _key => 'routine_os.v1.$owner';
  bool get demo => client == null;

  Future<Json> load() async {
    final raw = await storage.getString(_key);
    return raw == null ? {} : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<void> save(Json json) => storage.setString(_key, jsonEncode(json));

  void _checkOwner() {
    if (client?.auth.currentUser?.id != owner) {
      throw StateError('The active account changed.');
    }
  }

  Future<Json> snapshot(String date) async {
    _checkOwner();
    final result = await client!.rpc(
      'routine_snapshot',
      params: {'p_date': date, 'p_owner': owner},
    );
    _checkOwner();
    return Map<String, dynamic>.from(result as Map);
  }

  Future<Json> importTimetable(String start, String end, Json data) async {
    _checkOwner();
    final result = await client!.rpc(
      'import_timetable_and_snapshot',
      params: {
        'p_start': start,
        'p_end': end,
        'p_data': data,
        'p_owner': owner,
      },
    );
    _checkOwner();
    return Map<String, dynamic>.from(result as Map);
  }

  Future<List<Json>> timetableConflicts(String start, String end) async {
    _checkOwner();
    final result = await client!.rpc(
      'timetable_conflicts',
      params: {'p_start': start, 'p_end': end, 'p_owner': owner},
    );
    _checkOwner();
    return (result as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Json> deleteTimetable(String id) async {
    _checkOwner();
    final result = await client!.rpc(
      'purge_timetable_version',
      params: {'p_template': id, 'p_owner': owner},
    );
    _checkOwner();
    return Map<String, dynamic>.from(result as Map);
  }

  Future<void> mutate(String name, Json params) async {
    _checkOwner();
    await client!.rpc(name, params: {...params, 'p_owner': owner});
    _checkOwner();
  }
}
