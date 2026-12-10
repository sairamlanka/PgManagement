import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'dashboard_models.dart';

final ownerDashboardProvider = FutureProvider.autoDispose<OwnerDashboard>(
  (ref) async => OwnerDashboard.fromJson(await ref.watch(backendProvider).rpc<Map<String, dynamic>>('owner_dashboard')),
);
