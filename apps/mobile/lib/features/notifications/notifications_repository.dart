import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';

class AppNotification {
  AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.data,
    required this.read,
    required this.createdAt,
  });

  final String id;
  final String type;
  final String title;
  final String body;
  final Map<String, String> data;
  final bool read;
  final DateTime createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
    id: j['id'] as String,
    type: j['type'] as String,
    title: j['title'] as String,
    body: j['body'] as String,
    data: ((j['data'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v')),
    read: j['read'] as bool,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
  );

  /// Where tapping this notification goes, for the signed-in role.
  String? target({required bool owner}) {
    final tenantId = data['tenantId'];
    final orderId = data['orderId'];
    if (owner) {
      return switch (type) {
        'tenant.activated' when tenantId != null => '/owner/tenants/$tenantId',
        _ when type.startsWith('payment') => '/owner/payments',
        _ => null,
      };
    }
    return switch (type) {
      'payment.rejected' when orderId != null => '/tenant/pay/order/$orderId',
      _ when type.startsWith('invoice.') => '/tenant/pay',
      _ when type.startsWith('payment.') => '/tenant/history',
      _ => null,
    };
  }

}

class NotificationsPage {
  NotificationsPage(this.unread, this.items);
  final int unread;
  final List<AppNotification> items;
}

class NotificationsRepository {
  NotificationsRepository(this._dio);
  final Dio _dio;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<NotificationsPage> list() => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/notifications',
      queryParameters: {'limit': 50},
    );
    final items = (res.data!['items'] as List)
        .cast<Map<String, dynamic>>()
        .map(AppNotification.fromJson)
        .toList();
    return NotificationsPage(res.data!['unread'] as int, items);
  });

  Future<int> unreadCount() => _guard(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/notifications/unread-count',
    );
    return res.data!['unread'] as int;
  });

  Future<void> markRead(String id) =>
      _guard(() => _dio.post<void>('/notifications/$id/read'));

  Future<void> markAllRead() =>
      _guard(() => _dio.post<void>('/notifications/read-all'));

  /// Called once Firebase gives the app a device token; the server keeps it for this user only.
  Future<void> registerDevice(String fcmToken, String platform) => _guard(
    () => _dio.post<void>(
      '/devices',
      data: {'fcmToken': fcmToken, 'platform': platform},
    ),
  );

  Future<void> removeDevice(String fcmToken) =>
      _guard(() => _dio.delete<void>('/devices', data: {'fcmToken': fcmToken}));
}

final notificationsRepositoryProvider = Provider<NotificationsRepository>(
  (ref) => NotificationsRepository(ref.watch(apiClientProvider).dio),
);

final notificationsProvider = FutureProvider.autoDispose<NotificationsPage>(
  (ref) => ref.watch(notificationsRepositoryProvider).list(),
);

final unreadCountProvider = FutureProvider.autoDispose<int>(
  (ref) => ref.watch(notificationsRepositoryProvider).unreadCount(),
);
