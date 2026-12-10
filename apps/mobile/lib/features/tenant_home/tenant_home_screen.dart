import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../notifications/notifications_screen.dart';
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Monthly rent', style: text.bodySmall)),
            if (cm != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: invoiceStatusColor(cm.status).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Text(
                  'This month: ${invoiceStatusLabel(cm.status)}',
                  style: TextStyle(color: invoiceStatusColor(cm.status), fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
          ]),
          Text(h.monthlyRentPaise == null ? '-' : formatRupees(h.monthlyRentPaise!), style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
          const Divider(height: 24),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Outstanding', style: text.bodySmall),
                Text(
                  formatRupees(h.outstandingPaise),
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: h.outstandingPaise > 0 ? AppColors.overdue : AppColors.available),
                ),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('Next due', style: text.bodySmall),
              Text(h.nextDueDate == null ? 'Nothing due' : DateFormat('d MMM yyyy').format(h.nextDueDate!), style: text.titleMedium),
            ]),
          ]),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => context.go('/tenant/pay'),
            icon: const Icon(Icons.currency_rupee),
            label: Text(h.outstandingPaise > 0 ? 'Pay rent' : 'Pay for another tenant'),
          ),
        ]),
      ),
    );
  }
}
