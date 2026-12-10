import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import '../dashboard/dashboard_repository.dart';
import 'payment_models.dart';
import 'payments_repository.dart';
import 'period_label.dart';

final _when = DateFormat('d MMM, h:mm a');

class OwnerPaymentsScreen extends ConsumerWidget {
  const OwnerPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingCount = (ref.watch(ownerOrdersProvider).value ?? const [])
        .where((o) => o.status == OrderStatus.awaitingConfirmation)
        .length;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Payments'),
          bottom: TabBar(tabs: [
            Tab(text: pendingCount > 0 ? 'To confirm ($pendingCount)' : 'To confirm'),
            const Tab(text: 'Received'),
          ]),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final done = await showDialog<bool>(context: context, builder: (_) => const _RecordOfflineDialog());
            if (done == true) {
              ref.invalidate(ownerLedgerProvider);
              ref.invalidate(ownerDashboardProvider);
            }
          },
          icon: const Icon(Icons.payments_outlined),
          label: const Text('Record cash'),
        ),
        body: const TabBarView(children: [_ToConfirmTab(), _LedgerTab()]),
      ),
    );
  }
}

class _ToConfirmTab extends ConsumerWidget {
  const _ToConfirmTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(ownerOrdersProvider);
    void reload() {
      ref.invalidate(ownerOrdersProvider);
      ref.invalidate(ownerLedgerProvider);
      ref.invalidate(ownerDashboardProvider);
    }

    return AsyncView(
      value: orders,
      onRetry: reload,
      builder: (list) {
        final awaiting = list.where((o) => o.status == OrderStatus.awaitingConfirmation).toList();
        final started = list.where((o) => o.status == OrderStatus.created).toList();
        return RefreshIndicator(
          onRefresh: () => ref.refresh(ownerOrdersProvider.future),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
            const Text('Check your bank or UPI app for each payment below, then confirm it. Rent is marked paid only after you confirm.'),
            const SizedBox(height: 16),
            if (awaiting.isEmpty) const Card(child: ListTile(title: Text('No payments waiting for confirmation.'))),
            for (final o in awaiting) _OrderCard(order: o, onChanged: reload),
            if (started.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('Started, no UPI reference yet', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              const Text('The tenant opened a payment but has not entered a UTR. Confirm only if you can see the money.'),
              for (final o in started) _OrderCard(order: o, onChanged: reload),
            ],
          ]),
        );
      },
    );
  }
}

class _OrderCard extends ConsumerWidget {
  const _OrderCard({required this.order, required this.onChanged});
  final PaymentOrder order;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(paymentsRepositoryProvider);
    final o = order;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(formatRupees(o.amountTotalPaise), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
            Text(_when.format(o.createdAt.toLocal()), style: Theme.of(context).textTheme.bodySmall),
          ]),
          Text('From ${o.payerName} · ${o.payerPhone}'),
          Text(o.utr != null ? 'UTR ${o.utr}' : 'No UTR entered', style: TextStyle(color: o.utr != null ? null : AppColors.pending)),
          Text('To ${o.payeeVpa} · Ref ${o.reference}', style: Theme.of(context).textTheme.bodySmall),
          const Divider(height: 20),
          for (final i in o.items)
            Row(children: [
              Expanded(child: Text('${i.beneficiaryName} · Room ${i.room}${i.bed != null ? '/${i.bed}' : ''} · ${periodLabel(i.period)}')),
              Text(formatRupees(i.amountPaise)),
            ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final reason = await _askReason(context);
                  if (reason == null) return;
                  try {
                    await repo.reject(o.id, reason);
                    onChanged();
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
                child: const Text('Not received'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () async {
                  final amount = await _askAmount(context, o.amountTotalPaise);
                  if (amount == null) return;
                  try {
                    await repo.confirm(o.id, amountReceivedPaise: amount == o.amountTotalPaise ? null : amount);
                    onChanged();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment confirmed. Receipts sent.')));
                    }
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
                child: const Text('Confirm received'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<String?> _askReason(BuildContext context) {
    final c = TextEditingController(text: 'Payment not found in my account');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark as not received?'),
        content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Reason shown to the tenant'), maxLength: 200),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().isEmpty ? 'Not received' : c.text.trim()), child: const Text('Reject')),
        ],
      ),
    );
  }

  Future<int?> _askAmount(BuildContext context, int expected) {
    final c = TextEditingController(text: (expected / 100).toStringAsFixed(expected % 100 == 0 ? 0 : 2));
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm payment received'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Only confirm if this amount has reached your bank account.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount received', prefixText: '₹ '),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseRupeesToPaise(c.text)), child: const Text('Confirm')),
        ],
      ),
    );
  }
}

