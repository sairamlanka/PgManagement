import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../my_id/my_id_repository.dart';
import '../notifications/notifications_screen.dart';
import '../../widgets/form_scaffold.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'tenant_home_models.dart';
import 'tenant_home_repository.dart';

String invoiceStatusLabel(String s) => switch (s) {
      'PAID' => 'Paid',
      'PARTIAL' => 'Partly paid',
      'UNPAID' => 'Unpaid',
      _ => 'Cancelled',
    };

Color invoiceStatusColor(String s) => switch (s) {
      'PAID' => AppColors.available,
      'PARTIAL' => AppColors.pending,
      'UNPAID' => AppColors.overdue,
      _ => AppColors.maintenance,
    };

class TenantHomeScreen extends ConsumerWidget {
  const TenantHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(tenantHomeProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Home'),
        actions: const [NotificationBell(path: '/tenant/home/notifications')],
      ),
      body: AsyncView(
        value: home,
        onRetry: () => ref.invalidate(tenantHomeProvider),
        builder: (h) => RefreshIndicator(
          onRefresh: () => ref.refresh(tenantHomeProvider.future),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text('Hi, ${h.fullName.split(' ').first}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
            if (h.propertyName != null)
              Text('${h.propertyName} · Room ${h.roomNumber} · Bed ${h.bedLabel}', style: Theme.of(context).textTheme.bodyMedium),
            Text('Tenant ID ${h.tenantCode}', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            const _IdReminder(),
            _RentCard(h),
            const SizedBox(height: 24),
            Text('Recent payments', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (h.recentPayments.isEmpty)
              const Card(child: ListTile(title: Text('No payments yet.')))
            else
              Card(
                child: Column(children: [
                  for (final p in h.recentPayments)
                    ListTile(
                      leading: const Icon(Icons.receipt_long_outlined, color: AppColors.available),
                      title: Text('Rent for ${DateFormat('MMMM yyyy').format(DateTime.parse('${p.period}-01'))}'),
                      subtitle: Text('${DateFormat('d MMM yyyy').format(p.paidAt)}${p.paidBySelf ? '' : ' · paid by another tenant'}'),
                      trailing: Text(formatRupees(p.amountPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

class _RentCard extends StatelessWidget {
  const _RentCard(this.h);
  final TenantHome h;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final cm = h.currentMonth;
    final owes = h.outstandingPaise > 0;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: AppColors.heroGradient,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: AppColors.brand.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(owes ? 'Amount due' : 'All paid up', style: text.bodyMedium?.copyWith(color: Colors.white70))),
          if (cm != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
              child: Text(
                'This month: ${invoiceStatusLabel(cm.status)}',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        Text(formatRupees(h.outstandingPaise), style: text.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: _HeroFact('Monthly rent', h.monthlyRentPaise == null ? '-' : formatRupees(h.monthlyRentPaise!)),
          ),
          Expanded(
            child: _HeroFact('Next due', h.nextDueDate == null ? 'Nothing due' : DateFormat('d MMM yyyy').format(h.nextDueDate!)),
          ),
        ]),
        const SizedBox(height: 18),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.brandDeep),
          onPressed: () => context.go('/tenant/pay'),
          icon: const Icon(Icons.currency_rupee),
          label: Text(owes ? 'Pay rent' : 'Pay for another tenant'),
        ),
      ]),
    );
  }
}

class _HeroFact extends StatelessWidget {
  const _HeroFact(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
      ]);
}

/// Asks the tenant to upload their Aadhaar until it is on file.
class _IdReminder extends ConsumerWidget {
  const _IdReminder();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = ref.watch(myIdProvider).value;
    if (doc == null || doc.complete) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: InfoNote(
        icon: Icons.badge_outlined,
        color: AppColors.pending,
        text: 'Your PG owner is waiting for your Aadhaar.',
        action: FilledButton.tonal(onPressed: () => context.push('/tenant/profile/id'), child: const Text('Upload now')),
      ),
    );
  }
}
