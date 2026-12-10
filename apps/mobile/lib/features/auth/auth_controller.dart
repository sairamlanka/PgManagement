import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_models.dart';
import 'auth_repository.dart';

/// Single source of truth for who is signed in and with which role. Follows Supabase's auth events, which
/// also fire when the app is opened from an invite or password-reset link.
class AuthController extends Notifier<AuthState> {
  StreamSubscription<AuthEvent>? _sub;

  @override
  AuthState build() {
    _sub = _repo.changes.listen(_onEvent);
    ref.onDispose(() => _sub?.cancel());
    Future.microtask(restore);
    return const AuthLoading();
  }

  AuthRepository get _repo => ref.read(authRepositoryProvider);

  Future<void> _onEvent(AuthEvent e) async {
    if (e.isSignedOut) {
      state = const SignedOut();
    } else if (e.isRecovery) {
      await _loadMe(recovering: true);
    } else if (e.isSignedIn && state is! SignedIn) {
      await _loadMe();
    }
  }

  Future<void> _loadMe({bool recovering = false}) async {
    try {
      state = SignedIn(await _repo.me(), recovering: recovering);
    } catch (_) {
      // Session no longer valid (for example the account was deactivated).
      await _repo.logout();
      state = const SignedOut();
    }
  }

  Future<void> restore() async {
    if (!_repo.hasSession) {
      if (state is AuthLoading) state = const SignedOut();
      return;
    }
    await _loadMe();
  }

  Future<void> login(String identifier, String password) async {
    await _repo.login(identifier, password);
    await _loadMe();
  }

  /// Returns false if the owner must confirm their email before signing in.
  Future<bool> registerOwner({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    String? businessName,
  }) async {
    final signedIn = await _repo.registerOwner(
        fullName: fullName, email: email, phone: phone, password: password, businessName: businessName);
    if (signedIn) await _loadMe();
    return signedIn;
  }

  Future<void> activate(String password) async {
    state = SignedIn(await _repo.activate(password));
  }

  Future<void> finishRecovery(String password) async {
    await _repo.setNewPassword(password);
    final s = state;
    if (s is SignedIn) state = SignedIn(s.me);
  }

  Future<void> logout() async {
    await _repo.logout();
    state = const SignedOut();
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
