import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pg_manager/features/auth/login_screen.dart';

void main() {
  testWidgets('login shows validation errors when empty', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LoginScreen())));
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Email or mobile number is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
  });
}