class _LedgerTab extends ConsumerWidget {
  const _LedgerTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(ownerLedgerProvider);
    return AsyncView(
      value: ledger,
      onRetry: () => ref.invalidate(ownerLedgerProvider),
      builder: (items) => items.isEmpty
          ? const Center(child: Text('No payments received yet.'))
          : RefreshIndicator(
              onRefresh: () => ref.refresh(ownerLedgerProvider.future),
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final p = items[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ExpansionTile(
                      title: Text('${formatRupees(p.amountReceivedPaise)} · ${p.method == 'UPI' ? 'UPI' : p.method == 'CASH' ? 'Cash' : 'Bank transfer'}'),
                      subtitle: Text('${_when.format(p.confirmedAt.toLocal())} · from ${p.payerName ?? '-'}${p.utr != null ? '\nUTR ${p.utr}' : ''}'),
                      children: [
                        for (final b in p.beneficiaries)
                          ListTile(
                            dense: true,
                            title: Text('${b.tenantName} · Room ${b.room} · ${periodLabel(b.period)}'),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              Text(formatRupees(b.amountPaise)),
                              IconButton(
                                tooltip: 'Receipt',
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                onPressed: () async {
                                  try {
                                    final path = await ref.read(paymentsRepositoryProvider).downloadReceipt(b.receiptId, asOwner: true, fileName: 'receipt-${b.receiptId.substring(0, 8)}');
                                    await OpenFilex.open(path, type: 'application/pdf');
                                  } catch (e) {
                                    if (context.mounted) showError(context, e);
                                  }
                                },
                              ),
                            ]),
                          ),
                        if (p.note != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Text(p.note!, style: Theme.of(context).textTheme.bodySmall)),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}

class _RecordOfflineDialog extends ConsumerStatefulWidget {
  const _RecordOfflineDialog();

  @override
  ConsumerState<_RecordOfflineDialog> createState() => _RecordOfflineDialogState();
}

class _RecordOfflineDialogState extends ConsumerState<_RecordOfflineDialog> {
  List<OpenInvoice>? _invoices;
  String? _invoiceId;
  String _method = 'CASH';
  final _amount = TextEditingController();
  final _ref = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ref.read(paymentsRepositoryProvider).openInvoices().then((v) {
      if (mounted) setState(() => _invoices = v);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = '$e');
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = parseRupeesToPaise(_amount.text);
    if (_invoiceId == null || amount == null || amount <= 0) {
      setState(() => _error = 'Choose an invoice and enter the amount');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(paymentsRepositoryProvider).recordOffline(invoiceId: _invoiceId!, amountPaise: amount, method: _method, reference: _ref.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Record a payment'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (_invoices == null)
              const Center(child: CircularProgressIndicator())
            else
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _invoiceId,
                decoration: const InputDecoration(labelText: 'Invoice'),
                items: [
                  for (final i in _invoices!)
                    DropdownMenuItem(value: i.id, child: Text('${i.tenantName} · ${periodLabel(i.period)} · ${formatRupees(i.outstandingPaise)}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() {
                  _invoiceId = v;
                  final inv = _invoices!.firstWhere((i) => i.id == v);
                  _amount.text = (inv.outstandingPaise / 100).toStringAsFixed(inv.outstandingPaise % 100 == 0 ? 0 : 2);
                }),
              ),
            const SizedBox(height: 12),
            TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ ')),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'CASH', label: Text('Cash')),
                ButtonSegment(value: 'BANK_TRANSFER', label: Text('Bank')),
                ButtonSegment(value: 'UPI', label: Text('UPI')),
              ],
              selected: {_method},
              onSelectionChanged: (s) => setState(() => _method = s.first),
            ),
            const SizedBox(height: 12),
            TextField(controller: _ref, decoration: const InputDecoration(labelText: 'Reference (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Save')),
        ],
      );
}
