import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pg_manager/features/notifications/notifications_repository.dart';
import 'package:pg_manager/features/notifications/notifications_screen.dart';

AppNotification n(String type, {bool read = false, Map<String, String> data = const {}}) => AppNotification.fromJson({
      'id': type,
      'type': type,
      'title': 'Title $type',
      'body': 'Body $type',
      'data': data,
      'read': read,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });

void main() {
  test('tapping a notification opens the right screen for each role', () {
    expect(n('payment.awaiting_confirmation').target(owner: true), '/owner/payments');
    expect(n('payments.pending_reminder').target(owner: true), '/owner/payments');
    expect(n('tenant.activated', data: {'tenantId': 't1'}).target(owner: true), '/owner/tenants/t1');
    expect(n('invoice.overdue').target(owner: false), '/tenant/pay');
    expect(n('payment.rejected', data: {'orderId': 'o1'}).target(owner: false), '/tenant/pay/order/o1');
    expect(n('payment.confirmed').target(owner: false), '/tenant/history');
    expect(n('tenant.moved').target(owner: false), isNull);
  });

  testWidgets('inbox lists notifications and offers Mark all read when some are unread', (tester) async {
    final page = NotificationsPage(1, [n('payment.confirmed'), n('invoice.generated', read: true)]);
    await tester.pumpWidget(ProviderScope(
      overrides: [notificationsProvider.overrideWith((ref) async => page)],
      child: const MaterialApp(home: NotificationsScreen(owner: false)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Title payment.confirmed'), findsOneWidget);
    expect(find.text('Body invoice.generated'), findsOneWidget);
    expect(find.text('Mark all read'), findsOneWidget);
  });

  testWidgets('empty inbox says so', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [notificationsProvider.overrideWith((ref) async => NotificationsPage(0, []))],
      child: const MaterialApp(home: NotificationsScreen(owner: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.text("You're all caught up"), findsOneWidget);
    expect(find.text('Mark all read'), findsNothing);
  });
}
