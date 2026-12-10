import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'tenant_home_models.dart';

final tenantHomeProvider = FutureProvider.autoDispose<TenantHome>(
  (ref) async => TenantHome.fromJson(await ref.watch(backendProvider).rpc<Map<String, dynamic>>('tenant_home')),
);
