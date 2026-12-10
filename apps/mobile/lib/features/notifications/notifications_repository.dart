import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend.dart';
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
  NotificationsRepository(this.api);
  final Backend api;

  Future<NotificationsPage> list() async {
    final res = await api.rpc<Map<String, dynamic>>('my_notifications', {'p_limit': 50});
    final items = (res['items'] as List).cast<Map<String, dynamic>>().map(AppNotification.fromJson).toList();
    return NotificationsPage(res['unread'] as int, items);
  }

  Future<int> unreadCount() async => (await api.rpc<Map<String, dynamic>>('unread_notification_count'))['unread'] as int;

  Future<void> markRead(String id) => api.rpc('mark_notification_read', {'p_id': id});

  Future<void> markAllRead() => api.rpc('mark_all_notifications_read');

  /// Called once Firebase gives the app a device token; the server keeps it for this user only.
  Future<void> registerDevice(String fcmToken, String platform) =>
      api.rpc('register_device', {'p_fcm_token': fcmToken, 'p_platform': platform});

  Future<void> removeDevice(String fcmToken) => api.rpc('remove_device', {'p_fcm_token': fcmToken});
}

final notificationsRepositoryProvider = Provider<NotificationsRepository>(
  (ref) => NotificationsRepository(ref.watch(backendProvider)),
);

final notificationsProvider = FutureProvider.autoDispose<NotificationsPage>(
  (ref) => ref.watch(notificationsRepositoryProvider).list(),
);

final unreadCountProvider = FutureProvider.autoDispose<int>(
  (ref) => ref.watch(notificationsRepositoryProvider).unreadCount(),
);
