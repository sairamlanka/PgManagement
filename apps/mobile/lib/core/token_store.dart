import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps tokens in the Android Keystore / iOS Keychain, never in plain preferences.
class TokenStore {
  TokenStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _access = 'access_token';
  static const _refresh = 'refresh_token';

  String? _cachedAccess;

  String? get accessToken => _cachedAccess;

  Future<String?> readRefresh() => _storage.read(key: _refresh);

  Future<void> load() async {
    _cachedAccess = await _storage.read(key: _access);
  }

  Future<void> save({required String accessToken, required String refreshToken}) async {
    _cachedAccess = accessToken;
    await _storage.write(key: _access, value: accessToken);
    await _storage.write(key: _refresh, value: refreshToken);
  }

  Future<void> clear() async {
    _cachedAccess = null;
    await _storage.delete(key: _access);
    await _storage.delete(key: _refresh);
  }
}
