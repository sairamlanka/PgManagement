import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import '../../core/token_store.dart';
import 'auth_models.dart';

class AuthRepository {
  AuthRepository(this.api, this.tokens);

  final ApiClient api;
  final TokenStore tokens;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<void> _saveTokens(Map<String, dynamic> data) =>
      tokens.save(accessToken: data['accessToken'] as String, refreshToken: data['refreshToken'] as String);

  Future<void> login(String identifier, String password) => _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/auth/login',
            data: {'identifier': identifier.trim(), 'password': password}, options: api.public);
        await _saveTokens(res.data!);
      });

  Future<void> registerOwner({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    String? businessName,
  }) =>
      _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/auth/register-owner',
            data: {
              'fullName': fullName,
              'email': email,
              'phone': phone,
              'password': password,
              if (businessName != null && businessName.isNotEmpty) 'businessName': businessName,
            },
            options: api.public);
        await _saveTokens(res.data!);
      });

  Future<Me> me() => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/me');
        return Me.fromJson(res.data!);
      });

  Future<void> forgotPassword(String identifier) => _guard(() async {
        await api.dio.post('/auth/forgot-password', data: {'identifier': identifier.trim()}, options: api.public);
      });

  Future<void> resetPassword(String token, String password) => _guard(() async {
        await api.dio.post('/auth/reset-password', data: {'token': token, 'password': password}, options: api.public);
      });

  Future<Map<String, dynamic>> inviteDetails(String token) => _guard(() async {
        final res = await api.dio
            .get<Map<String, dynamic>>('/auth/invite', queryParameters: {'token': token}, options: api.public);
        return res.data!;
      });

  Future<void> activate(String token, String password) => _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/auth/activate',
            data: {'token': token, 'password': password, 'acceptPrivacyNotice': true}, options: api.public);
        await _saveTokens(res.data!);
      });

  Future<void> logout() async {
    try {
      await api.dio.post('/auth/logout');
    } catch (_) {
      // Signing out locally must work even offline.
    }
    await tokens.clear();
  }
}

final authRepositoryProvider =
    Provider<AuthRepository>((ref) => AuthRepository(ref.watch(apiClientProvider), ref.watch(tokenStoreProvider)));
