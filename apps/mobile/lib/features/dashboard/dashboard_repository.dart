import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import 'dashboard_models.dart';

final ownerDashboardProvider = FutureProvider.autoDispose<OwnerDashboard>((ref) async {
  final api = ref.watch(apiClientProvider);
  try {
    final res = await api.dio.get<Map<String, dynamic>>('/owner/dashboard');
    return OwnerDashboard.fromJson(res.data!);
  } on DioException catch (e) {
    throw ApiException.from(e);
  }
});
