class PendingTenant {
  PendingTenant({required this.tenantId, required this.tenantName, required this.place, required this.outstandingPaise, required this.overdue, required this.oldestDue});
  final String tenantId, tenantName, place;
  final int outstandingPaise;
  final bool overdue;
  final DateTime oldestDue;

  factory PendingTenant.fromJson(Map<String, dynamic> j) => PendingTenant(
        tenantId: j['tenantId'] as String,
        tenantName: j['tenantName'] as String,
        place: j['place'] as String,
        outstandingPaise: j['outstandingPaise'] as int,
        overdue: j['overdue'] as bool,
        oldestDue: DateTime.parse(j['oldestDue'] as String),
      );
}

class OwnerDashboard {
  OwnerDashboard({
    required this.period,
    required this.properties,
    required this.rooms,
    required this.totalBeds,
    required this.occupied,
    required this.available,
    required this.reserved,
    required this.maintenance,
    required this.tenants,
    required this.collectedPaise,
    required this.pendingPaise,
    required this.pendingTenants,
  });
  final String period;
  final int properties, rooms, totalBeds, occupied, available, reserved, maintenance, tenants, collectedPaise, pendingPaise;
  final List<PendingTenant> pendingTenants;

  factory OwnerDashboard.fromJson(Map<String, dynamic> j) {
    final beds = j['beds'] as Map<String, dynamic>;
    return OwnerDashboard(
      period: j['period'] as String,
      properties: j['properties'] as int,
      rooms: j['rooms'] as int,
      totalBeds: beds['total'] as int,
      occupied: beds['OCCUPIED'] as int,
      available: beds['AVAILABLE'] as int,
      reserved: beds['RESERVED'] as int,
      maintenance: beds['MAINTENANCE'] as int,
      tenants: j['tenants'] as int,
      collectedPaise: j['collectedThisMonthPaise'] as int,
      pendingPaise: j['pendingPaise'] as int,
      pendingTenants: (j['pendingTenants'] as List).map((p) => PendingTenant.fromJson(p as Map<String, dynamic>)).toList(),
    );
  }
}
