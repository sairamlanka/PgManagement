import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(authControllerProvider);
    final me = state is SignedIn ? state.me : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (me != null) ...[
          ListTile(
            leading: CircleAvatar(child: Text(me.fullName.isNotEmpty ? me.fullName[0].toUpperCase() : '?')),
            title: Text(me.fullName),
            subtitle: Text(me.role == UserRole.owner ? (me.businessName ?? 'PG owner') : 'Tenant ${me.tenantCode ?? ''}'),
          ),
          ListTile(leading: const Icon(Icons.email_outlined), title: Text(me.email)),
          ListTile(leading: const Icon(Icons.phone_outlined), title: Text(me.phone)),
        ],
        const Divider(height: 32),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Sign out'),
          onTap: () => ref.read(authControllerProvider.notifier).logout(),
        ),
      ]),
    );
  }
}
