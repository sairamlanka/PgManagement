import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../widgets/async_view.dart';
import '../tenant_home/tenant_home_repository.dart';
import 'payment_models.dart';
import 'payments_repository.dart';
import 'period_label.dart';

/// One line in the payment basket: an invoice for me or for another tenant.
class BasketLine {
  BasketLine({required this.invoiceId, required this.who, required this.period, required this.amountPaise, required this.isSelf});
  final String invoiceId, who, period;
  final int amountPaise;
  final bool isSelf;
}

class PayRentScreen extends ConsumerStatefulWidget {
  const PayRentScreen({super.key});

  @override
  ConsumerState<PayRentScreen> createState() => _PayRentScreenState();
}

class _PayRentScreenState extends ConsumerState<PayRentScreen> {
  final Set<String> _unselected = {};
  final List<BasketLine> _others = [];
  bool _busy = false;
  String _key = newIdempotencyKey();

  Future<void> _addOther() async {
    final payee = await showDialog<Payee>(context: context, builder: (_) => const _PayeeLookupDialog());
    if (payee == null) return;
    setState(() {
      for (final i in payee.invoices) {
        if (_others.any((o) => o.invoiceId == i.id)) continue;
        _others.add(BasketLine(invoiceId: i.id, who: payee.displayName, period: i.period, amountPaise: i.outstandingPaise, isSelf: false));
      }
    });
    if (payee.invoices.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${payee.displayName} has no rent due.')));
    }
  }

  Future<void> _pay(List<BasketLine> lines) async {
    setState(() => _busy = true);
    try {
      final order = await ref.read(paymentsRepositoryProvider).createOrder(lines.map((l) => l.invoiceId).toList(), _key);
      _key = newIdempotencyKey();
      if (!mounted) return;
      await context.push('/tenant/pay/order/${order.id}');
      ref.invalidate(tenantHomeProvider);
      setState(() => _others.clear());
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(tenantHomeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Pay rent')),
      body: AsyncView(
        value: home,
        onRetry: () => ref.invalidate(tenantHomeProvider),
        builder: (h) {
          final mine = [
            for (final i in h.openInvoices)
              BasketLine(invoiceId: i.id, who: 'You', period: i.period, amountPaise: i.outstandingPaise, isSelf: true),
          ];
          final selected = [...mine.where((l) => !_unselected.contains(l.invoiceId)), ..._others];
          final total = selected.fold<int>(0, (s, l) => s + l.amountPaise);
          return Column(children: [
            Expanded(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text('Your rent', style: Theme.of(context).textTheme.titleMedium),
                if (mine.isEmpty) const ListTile(contentPadding: EdgeInsets.zero, title: Text('Nothing due. You are all paid up.')),
                for (final l in mine)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: !_unselected.contains(l.invoiceId),
                    onChanged: (v) => setState(() => v == true ? _unselected.remove(l.invoiceId) : _unselected.add(l.invoiceId)),
                    title: Text('Rent for ${periodLabel(l.period)}'),
                    secondary: Text(formatRupees(l.amountPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(height: 16),
                Text('Paying for others', style: Theme.of(context).textTheme.titleMedium),
                for (final l in _others)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_outline),
                    title: Text('${l.who} · ${periodLabel(l.period)}'),
                    subtitle: Text(formatRupees(l.amountPaise)),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _others.remove(l)),
                    ),
                  ),
                TextButton.icon(
                  onPressed: _addOther,
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Pay for another tenant'),
                ),
              ]),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Text('Total (${selected.length} ${selected.length == 1 ? 'invoice' : 'invoices'})'),
                    const Spacer(),
                    Text(formatRupees(total), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ]),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: selected.isEmpty || _busy ? null : () => _pay(selected),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : Text('Pay ${formatRupees(total)} by UPI'),
                  ),
                ]),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

class _PayeeLookupDialog extends ConsumerStatefulWidget {
  const _PayeeLookupDialog();

  @override
  ConsumerState<_PayeeLookupDialog> createState() => _PayeeLookupDialogState();
}

class _PayeeLookupDialogState extends ConsumerState<_PayeeLookupDialog> {
  final _input = TextEditingController();
  Payee? _found;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final v = _input.text.trim();
    if (v.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _found = null;
    });
    final isCode = RegExp(r'^[Tt][A-Za-z0-9]{7}$').hasMatch(v);
    try {
      final p = await ref.read(paymentsRepositoryProvider).lookup(phone: isCode ? null : v, code: isCode ? v.toUpperCase() : null);
      setState(() => _found = p);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Pay for another tenant'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _input,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Mobile number or tenant ID',
              suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _busy ? null : _search),
            ),
            onSubmitted: (_) => _search(),
          ),
          const SizedBox(height: 12),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_found != null)
            Card(
              child: ListTile(
                title: Text(_found!.displayName),
                subtitle: Text(_found!.propertyName ?? ''),
                trailing: Text(formatRupees(_found!.outstandingPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _found == null ? null : () => Navigator.pop(context, _found), child: const Text('Add')),
        ],
      );
}
