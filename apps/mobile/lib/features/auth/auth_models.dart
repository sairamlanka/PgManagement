enum UserRole { owner, tenant }

UserRole roleFromApi(String value) => value == 'OWNER' ? UserRole.owner : UserRole.tenant;

class Me {
  Me({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.role,
    this.status = 'ACTIVE',
    this.businessName,
    this.tenantCode,
  });

  final String id;
  final String fullName;
  final String email;
  final String phone;
  final UserRole role;

  /// ACTIVE, or INVITED for a tenant who still has to set a password and accept the privacy notice.
  final String status;
  final String? businessName;
  final String? tenantCode;

  factory Me.fromJson(Map<String, dynamic> j) => Me(
        id: j['id'] as String,
        fullName: j['fullName'] as String,
        email: j['email'] as String,
        phone: j['phone'] as String,
        role: roleFromApi(j['role'] as String),
        status: j['status'] as String? ?? 'ACTIVE',
        businessName: j['businessName'] as String?,
        tenantCode: j['tenantCode'] as String?,
      );
}

sealed class AuthState {
  const AuthState();
}

class AuthLoading extends AuthState {
  const AuthLoading();
}

class SignedOut extends AuthState {
  const SignedOut();
}

class SignedIn extends AuthState {
  const SignedIn(this.me, {this.recovering = false});
  final Me me;

  /// Signed in through a password-reset link: must choose a new password first.
  final bool recovering;
}
