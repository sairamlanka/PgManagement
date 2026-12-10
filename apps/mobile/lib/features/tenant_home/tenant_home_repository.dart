import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import 'tenant_home_models.dart';

final tenantHomeProvider = FutureProvider.autoDispose<TenantHome>((ref) async {
  final api = ref.watch(apiClientProvider);
  try {
    final res = await api.dio.get<Map<String, dynamic>>('/tenant/home');
    return TenantHome.fromJson(res.data!);
  } on DioException catch (e) {
    throw ApiException.from(e);
  }
});
