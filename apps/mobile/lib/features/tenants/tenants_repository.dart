import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import 'tenant_models.dart';

final _day = DateFormat('yyyy-MM-dd');

class TenantsRepository {
  TenantsRepository(this.api);
  final ApiClient api;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<TenantSummary>> list({String? query, String? status}) => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/owner/tenants', queryParameters: {
          if (query != null && query.isNotEmpty) 'q': query,
          'status': ?status,
        });
        return res.data!.map((j) => TenantSummary.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<TenantDetail> get(String id) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/owner/tenants/$id');
        return TenantDetail.fromJson(res.data!);
      });

  Future<TenantDetail> create({
    required String fullName,
    required String phone,
    required String email,
    required String bedId,
    required int monthlyRentPaise,
    required DateTime joiningDate,
    String? idLast4,
  }) =>
      _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/owner/tenants', data: {
          'fullName': fullName,
          'phone': phone,
          'email': email,
          'bedId': bedId,
          'monthlyRentPaise': monthlyRentPaise,
          'joiningDate': _day.format(joiningDate),
          if (idLast4 != null && idLast4.isNotEmpty) ...{'idType': 'AADHAAR', 'idLast4': idLast4},
        });
        return TenantDetail.fromJson(res.data!);
      });

  Future<void> uploadIdDocument(String tenantId, String side, String path) => _guard(() async {
        await api.dio.post('/owner/tenants/$tenantId/id-documents/$side',
            data: FormData.fromMap({'file': await MultipartFile.fromFile(path)}));
      });

  Future<String> idDocumentUrl(String tenantId, String side) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/owner/tenants/$tenantId/id-documents/$side');
        return res.data!['url'] as String;
      });

  Future<void> move(String tenantId, String bedId) => _guard(() async {
        await api.dio.post('/owner/tenants/$tenantId/move', data: {'bedId': bedId});
      });

  Future<void> checkout(String tenantId, DateTime date) => _guard(() async {
        await api.dio.post('/owner/tenants/$tenantId/checkout', data: {'checkoutDate': _day.format(date)});
      });

  Future<void> deactivate(String tenantId) => _guard(() async {
        await api.dio.post('/owner/tenants/$tenantId/deactivate');
      });

  Future<void> resendInvite(String tenantId) => _guard(() async {
        await api.dio.post('/owner/tenants/$tenantId/resend-invite');
      });
}

final tenantsRepositoryProvider = Provider((ref) => TenantsRepository(ref.watch(apiClientProvider)));

typedef TenantFilter = ({String query, String? status});

final tenantsListProvider = FutureProvider.autoDispose.family<List<TenantSummary>, TenantFilter>(
    (ref, f) => ref.watch(tenantsRepositoryProvider).list(query: f.query, status: f.status));

final tenantDetailProvider =
    FutureProvider.autoDispose.family<TenantDetail, String>((ref, id) => ref.watch(tenantsRepositoryProvider).get(id));
