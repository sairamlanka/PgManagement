enum AccountStatus { active, invited, checkedOut, deactivated }

AccountStatus accountStatusFromApi(String s) => switch (s) {
      'ACTIVE' => AccountStatus.active,
      'INVITED' => AccountStatus.invited,
      'CHECKED_OUT' => AccountStatus.checkedOut,
      _ => AccountStatus.deactivated,
    };

String accountStatusLabel(AccountStatus s) => switch (s) {
      AccountStatus.active => 'Active',
      AccountStatus.invited => 'Invited',
      AccountStatus.checkedOut => 'Checked out',
      AccountStatus.deactivated => 'Deactivated',
    };

class CurrentStay {
  CurrentStay({
    required this.propertyName,
    required this.roomNumber,
    required this.bedId,
    required this.bedLabel,
    required this.monthlyRentPaise,
    required this.joiningDate,
  });
  final String propertyName, roomNumber, bedId, bedLabel;
  final int monthlyRentPaise;
  final DateTime joiningDate;

  String get place => 'Room $roomNumber · Bed $bedLabel';

  factory CurrentStay.fromJson(Map<String, dynamic> j) => CurrentStay(
        propertyName: j['propertyName'] as String,
        roomNumber: j['roomNumber'] as String,
        bedId: j['bedId'] as String,
        bedLabel: j['bedLabel'] as String,
        monthlyRentPaise: j['monthlyRentPaise'] as int,
        joiningDate: DateTime.parse(j['joiningDate'] as String),
      );
}

class TenantSummary {
  TenantSummary({required this.id, required this.tenantCode, required this.fullName, required this.phone, required this.status, this.current});
  final String id, tenantCode, fullName, phone;
  final AccountStatus status;
  final CurrentStay? current;

  factory TenantSummary.fromJson(Map<String, dynamic> j) => TenantSummary(
        id: j['id'] as String,
        tenantCode: j['tenantCode'] as String,
        fullName: j['fullName'] as String,
        phone: j['phone'] as String,
        status: accountStatusFromApi(j['accountStatus'] as String),
        current: j['current'] == null ? null : CurrentStay.fromJson(j['current'] as Map<String, dynamic>),
      );
}

class StayHistory {
  StayHistory({required this.active, required this.propertyName, required this.roomNumber, required this.bedLabel, required this.joiningDate, this.checkoutDate});
  final bool active;
  final String propertyName, roomNumber, bedLabel;
  final DateTime joiningDate;
  final DateTime? checkoutDate;

  factory StayHistory.fromJson(Map<String, dynamic> j) => StayHistory(
        active: j['status'] == 'ACTIVE',
        propertyName: j['propertyName'] as String,
        roomNumber: j['roomNumber'] as String,
        bedLabel: j['bedLabel'] as String,
        joiningDate: DateTime.parse(j['joiningDate'] as String),
        checkoutDate: j['checkoutDate'] == null ? null : DateTime.parse(j['checkoutDate'] as String),
      );
}

class TenantDetail extends TenantSummary {
  TenantDetail({
    required super.id,
    required super.tenantCode,
    required super.fullName,
    required super.phone,
    required super.status,
    super.current,
    required this.email,
    this.idType,
    this.idMasked,
    required this.hasIdFront,
    required this.hasIdBack,
    required this.history,
  });
  final String email;
  final String? idType, idMasked;
  final bool hasIdFront, hasIdBack;
  final List<StayHistory> history;

  factory TenantDetail.fromJson(Map<String, dynamic> j) {
    final s = TenantSummary.fromJson(j);
    final docs = j['idDocuments'] as Map<String, dynamic>;
    return TenantDetail(
      id: s.id,
      tenantCode: s.tenantCode,
      fullName: s.fullName,
      phone: s.phone,
      status: s.status,
      current: s.current,
      email: j['email'] as String,
      idType: j['idType'] as String?,
      idMasked: j['idMasked'] as String?,
      hasIdFront: docs['front'] as bool,
      hasIdBack: docs['back'] as bool,
      history: (j['history'] as List).map((h) => StayHistory.fromJson(h as Map<String, dynamic>)).toList(),
    );
  }
}
