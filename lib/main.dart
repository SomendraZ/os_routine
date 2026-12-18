import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  SupabaseClient? client;
  if (url.isNotEmpty || key.isNotEmpty) {
    try {
      if (url.isEmpty || key.isEmpty) {
        throw const FormatException('Missing Supabase configuration.');
      }
      await Supabase.initialize(url: url, publishableKey: key);
      client = Supabase.instance.client;
    } catch (_) {
      runApp(
        RoutineApp(
          storage: SharedPreferencesAsync(),
          startupError:
              'RoutineOS could not start Supabase. Check SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY and restart.',
        ),
      );
      return;
    }
  }
  runApp(RoutineApp(storage: SharedPreferencesAsync(), client: client));
}
