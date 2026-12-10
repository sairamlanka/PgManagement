import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pg_manager/features/tenants/tenant_models.dart';
import 'package:pg_manager/features/tenants/tenants_repository.dart';
import 'package:pg_manager/features/tenants/tenants_screen.dart';

void main() {
  testWidgets('lists tenants with their bed, rent and status', (tester) async {
    final tenant = TenantSummary.fromJson({
      'id': 't1',
      'tenantCode': 'T7K2Q9XM',
      'fullName': 'Ravi Kumar',
      'phone': '+919123456780',
      'accountStatus': 'INVITED',
      'current': {
        'propertyName': 'Sunrise PG',
        'roomNumber': '101',
        'bedId': 'b1',
        'bedLabel': 'A',
        'monthlyRentPaise': 800000,
        'joiningDate': '2026-12-01T00:00:00.000Z',
      },
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [tenantsListProvider.overrideWith((ref, f) async => [tenant])],
      child: const MaterialApp(home: TenantsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Ravi Kumar'), findsOneWidget);
    expect(find.text('Sunrise PG · Room 101 · Bed A · ₹8,000'), findsOneWidget);
    expect(find.text('Invited'), findsWidgets);
  });
}
