import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import 'property_models.dart';

class PropertiesRepository {
  PropertiesRepository(this.api);
  final ApiClient api;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<PropertySummary>> list() => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/owner/properties');
        return res.data!.map((j) => PropertySummary.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<PropertyDetail> get(String id) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/owner/properties/$id');
        return PropertyDetail.fromJson(res.data!);
      });

  Future<String> create({required String name, required String address, required String city, int? rentDueDay}) =>
      _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/owner/properties',
            data: {'name': name, 'address': address, 'city': city, 'rentDueDay': ?rentDueDay});
        return res.data!['id'] as String;
      });

  Future<void> setUpi(String propertyId, {required String upiVpa, required String payeeName}) => _guard(() async {
        await api.dio.put('/owner/properties/$propertyId/upi', data: {'upiVpa': upiVpa, 'upiPayeeName': payeeName});
      });

  Future<void> createRoom(String propertyId, {required String roomNumber, int? floor, required int bedCount, required int rentPaise}) =>
      _guard(() async {
        await api.dio.post('/owner/properties/$propertyId/rooms',
            data: {'roomNumber': roomNumber, 'floor': ?floor, 'bedCount': bedCount, 'rentPaise': rentPaise});
      });

  Future<void> addBed(String roomId) => _guard(() async {
        await api.dio.post('/owner/rooms/$roomId/beds', data: <String, dynamic>{});
      });

  Future<void> setBedStatus(String bedId, BedStatus status) => _guard(() async {
        await api.dio.patch('/owner/beds/$bedId', data: {'status': bedStatusToApi(status)});
      });

  Future<BedBoard> board({String? propertyId, BedStatus? status}) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/owner/beds', queryParameters: {
          'propertyId': ?propertyId,
          if (status != null) 'status': bedStatusToApi(status),
        });
        final d = res.data!;
        return BedBoard(
          BedCounts.fromJson(d['summary'] as Map<String, dynamic>),
          (d['beds'] as List).map((b) => Bed.fromJson(b as Map<String, dynamic>)).toList(),
        );
      });
}

final propertiesRepositoryProvider = Provider((ref) => PropertiesRepository(ref.watch(apiClientProvider)));

final propertiesListProvider = FutureProvider.autoDispose((ref) => ref.watch(propertiesRepositoryProvider).list());

final propertyDetailProvider =
    FutureProvider.autoDispose.family<PropertyDetail, String>((ref, id) => ref.watch(propertiesRepositoryProvider).get(id));

typedef BoardFilter = ({String? propertyId, BedStatus? status});

final bedBoardProvider = FutureProvider.autoDispose.family<BedBoard, BoardFilter>(
    (ref, f) => ref.watch(propertiesRepositoryProvider).board(propertyId: f.propertyId, status: f.status));
