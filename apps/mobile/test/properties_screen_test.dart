import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pg_manager/features/properties/properties_repository.dart';
import 'package:pg_manager/features/properties/properties_screen.dart';
import 'package:pg_manager/features/properties/property_models.dart';

void main() {
  testWidgets('shows occupancy and a UPI reminder for each property', (tester) async {
    final property = PropertySummary(
      id: 'p1',
      name: 'Sunrise PG',
      city: 'Bengaluru',
      address: '12 MG Road',
      roomCount: 4,
      beds: BedCounts(total: 12, available: 3, occupied: 8, reserved: 1, maintenance: 0),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [propertiesListProvider.overrideWith((ref) async => [property])],
      child: const MaterialApp(home: PropertiesScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise PG'), findsOneWidget);
    expect(find.text('8 of 12 beds occupied · 3 available · 4 rooms'), findsOneWidget);
    expect(find.text('Add a UPI ID to collect rent'), findsOneWidget);
  });
}
