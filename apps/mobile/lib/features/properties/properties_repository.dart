import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend.dart';
import '../../core/providers.dart';
import 'property_models.dart';

class PropertiesRepository {
  PropertiesRepository(this.api);
  final Backend api;

  Future<List<PropertySummary>> list() async {
    final res = await api.rpc<List<dynamic>>('list_properties');
    return res.map((j) => PropertySummary.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<PropertyDetail> get(String id) async =>
      PropertyDetail.fromJson(await api.rpc<Map<String, dynamic>>('get_property', {'p_id': id}));

  Future<String> create({required String name, required String address, required String city, int? rentDueDay}) async {
    final res = await api.rpc<Map<String, dynamic>>('create_property',
        {'p_name': name, 'p_address': address, 'p_city': city, 'p_rent_due_day': rentDueDay});
    return res['id'] as String;
  }

  Future<void> setUpi(String propertyId, {required String upiVpa, required String payeeName}) =>
      api.rpc('set_property_upi', {'p_id': propertyId, 'p_upi_vpa': upiVpa, 'p_upi_payee_name': payeeName});

  Future<void> createRoom(String propertyId, {required String roomNumber, int? floor, required int bedCount, required int rentPaise}) =>
      api.rpc('create_room', {
        'p_property_id': propertyId,
        'p_room_number': roomNumber,
        'p_floor': floor,
        'p_bed_count': bedCount,
        'p_rent_paise': rentPaise,
      });

  Future<void> addBed(String roomId) => api.rpc('add_bed', {'p_room_id': roomId});

  Future<void> deleteBed(String bedId) => api.rpc('delete_bed', {'p_bed_id': bedId});

  Future<void> setBedStatus(String bedId, BedStatus status) =>
      api.rpc('update_bed', {'p_bed_id': bedId, 'p_status': bedStatusToApi(status)});

  Future<BedBoard> board({String? propertyId, BedStatus? status}) async {
    final d = await api.rpc<Map<String, dynamic>>('bed_board', {
      'p_property_id': propertyId,
      'p_status': status == null ? null : bedStatusToApi(status),
    });
    return BedBoard(
      BedCounts.fromJson(d['summary'] as Map<String, dynamic>),
      (d['beds'] as List).map((b) => Bed.fromJson(b as Map<String, dynamic>)).toList(),
    );
  }
}

final propertiesRepositoryProvider = Provider((ref) => PropertiesRepository(ref.watch(backendProvider)));

final propertiesListProvider = FutureProvider.autoDispose((ref) => ref.watch(propertiesRepositoryProvider).list());

final propertyDetailProvider =
    FutureProvider.autoDispose.family<PropertyDetail, String>((ref, id) => ref.watch(propertiesRepositoryProvider).get(id));

typedef BoardFilter = ({String? propertyId, BedStatus? status});

final bedBoardProvider = FutureProvider.autoDispose.family<BedBoard, BoardFilter>(
    (ref, f) => ref.watch(propertiesRepositoryProvider).board(propertyId: f.propertyId, status: f.status));
