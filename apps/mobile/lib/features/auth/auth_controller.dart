import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'auth_models.dart';
import 'auth_repository.dart';

/// Single source of truth for who is signed in and with which role.
class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    ref.read(apiClientProvider).onSessionExpired = () => state = const SignedOut();
    Future.microtask(restore);
    return const AuthLoading();
  }

  AuthRepository get _repo => ref.read(authRepositoryProvider);

  Future<void> restore() async {
    final tokens = ref.read(tokenStoreProvider);
    await tokens.load();
    if (tokens.accessToken == null && await tokens.readRefresh() == null) {
      state = const SignedOut();
      return;
    }
    try {
      state = SignedIn(await _repo.me());
    } catch (_) {
      await tokens.clear();
      state = const SignedOut();
    }
  }

  Future<void> login(String identifier, String password) async {
    await _repo.login(identifier, password);
    state = SignedIn(await _repo.me());
  }

  Future<void> registerOwner({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    String? businessName,
  }) async {
    await _repo.registerOwner(
        fullName: fullName, email: email, phone: phone, password: password, businessName: businessName);
    state = SignedIn(await _repo.me());
  }

  Future<void> activate(String token, String password) async {
    await _repo.activate(token, password);
    state = SignedIn(await _repo.me());
  }

  Future<void> logout() async {
    await _repo.logout();
    state = const SignedOut();
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
