/// Supabase Backend Configuration.
///
/// Enter your project URL and public Anon Key here.
/// Never put your service_role secret here; client access is protected via RLS.
class SupabaseConfig {
  /// Replace with your Supabase Project URL (e.g. 'https://xyzcompany.supabase.co')
  static const String supabaseUrl = 'https://placeholder-project.supabase.co';

  /// Replace with your Supabase Anon (Public) Key
  static const String supabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.placeholder.anon_key';

  /// Check whether valid credentials have been configured
  static bool get isConfigured =>
      supabaseUrl != 'https://placeholder-project.supabase.co' &&
      !supabaseUrl.contains('placeholder') &&
      !supabaseAnonKey.contains('placeholder');
}
