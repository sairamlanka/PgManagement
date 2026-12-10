/// Build-time configuration. The publishable key is meant to be in the app: every table is locked and each
/// database function checks who is calling, so the key alone gives access to nothing.
/// Override with --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://zslkfgzaxtafmmothnbn.supabase.co');
  static const supabaseKey =
      String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY', defaultValue: 'sb_publishable_vqkSL_lsPgMlQWUiQAt7Ow_5oDW9bl-');

  /// Where invite and password-reset emails send the user back to.
  static const appLinkBase = 'pgmanager://app';
}
