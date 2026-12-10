import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/backend.dart';
import '../../core/config.dart';
import '../../core/providers.dart';
import 'auth_models.dart';

/// Sign-in and accounts through Supabase Auth. Sessions are kept in secure storage (see SecureSessionStorage).
class AuthRepository {
  AuthRepository(this.backend);

  final Backend backend;
  GoTrueClient get _auth => backend.client.auth;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Email, or Indian mobile number (looked up on the server so emails are never revealed).
  Future<void> login(String identifier, String password) => _guard(() async {
        final id = identifier.trim();
        if (id.contains('@')) {
          await _auth.signInWithPassword(email: id.toLowerCase(), password: password);
          return;
        }
        final res = await backend.function('phone-login', body: {'phone': id, 'password': password}) as Map;
        await _auth.setSession(res['refreshToken'] as String);
      });

  /// Returns false when Supabase wants the email confirmed before the first sign-in.
  Future<bool> registerOwner({
    required String fullName,
    required String email,
    required String phone,
    required String password,
    String? businessName,
  }) =>
      _guard(() async {
        final res = await _auth.signUp(
          email: email.trim().toLowerCase(),
          password: password,
          emailRedirectTo: '${AppConfig.appLinkBase}/login',
          data: {
            'full_name': fullName.trim(),
            'phone': phone.trim(),
            if (businessName != null && businessName.trim().isNotEmpty) 'business_name': businessName.trim(),
          },
        );
        return res.session != null;
      });

  Future<Me> me() async => Me.fromJson(await backend.rpc<Map<String, dynamic>>('me'));

  /// Sends a reset link to the account's email. Accepts email or mobile number; the reply never says whether
  /// an account exists.
  Future<void> forgotPassword(String identifier) =>
      _guard(() async => backend.function('forgot-password', body: {'identifier': identifier.trim()}));

  /// After opening a reset link (the link signs the user in for this one purpose).
  Future<void> setNewPassword(String password) => _guard(() async {
        await _auth.updateUser(UserAttributes(password: password));
      });

  /// Tenant opened the invite link: set a password and accept the privacy notice.
  Future<Me> activate(String password) => _guard(() async {
        await _auth.updateUser(UserAttributes(password: password));
        return Me.fromJson(await backend.rpc<Map<String, dynamic>>('activate_account', {'p_accept_privacy_notice': true}));
      });

  Future<void> logout() async {
    try {
      await _auth.signOut();
    } catch (_) {
      // Signing out locally must work even offline.
    }
  }

  bool get hasSession => _auth.currentSession != null;
  Stream<AuthEvent> get changes => _auth.onAuthStateChange.map((s) => AuthEvent(s.event));
}

/// Just the Supabase auth event, so the controller doesn't depend on Supabase types.
class AuthEvent {
  AuthEvent(this.event);
  final AuthChangeEvent event;
  bool get isRecovery => event == AuthChangeEvent.passwordRecovery;
  bool get isSignedOut => event == AuthChangeEvent.signedOut;
  bool get isSignedIn => event == AuthChangeEvent.signedIn || event == AuthChangeEvent.initialSession;
}

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.watch(backendProvider)));
