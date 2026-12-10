import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../notifications/notifications_screen.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'dashboard_models.dart';
import 'dashboard_repository.dart';

class OwnerDashboardScreen extends ConsumerWidget {
  const OwnerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dash = ref.watch(ownerDashboardProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: const [NotificationBell(path: '/owner/dashboard/notifications')],
      ),
      body: AsyncView(
        value: dash,
        onRetry: () => ref.invalidate(ownerDashboardProvider),
        builder: (d) => RefreshIndicator(
          onRefresh: () => ref.refresh(ownerDashboardProvider.future),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            _CollectionCard(d),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.05,
              children: [
                _Stat('Properties', '${d.properties}', Icons.apartment),
                _Stat('Rooms', '${d.rooms}', Icons.meeting_room_outlined),
                _Stat('Beds', '${d.totalBeds}', Icons.bed_outlined),
                _Stat('Occupied', '${d.occupied}', Icons.person, color: AppColors.occupied),
                _Stat('Available', '${d.available}', Icons.check_circle_outline, color: AppColors.available),
                _Stat('Tenants', '${d.tenants}', Icons.people_outline),
              ],
            ),
            if (d.reserved + d.maintenance > 0) ...[
              const SizedBox(height: 8),
              Text('${d.reserved} reserved · ${d.maintenance} under maintenance', style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 24),
            Row(children: [
              Expanded(child: Text('Pending rent', style: Theme.of(context).textTheme.titleMedium)),
              Text('${d.pendingTenants.length} tenants', style: Theme.of(context).textTheme.bodySmall),
            ]),
            const SizedBox(height: 8),
            if (d.pendingTenants.isEmpty)
              const Card(child: ListTile(leading: Icon(Icons.celebration_outlined), title: Text('Everyone has paid. Nothing pending.')))
            else
              Card(
                child: Column(children: [
                  for (final p in d.pendingTenants) _PendingRow(p),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard(this.d);
  final OwnerDashboard d;

  @override
  Widget build(BuildContext context) {
    final total = d.collectedPaise + d.pendingPaise;
    final ratio = total == 0 ? 0.0 : d.collectedPaise / total;
    final month = DateFormat('MMMM yyyy').format(DateTime.parse('${d.period}-01'));
    final text = Theme.of(context).textTheme;
    const white = Colors.white;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: AppColors.heroGradient,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: AppColors.brand.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Rent collected · $month', style: text.bodyMedium?.copyWith(color: Colors.white70)),
        const SizedBox(height: 6),
        Text(formatRupees(d.collectedPaise), style: text.headlineMedium?.copyWith(color: white, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 8,
            color: const Color(0xFF86EFAC),
            backgroundColor: Colors.white.withValues(alpha: 0.2),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Text('${(ratio * 100).round()}% collected', style: text.bodySmall?.copyWith(color: Colors.white70)),
          const Spacer(),
          Text('Pending ', style: text.bodySmall?.copyWith(color: Colors.white70)),
          Text(formatRupees(d.pendingPaise), style: text.titleSmall?.copyWith(color: white, fontWeight: FontWeight.w700)),
        ]),
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, {this.color});
  final String label, value;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.brand;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: c, size: 18),
          ),
          Text(value, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _PendingRow extends StatelessWidget {
  const _PendingRow(this.p);
  final PendingTenant p;

  @override
  Widget build(BuildContext context) => ListTile(
        title: Text(p.tenantName),
        subtitle: Text(p.place),
        leading: CircleAvatar(
          backgroundColor: (p.overdue ? AppColors.overdue : AppColors.pending).withValues(alpha: 0.12),
          child: Text(p.tenantName.isEmpty ? '?' : p.tenantName[0].toUpperCase(),
              style: TextStyle(color: p.overdue ? AppColors.overdue : AppColors.pending, fontWeight: FontWeight.w700)),
        ),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(formatRupees(p.outstandingPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(
            p.overdue ? 'Overdue' : 'Due ${DateFormat('d MMM').format(p.oldestDue)}',
            style: TextStyle(fontSize: 12, color: p.overdue ? AppColors.overdue : AppColors.pending),
          ),
        ]),
        onTap: () => context.push('/owner/tenants/${p.tenantId}'),
      );
}
