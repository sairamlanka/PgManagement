import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'tenant_models.dart';
import 'tenants_repository.dart';

Color accountStatusColor(AccountStatus s) => switch (s) {
      AccountStatus.active => AppColors.available,
      AccountStatus.invited => AppColors.pending,
      AccountStatus.checkedOut => AppColors.maintenance,
      AccountStatus.deactivated => AppColors.overdue,
    };

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final AccountStatus status;

  @override
  Widget build(BuildContext context) {
    final c = accountStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Text(accountStatusLabel(status), style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class TenantsScreen extends ConsumerStatefulWidget {
  const TenantsScreen({super.key});

  @override
  ConsumerState<TenantsScreen> createState() => _TenantsScreenState();
}

class _TenantsScreenState extends ConsumerState<TenantsScreen> {
  String _query = '';
  String? _status;
  Timer? _debounce;

  static const _filters = <(String?, String)>[
    (null, 'All'),
    ('active', 'Active'),
    ('invited', 'Invited'),
    ('checked_out', 'Checked out'),
  ];

  TenantFilter get _filter => (query: _query, status: _status);

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(tenantsListProvider(_filter));
    return Scaffold(
      appBar: AppBar(title: const Text('Tenants')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final id = await context.push<String>('/owner/tenants/new');
          ref.invalidate(tenantsListProvider);
          if (id != null && context.mounted) context.push('/owner/tenants/$id');
        },
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add tenant'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Name, mobile or room number', isDense: true),
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350), () => setState(() => _query = v.trim()));
            },
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            for (final (value, label) in _filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(label: Text(label), selected: _status == value, onSelected: (_) => setState(() => _status = value)),
              ),
          ]),
        ),
        Expanded(
          child: AsyncView(
            value: list,
            onRetry: () => ref.invalidate(tenantsListProvider(_filter)),
            builder: (items) => items.isEmpty
                ? const Center(child: Text('No tenants found.'))
                : RefreshIndicator(
                    onRefresh: () => ref.refresh(tenantsListProvider(_filter).future),
                    child: ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final t = items[i];
                        return ListTile(
                          leading: CircleAvatar(child: Text(t.fullName.isEmpty ? '?' : t.fullName[0].toUpperCase())),
                          title: Text(t.fullName),
                          subtitle: Text(t.current != null
                              ? '${t.current!.propertyName} · ${t.current!.place} · ${formatRupees(t.current!.monthlyRentPaise)}'
                              : t.phone),
                          trailing: StatusBadge(t.status),
                          onTap: () async {
                            await context.push('/owner/tenants/${t.id}');
                            ref.invalidate(tenantsListProvider);
                          },
                        );
                      },
                    ),
                  ),
          ),
        ),
      ]),
    );
  }
}
