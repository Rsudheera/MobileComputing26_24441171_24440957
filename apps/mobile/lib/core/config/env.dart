import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Typed access to the values in the `.env` file.
///
/// Call [Env.load] once at startup, before reading any value.
abstract final class Env {
  static const _fileName = '.env';

  static Future<void> load() => dotenv.load(fileName: _fileName);

  static String get supabaseUrl => _required('SUPABASE_URL');
  static String get supabasePublishableKey =>
      _required('SUPABASE_PUBLISHABLE_KEY');

  static String _required(String key) {
    final value = dotenv.maybeGet(key)?.trim() ?? '';
    if (value.isEmpty) {
      throw StateError(
        'Missing "$key" in $_fileName. '
        'Copy .env.example to .env and fill in your Supabase values.',
      );
    }
    return value;
  }
}
