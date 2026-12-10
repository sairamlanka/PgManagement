import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

/// An error the app can show: a stable code and a human message.
class ApiException implements Exception {
  ApiException(this.code, this.message, {this.status});

  final String code;
  final String message;
  final int? status;

  factory ApiException.from(Object error) {
    if (error is ApiException) return error;
    if (error is PostgrestException) {
      // Database functions raise SQLSTATE PTxyz with the app code in the hint.
      final status = RegExp(r'^PT(\d{3})$').firstMatch(error.code ?? '')?.group(1);
      if (status != null) return ApiException(error.hint ?? 'ERROR', error.message, status: int.parse(status));
      if (error.code == '42501') return ApiException('FORBIDDEN', 'You are not allowed to do this.', status: 403);
      return ApiException('UNKNOWN', 'Something went wrong. Please try again.');
    }
    if (error is FunctionException) {
      final d = error.details;
      if (d is Map && d['code'] != null) return ApiException('${d['code']}', '${d['message']}', status: error.status);
      return ApiException('UNKNOWN', 'Something went wrong. Please try again.', status: error.status);
    }
    if (error is AuthException) {
      final msg = switch (error.code) {
        'invalid_credentials' => 'Email or password is incorrect',
        'email_not_confirmed' => 'Confirm your email first. Check your inbox for the link.',
        'user_already_exists' || 'email_exists' => 'An account with this email already exists',
        'weak_password' => 'Choose a stronger password',
        'over_request_rate_limit' || 'over_email_send_rate_limit' => 'Too many attempts. Try again in a few minutes.',
        _ => error.message,
      };
      return ApiException(error.code ?? 'AUTH', msg, status: int.tryParse(error.statusCode ?? ''));
    }
    if (error is SocketException || error is TimeoutException || error is HttpException) {
      return ApiException('NETWORK', 'Could not reach the server. Check your connection.');
    }
    return ApiException('UNKNOWN', 'Something went wrong. Please try again.');
  }

  @override
  String toString() => message;
}

/// Thin wrapper over Supabase: database functions (rpc) and Edge Functions, with errors mapped to ApiException.
class Backend {
  Backend([this._client]);
  final SupabaseClient? _client;

  /// Looked up on first use, so screens can be built in tests without a live Supabase.
  SupabaseClient get client => _client ?? Supabase.instance.client;

  Future<T> rpc<T>(String fn, [Map<String, dynamic>? params]) async {
    try {
      // Drop nulls so the function's own defaults apply.
      final p = params == null ? null : (Map.of(params)..removeWhere((_, v) => v == null));
      return await client.rpc(fn, params: p) as T;
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<dynamic> function(String name,
      {Object? body, HttpMethod method = HttpMethod.post, Map<String, dynamic>? query, List<http.MultipartFile>? files}) async {
    try {
      final res = await client.functions.invoke(name, body: body, method: method, queryParameters: query, files: files);
      return res.data;
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}

/// Keeps the Supabase session in the Android Keystore / iOS Keychain instead of plain preferences.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;
  static const _key = 'supabase_session';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: _key);

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) => _storage.write(key: _key, value: persistSessionString);
}

Future<void> initBackend() => Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseKey,
      authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
    );
