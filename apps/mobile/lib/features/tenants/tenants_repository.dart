import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show HttpMethod;
import 'package:http/http.dart' as http;

import '../../core/backend.dart';
import '../../core/providers.dart';
import 'tenant_models.dart';

final _day = DateFormat('yyyy-MM-dd');

class TenantsRepository {
  TenantsRepository(this.api);
  final Backend api;

  Future<List<TenantSummary>> list({String? query, String? status}) async {
    final res = await api.rpc<List<dynamic>>('list_tenants', {
      'p_q': (query == null || query.isEmpty) ? null : query,
      'p_status': status,
    });
    return res.map((j) => TenantSummary.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<TenantDetail> get(String id) async =>
      TenantDetail.fromJson(await api.rpc<Map<String, dynamic>>('get_tenant', {'p_id': id}));

  /// Creates the tenant's login (Supabase emails them an invite link) and their stay, in the invite-tenant
  /// Edge Function.
  Future<TenantDetail> create({
    required String fullName,
    required String phone,
    required String email,
    required String bedId,
    required int monthlyRentPaise,
    required DateTime joiningDate,
    String? idLast4,
  }) async {
    final res = await api.function('invite-tenant', body: {
      'fullName': fullName,
      'phone': phone,
      'email': email,
      'bedId': bedId,
      'monthlyRentPaise': monthlyRentPaise,
      'joiningDate': _day.format(joiningDate),
      if (idLast4 != null && idLast4.isNotEmpty) ...{'idType': 'AADHAAR', 'idLast4': idLast4},
    });
    return TenantDetail.fromJson(res as Map<String, dynamic>);
  }

  /// Uploads one side of the ID through the id-document Edge Function (the storage bucket itself is closed
  /// to the app).
  Future<void> uploadIdDocument(String tenantId, String side, String path) async {
    final file = await http.MultipartFile.fromPath('file', path);
    await api.function('id-document', query: {'tenantId': tenantId, 'side': side}, files: [file]);
  }

  /// A link that works for 5 minutes. Viewing is audited.
  Future<String> idDocumentUrl(String tenantId, String side) async {
    final res = await api.function('id-document', method: HttpMethod.get, query: {'tenantId': tenantId, 'side': side});
    return (res as Map)['url'] as String;
  }

  Future<void> move(String tenantId, String bedId) => api.rpc('move_tenant', {'p_id': tenantId, 'p_bed_id': bedId});

  Future<void> checkout(String tenantId, DateTime date) =>
      api.rpc('checkout_tenant', {'p_id': tenantId, 'p_checkout_date': _day.format(date)});

  Future<void> deactivate(String tenantId) => api.rpc('deactivate_tenant', {'p_id': tenantId});

  Future<void> resendInvite(String tenantId) => api.function('resend-invite', body: {'tenantId': tenantId});
}

final tenantsRepositoryProvider = Provider((ref) => TenantsRepository(ref.watch(backendProvider)));

typedef TenantFilter = ({String query, String? status});

final tenantsListProvider = FutureProvider.autoDispose.family<List<TenantSummary>, TenantFilter>(
    (ref, f) => ref.watch(tenantsRepositoryProvider).list(query: f.query, status: f.status));

final tenantDetailProvider =
    FutureProvider.autoDispose.family<TenantDetail, String>((ref, id) => ref.watch(tenantsRepositoryProvider).get(id));
