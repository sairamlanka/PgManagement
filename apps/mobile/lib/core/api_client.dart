import 'dart:async';

import 'package:dio/dio.dart';

import 'config.dart';
import 'token_store.dart';

/// Error shape returned by the API: { code, message, requestId }.
class ApiException implements Exception {
  ApiException(this.code, this.message, {this.status});

  final String code;
  final String message;
  final int? status;

  factory ApiException.from(Object error) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['code'] != null) {
        final msg = data['message'];
        return ApiException(
          data['code'] as String,
          msg is List ? msg.join('\n') : '$msg',
          status: error.response?.statusCode,
        );
      }
      if (error.type == DioExceptionType.connectionError || error.type == DioExceptionType.connectionTimeout) {
        return ApiException('NETWORK', 'Could not reach the server. Check your connection.');
      }
    }
    return ApiException('UNKNOWN', 'Something went wrong. Please try again.');
  }

  @override
  String toString() => message;
}

/// Dio client that attaches the access token and transparently rotates it once on a 401.
class ApiClient {
  ApiClient(this.tokens, {Dio? dio, this.onSessionExpired})
      : dio = dio ??
            Dio(BaseOptions(
              baseUrl: AppConfig.apiBaseUrl,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              contentType: 'application/json',
            )) {
    this.dio.interceptors.add(InterceptorsWrapper(onRequest: _onRequest, onError: _onError));
  }

  final Dio dio;
  final TokenStore tokens;
  void Function()? onSessionExpired;
  Future<bool>? _refreshing;

  void _onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = tokens.accessToken;
    if (token != null && options.extra['auth'] != false) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final isAuthCall = err.requestOptions.extra['auth'] == false || err.requestOptions.extra['retried'] == true;
    if (err.response?.statusCode != 401 || isAuthCall) return handler.next(err);

    // One refresh at a time; concurrent 401s wait for the same refresh.
    _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
    final ok = await _refreshing!;
    if (!ok) {
      onSessionExpired?.call();
      return handler.next(err);
    }
    final retry = err.requestOptions
      ..extra['retried'] = true
      ..headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    try {
      handler.resolve(await dio.fetch(retry));
    } on DioException catch (e) {
      handler.next(e);
    }
  }

  Future<bool> _refresh() async {
    final refresh = await tokens.readRefresh();
    if (refresh == null) return false;
    try {
      final res = await dio.post<Map<String, dynamic>>('/auth/refresh',
          data: {'refreshToken': refresh}, options: Options(extra: {'auth': false}));
      await tokens.save(
        accessToken: res.data!['accessToken'] as String,
        refreshToken: res.data!['refreshToken'] as String,
      );
      return true;
    } catch (_) {
      await tokens.clear();
      return false;
    }
  }

  /// Calls without a bearer token (login, reset, activation).
  Options get public => Options(extra: {'auth': false});
}
