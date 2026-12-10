import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'features/auth/auth_controller.dart';
import 'features/auth/auth_models.dart';
import 'features/auth/forgot_password_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/register_owner_screen.dart';
import 'features/auth/set_password_screen.dart';
import 'features/owner/owner_routes.dart';
import 'features/tenant/tenant_routes.dart';

const _publicPaths = {'/login', '/register-owner', '/forgot-password', '/reset-password', '/activate'};

/// Pure redirect rule, kept separate so it can be unit tested.
/// Signed-out users only see public screens; each role only reaches its own shell.
String? redirectFor(AuthState auth, String location) {
  final path = Uri.parse(location).path;
  if (auth is AuthLoading) return path == '/splash' ? null : '/splash';
  if (auth is SignedOut) return _publicPaths.contains(path) ? null : '/login';
  final role = (auth as SignedIn).me.role;
  final home = role == UserRole.owner ? '/owner/dashboard' : '/tenant/home';
  final ownArea = role == UserRole.owner ? '/owner/' : '/tenant/';
  if (path.startsWith(ownArea)) return null;
  return home;
}

class _AuthListenable extends ChangeNotifier {
  void ping() => notifyListeners();
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthListenable();
  ref.listen(authControllerProvider, (_, _) => refresh.ping());
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) => redirectFor(ref.read(authControllerProvider), state.uri.toString()),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator()))),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register-owner', builder: (_, _) => const RegisterOwnerScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      // Deep links from emails: pgmanager://app/reset-password?token=... and /activate?token=...
      GoRoute(
        path: '/reset-password',
        builder: (_, s) => SetPasswordScreen(token: s.uri.queryParameters['token'] ?? '', mode: SetPasswordMode.reset),
      ),
      GoRoute(
        path: '/activate',
        builder: (_, s) => SetPasswordScreen(token: s.uri.queryParameters['token'] ?? '', mode: SetPasswordMode.activate),
      ),
      ownerShellRoute(),
      tenantShellRoute(),
    ],
  );
});
