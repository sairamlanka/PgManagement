enum BedStatus { available, occupied, reserved, maintenance }

BedStatus bedStatusFromApi(String s) => BedStatus.values.byName(s.toLowerCase());
String bedStatusToApi(BedStatus s) => s.name.toUpperCase();

String bedStatusLabel(BedStatus s) => switch (s) {
      BedStatus.available => 'Available',
      BedStatus.occupied => 'Occupied',
      BedStatus.reserved => 'Reserved',
      BedStatus.maintenance => 'Under maintenance',
    };

class BedCounts {
  BedCounts({required this.total, required this.available, required this.occupied, required this.reserved, required this.maintenance});
  final int total, available, occupied, reserved, maintenance;

  factory BedCounts.fromJson(Map<String, dynamic> j) => BedCounts(
        total: j['total'] as int,
        available: j['AVAILABLE'] as int,
        occupied: j['OCCUPIED'] as int,
        reserved: j['RESERVED'] as int,
        maintenance: j['MAINTENANCE'] as int,
      );
}

class PropertySummary {
  PropertySummary({required this.id, required this.name, required this.city, required this.address, required this.roomCount, required this.beds, this.upiVpa});
  final String id, name, city, address;
  final int roomCount;
  final BedCounts beds;
  final String? upiVpa;

  factory PropertySummary.fromJson(Map<String, dynamic> j) => PropertySummary(
        id: j['id'] as String,
        name: j['name'] as String,
        city: j['city'] as String,
        address: j['address'] as String,
        roomCount: j['roomCount'] as int,
        beds: BedCounts.fromJson(j['beds'] as Map<String, dynamic>),
        upiVpa: j['upiVpa'] as String?,
      );
}

class Occupant {
  Occupant({required this.tenantId, required this.fullName});
  final String tenantId, fullName;
  String get initials => fullName.trim().split(RegExp(r'\s+')).take(2).map((w) => w[0].toUpperCase()).join();
}

class Bed {
  Bed({required this.id, required this.label, required this.status, required this.rentPaise, this.rentOverridePaise, this.occupant, this.roomNumber, this.propertyName});
  final String id, label;
  final BedStatus status;
  final int rentPaise;
  final int? rentOverridePaise;
  final Occupant? occupant;
  final String? roomNumber, propertyName;

  factory Bed.fromJson(Map<String, dynamic> j) {
    final occ = j['occupant'] as Map<String, dynamic>?;
    return Bed(
      id: j['id'] as String,
      label: j['label'] as String,
      status: bedStatusFromApi(j['status'] as String),
      rentPaise: j['rentPaise'] as int,
      rentOverridePaise: j['rentOverridePaise'] as int?,
      occupant: occ == null ? null : Occupant(tenantId: occ['tenantId'] as String, fullName: occ['fullName'] as String),
      roomNumber: j['roomNumber'] as String?,
      propertyName: j['propertyName'] as String?,
    );
  }
}

class Room {
  Room({required this.id, required this.roomNumber, this.floor, required this.defaultRentPaise, required this.beds});
  final String id, roomNumber;
  final int? floor;
  final int defaultRentPaise;
  final List<Bed> beds;

  factory Room.fromJson(Map<String, dynamic> j) => Room(
        id: j['id'] as String,
        roomNumber: j['roomNumber'] as String,
        floor: j['floor'] as int?,
        defaultRentPaise: j['defaultRent'] as int,
        beds: (j['beds'] as List).map((b) => Bed.fromJson(b as Map<String, dynamic>)).toList(),
      );
}

class PropertyDetail {
  PropertyDetail({required this.id, required this.name, required this.address, required this.city, required this.rentDueDay, this.upiVpa, this.upiPayeeName, required this.rooms});
  final String id, name, address, city;
  final int rentDueDay;
  final String? upiVpa, upiPayeeName;
  final List<Room> rooms;

  factory PropertyDetail.fromJson(Map<String, dynamic> j) => PropertyDetail(
        id: j['id'] as String,
        name: j['name'] as String,
        address: j['address'] as String,
        city: j['city'] as String,
        rentDueDay: j['rentDueDay'] as int,
        upiVpa: j['upiVpa'] as String?,
        upiPayeeName: j['upiPayeeName'] as String?,
        rooms: (j['rooms'] as List).map((r) => Room.fromJson(r as Map<String, dynamic>)).toList(),
      );
}

class BedBoard {
  BedBoard(this.summary, this.beds);
  final BedCounts summary;
  final List<Bed> beds;
}
