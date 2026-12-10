import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../my_id/my_id_repository.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(authControllerProvider);
    final me = state is SignedIn ? state.me : null;
    final isTenant = me?.role == UserRole.tenant;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (me != null) ...[
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(gradient: AppColors.heroGradient, borderRadius: BorderRadius.circular(20)),
            child: Row(children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: Colors.white.withValues(alpha: 0.2),
                child: Text(
                  me.fullName.isNotEmpty ? me.fullName[0].toUpperCase() : '?',
                  style: text.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(me.fullName, style: text.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    isTenant ? 'Tenant ID ${me.tenantCode ?? ''}' : (me.businessName ?? 'PG owner'),
                    style: text.bodyMedium?.copyWith(color: Colors.white70),
                  ),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(children: [
              ListTile(leading: const Icon(Icons.email_outlined), title: Text(me.email)),
              ListTile(leading: const Icon(Icons.phone_outlined), title: Text(me.phone)),
            ]),
          ),
          if (isTenant) ...[
            const SizedBox(height: 12),
            const _MyIdTile(),
          ],
        ],
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.logout, color: AppColors.overdue),
            title: const Text('Sign out'),
            onTap: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ),
      ]),
    );
  }
}

class _MyIdTile extends ConsumerWidget {
  const _MyIdTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = ref.watch(myIdProvider).value;
    final done = doc?.complete ?? false;
    return Card(
      child: ListTile(
        leading: Icon(Icons.badge_outlined, color: done ? AppColors.available : AppColors.pending),
        title: const Text('My Aadhaar'),
        subtitle: Text(doc == null ? '' : (done ? 'Uploaded · ${doc.idMasked}' : 'Not uploaded yet. Tap to upload.')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/tenant/profile/id'),
      ),
    );
  }
}
