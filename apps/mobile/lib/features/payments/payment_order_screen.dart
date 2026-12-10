import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'payment_models.dart';
import 'payments_repository.dart';
import 'period_label.dart';

final paymentOrderProvider =
    FutureProvider.autoDispose.family<PaymentOrder, String>((ref, id) => ref.watch(paymentsRepositoryProvider).order(id));

/// Pay with a UPI app (intent) or by QR, then enter the UTR so the owner can confirm.
class PaymentOrderScreen extends ConsumerStatefulWidget {
  const PaymentOrderScreen({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<PaymentOrderScreen> createState() => _PaymentOrderScreenState();
}

class _PaymentOrderScreenState extends ConsumerState<PaymentOrderScreen> {
  final _utr = TextEditingController();
  bool _showQr = false;
  bool _busy = false;

  @override
  void dispose() {
    _utr.dispose();
    super.dispose();
  }

  Future<void> _openUpiApp(PaymentOrder o) async {
    final ok = await launchUrl(Uri.parse(o.upiUrl!), mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      setState(() => _showQr = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No UPI app found. Scan the QR from another phone.')));
    }
  }

  Future<void> _submitUtr() async {
    final utr = _utr.text.replaceAll(RegExp(r'\s'), '');
    if (!RegExp(r'^\d{12}$').hasMatch(utr)) {
      showError(context, 'Enter the 12-digit UPI reference (UTR) shown in your UPI app.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(paymentsRepositoryProvider).submitUtr(widget.orderId, utr);
      ref.invalidate(paymentOrderProvider(widget.orderId));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = ref.watch(paymentOrderProvider(widget.orderId));
    return Scaffold(
      appBar: AppBar(title: const Text('Payment')),
      body: AsyncView(
        value: order,
        onRetry: () => ref.invalidate(paymentOrderProvider(widget.orderId)),
        builder: (o) => RefreshIndicator(
          onRefresh: () => ref.refresh(paymentOrderProvider(widget.orderId).future),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Pay to ${o.payeeName ?? ''}', style: Theme.of(context).textTheme.bodySmall),
                  Row(children: [
                    Expanded(child: SelectableText(o.payeeVpa, style: Theme.of(context).textTheme.titleMedium)),
                    IconButton(
                      tooltip: 'Copy UPI ID',
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: () => Clipboard.setData(ClipboardData(text: o.payeeVpa)),
                    ),
                  ]),
                  Text(formatRupees(o.amountTotalPaise), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text('Reference ${o.reference}', style: Theme.of(context).textTheme.bodySmall),
                  const Divider(height: 24),
                  for (final i in o.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Expanded(child: Text('${i.isSelf ? 'You' : i.beneficiaryName} · ${periodLabel(i.period)}')),
                        Text(formatRupees(i.amountPaise)),
                      ]),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            ..._body(context, o),
          ]),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, PaymentOrder o) {
    switch (o.status) {
      case OrderStatus.created:
      case OrderStatus.expired:
        return [
          const Text('1. Pay the exact amount to the UPI ID above.'),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: () => _openUpiApp(o), icon: const Icon(Icons.open_in_new), label: const Text('Pay with UPI app')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _showQr = !_showQr),
            icon: const Icon(Icons.qr_code_2),
            label: Text(_showQr ? 'Hide QR code' : 'Show QR code'),
          ),
          if (_showQr)
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12),
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: QrImageView(data: o.upiUrl!, size: 220, semanticsLabel: 'UPI QR code for ${formatRupees(o.amountTotalPaise)}'),
              ),
            ),
          const SizedBox(height: 24),
          const Text('2. Enter the 12-digit UPI reference (UTR) from your UPI app.'),
          const SizedBox(height: 8),
          TextField(
            controller: _utr,
            keyboardType: TextInputType.number,
            maxLength: 14,
            decoration: const InputDecoration(labelText: 'UPI reference / UTR', counterText: ''),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _submitUtr,
            child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text("I've paid"),
          ),
          if (o.status == OrderStatus.created)
            TextButton(
              onPressed: () async {
                await ref.read(paymentsRepositoryProvider).cancel(o.id);
                if (context.mounted) context.pop();
              },
              child: const Text('Cancel this payment'),
            ),
        ];
      case OrderStatus.awaitingConfirmation:
        return [
          const _StatusPanel(
            icon: Icons.hourglass_top,
            color: AppColors.pending,
            title: 'Waiting for your owner to confirm',
            body: 'Your owner will check that the money arrived and confirm it. You will get a receipt as soon as they do.',
          ),
          if (o.utr != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('UPI reference: ${o.utr}')),
        ];
      case OrderStatus.confirmed:
        return [
          const _StatusPanel(
            icon: Icons.check_circle,
            color: AppColors.available,
            title: 'Paid',
            body: 'Your owner confirmed the payment. Receipts are in Payment history.',
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => context.go('/tenant/history'), child: const Text('View receipts')),
        ];
      case OrderStatus.rejected:
        return [
          _StatusPanel(
            icon: Icons.error_outline,
            color: AppColors.overdue,
            title: 'Your owner could not find this payment',
            body: o.rejectReason ?? 'Contact your owner, or pay again.',
          ),
        ];
    }
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.icon, required this.color, required this.title, required this.body});
  final IconData icon;
  final Color color;
  final String title, body;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(body),
            ]),
          ),
        ]),
      );
}
