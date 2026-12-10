/// Build-time configuration. Pass with --dart-define=API_BASE_URL=https://api.example.com/api/v1
class AppConfig {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    // Android emulator reaches the host machine on 10.0.2.2.
    defaultValue: 'http://10.0.2.2:3000/api/v1',
  );
}
