import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pg_manager/features/dashboard/dashboard_models.dart';
import 'package:pg_manager/features/dashboard/dashboard_repository.dart';
import 'package:pg_manager/features/dashboard/owner_dashboard_screen.dart';
import 'package:pg_manager/features/notifications/notifications_repository.dart';
import 'package:pg_manager/features/tenant_home/tenant_home_models.dart';
import 'package:pg_manager/features/tenant_home/tenant_home_repository.dart';
import 'package:pg_manager/features/tenant_home/tenant_home_screen.dart';

void main() {
  testWidgets('owner dashboard shows collected, pending and pending tenants', (tester) async {
    final d = OwnerDashboard.fromJson({
      'period': '2026-12',
      'properties': 2,
      'rooms': 10,
      'beds': {'total': 30, 'OCCUPIED': 24, 'AVAILABLE': 4, 'RESERVED': 1, 'MAINTENANCE': 1},
      'tenants': 24,
      'collectedThisMonthPaise': 16000000,
      'pendingPaise': 2400000,
      'pendingTenants': [
        {'tenantId': 't1', 'tenantName': 'Ravi Kumar', 'place': 'Sunrise PG · Room 101 · Bed A', 'outstandingPaise': 800000, 'overdue': true, 'oldestDue': '2026-12-05T00:00:00.000Z', 'invoices': 1},
      ],
    });
    await tester.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [ownerDashboardProvider.overrideWith((ref) async => d), unreadCountProvider.overrideWith((ref) async => 3)],
      child: const MaterialApp(home: OwnerDashboardScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('₹1,60,000'), findsOneWidget);
    expect(find.text('₹24,000'), findsOneWidget);
    expect(find.text('Ravi Kumar'), findsOneWidget);
    expect(find.text('Overdue'), findsOneWidget);
    expect(find.byTooltip('Notifications, 3 unread'), findsOneWidget);
  });

  testWidgets('tenant home shows rent, outstanding and a Pay rent button', (tester) async {
    final h = TenantHome.fromJson({
      'fullName': 'Ravi Kumar',
      'tenantCode': 'T7K2Q9XM',
      'stay': {'propertyName': 'Sunrise PG', 'roomNumber': '101', 'bedLabel': 'A', 'monthlyRentPaise': 800000},
      'currentMonth': {'id': 'i1', 'invoiceNo': 'INV-202612-ABCDEF', 'period': '2026-12', 'amountDuePaise': 800000, 'outstandingPaise': 800000, 'status': 'UNPAID', 'dueDate': '2026-12-05T00:00:00.000Z'},
      'outstandingPaise': 800000,
      'nextDueDate': '2026-12-05T00:00:00.000Z',
      'openInvoices': [],
      'recentPayments': [],
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [tenantHomeProvider.overrideWith((ref) async => h), unreadCountProvider.overrideWith((ref) async => 0)],
      child: const MaterialApp(home: TenantHomeScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hi, Ravi'), findsOneWidget);
    expect(find.text('This month: Unpaid'), findsOneWidget);
    expect(find.text('Pay rent'), findsOneWidget);
    expect(find.text('5 Dec 2026'), findsOneWidget);
    expect(find.byTooltip('Notifications'), findsOneWidget);
  });
}
