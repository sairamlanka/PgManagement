enum UserRole { owner, tenant }

UserRole roleFromApi(String value) => value == 'OWNER' ? UserRole.owner : UserRole.tenant;

class Me {
  Me({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.role,
    this.businessName,
    this.tenantCode,
  });

  final String id;
  final String fullName;
  final String email;
  final String phone;
  final UserRole role;
  final String? businessName;
  final String? tenantCode;

  factory Me.fromJson(Map<String, dynamic> j) => Me(
        id: j['id'] as String,
        fullName: j['fullName'] as String,
        email: j['email'] as String,
        phone: j['phone'] as String,
        role: roleFromApi(j['role'] as String),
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
  const SignedIn(this.me);
  final Me me;
}
