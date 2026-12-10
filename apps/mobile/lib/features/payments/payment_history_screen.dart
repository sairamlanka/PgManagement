import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'payment_models.dart';
import 'payments_repository.dart';
import 'period_label.dart';

class PaymentHistoryScreen extends ConsumerWidget {
  const PaymentHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(tenantHistoryProvider);
    final orders = ref.watch(tenantOrdersProvider);
    final pending = (orders.value ?? const <PaymentOrder>[])
        .where((o) => o.status == OrderStatus.awaitingConfirmation || o.status == OrderStatus.created || o.status == OrderStatus.rejected)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Payment history')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(tenantOrdersProvider);
          ref.invalidate(tenantHistoryProvider);
          await ref.read(tenantHistoryProvider.future);
        },
        child: AsyncView(
          value: history,
          onRetry: () => ref.invalidate(tenantHistoryProvider),
          builder: (items) => ListView(padding: const EdgeInsets.all(16), children: [
            if (pending.isNotEmpty) ...[
              Text('In progress', style: Theme.of(context).textTheme.titleMedium),
              for (final o in pending)
                Card(
                  child: ListTile(
                    leading: Icon(
                      o.status == OrderStatus.rejected ? Icons.error_outline : Icons.hourglass_top,
                      color: o.status == OrderStatus.rejected ? AppColors.overdue : AppColors.pending,
                    ),
                    title: Text(formatRupees(o.amountTotalPaise)),
                    subtitle: Text(orderStatusLabel(o.status)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/tenant/pay/order/${o.id}'),
                  ),
                ),
              const SizedBox(height: 16),
            ],
            Text('Receipts', style: Theme.of(context).textTheme.titleMedium),
            if (items.isEmpty) const ListTile(contentPadding: EdgeInsets.zero, title: Text('No payments yet.')),
            for (final h in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long_outlined, color: AppColors.available),
                title: Text(switch (h.direction) {
                  HistoryDirection.self => 'Rent for ${periodLabel(h.period)}',
                  HistoryDirection.paidForOther => 'For ${h.otherParty} · ${periodLabel(h.period)}',
                  HistoryDirection.paidForMe => 'Rent for ${periodLabel(h.period)} · paid by ${h.otherParty ?? 'another tenant'}',
                }),
                subtitle: Text('${DateFormat('d MMM yyyy').format(h.paidAt)} · ${h.receiptNo}'),
                trailing: Text(formatRupees(h.amountPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                onTap: () async {
                  try {
                    final path = await ref.read(paymentsRepositoryProvider).downloadReceipt(h.receiptId, asOwner: false, fileName: h.receiptNo);
                    await OpenFilex.open(path, type: 'application/pdf');
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
              ),
          ]),
        ),
      ),
    );
  }
}
