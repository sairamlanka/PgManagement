import 'package:flutter_test/flutter_test.dart';
import 'package:pg_manager/features/auth/auth_models.dart';
import 'package:pg_manager/router.dart';

Me _me(UserRole role) => Me(id: '1', fullName: 'A', email: 'a@x.in', phone: '+919876543210', role: role);

void main() {
  group('redirectFor', () {
    test('sends signed-out users to login, except public screens', () {
      expect(redirectFor(const SignedOut(), '/owner/dashboard'), '/login');
      expect(redirectFor(const SignedOut(), '/tenant/home'), '/login');
      expect(redirectFor(const SignedOut(), '/login'), isNull);
      expect(redirectFor(const SignedOut(), '/activate?token=abc'), isNull);
      expect(redirectFor(const SignedOut(), '/reset-password?token=abc'), isNull);
    });

    test('shows splash while the session is restored', () {
      expect(redirectFor(const AuthLoading(), '/owner/dashboard'), '/splash');
      expect(redirectFor(const AuthLoading(), '/splash'), isNull);
    });

    test('owners land on the owner dashboard and cannot open tenant screens', () {
      final owner = SignedIn(_me(UserRole.owner));
      expect(redirectFor(owner, '/login'), '/owner/dashboard');
      expect(redirectFor(owner, '/tenant/home'), '/owner/dashboard');
      expect(redirectFor(owner, '/owner/tenants'), isNull);
    });

    test('tenants land on tenant home and cannot open owner screens', () {
      final tenant = SignedIn(_me(UserRole.tenant));
      expect(redirectFor(tenant, '/splash'), '/tenant/home');
      expect(redirectFor(tenant, '/owner/dashboard'), '/tenant/home');
      expect(redirectFor(tenant, '/tenant/pay'), isNull);
    });
  });
}
