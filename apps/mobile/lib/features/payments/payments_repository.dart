import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/backend.dart';
import '../../core/providers.dart';
import 'payment_models.dart';
import 'receipt_pdf.dart';

/// Random key per Pay tap, so a double tap or a retry never creates two payments.
String newIdempotencyKey() {
  final r = Random.secure();
  return List.generate(24, (_) => r.nextInt(36).toRadixString(36)).join();
}

class PaymentsRepository {
  PaymentsRepository(this.api);
  final Backend api;

  List<T> _list<T>(dynamic res, T Function(Map<String, dynamic>) f) =>
      (res as List).map((j) => f(j as Map<String, dynamic>)).toList();

  // tenant
  Future<Payee> lookup({String? phone, String? code}) async =>
      Payee.fromJson(await api.rpc<Map<String, dynamic>>('lookup_payee', {'p_phone': phone, 'p_code': code}));

  Future<PaymentOrder> createOrder(List<String> invoiceIds, String idempotencyKey) async => PaymentOrder.fromJson(
      await api.rpc<Map<String, dynamic>>('create_payment_order', {'p_invoice_ids': invoiceIds, 'p_idempotency_key': idempotencyKey}));

  Future<PaymentOrder> order(String id) async =>
      PaymentOrder.fromJson(await api.rpc<Map<String, dynamic>>('payment_order', {'p_id': id}));

  Future<List<PaymentOrder>> myOrders() async => _list(await api.rpc('my_payment_orders'), PaymentOrder.fromJson);

  Future<PaymentOrder> submitUtr(String orderId, String utr) async =>
      PaymentOrder.fromJson(await api.rpc<Map<String, dynamic>>('submit_utr', {'p_order_id': orderId, 'p_utr': utr}));

  Future<void> cancel(String orderId) => api.rpc('cancel_payment_order', {'p_order_id': orderId});

  Future<List<HistoryEntry>> history() async => _list(await api.rpc('tenant_payment_history'), HistoryEntry.fromJson);

  // owner
  Future<List<PaymentOrder>> ownerOrders() async => _list(await api.rpc('owner_payment_orders'), PaymentOrder.fromJson);

  Future<void> confirm(String orderId, {int? amountReceivedPaise}) =>
      api.rpc('confirm_payment', {'p_order_id': orderId, 'p_amount_received_paise': amountReceivedPaise});

  Future<void> reject(String orderId, String reason) => api.rpc('reject_payment', {'p_order_id': orderId, 'p_reason': reason});

  Future<List<LedgerEntry>> ledger() async => _list(await api.rpc('owner_ledger'), LedgerEntry.fromJson);

  Future<List<OpenInvoice>> openInvoices() async {
    final unpaid = await api.rpc<List<dynamic>>('owner_invoices', {'p_status': 'UNPAID'});
    final partial = await api.rpc<List<dynamic>>('owner_invoices', {'p_status': 'PARTIAL'});
    return [...unpaid, ...partial].map((i) => OpenInvoice.fromJson(i as Map<String, dynamic>)).toList();
  }

  Future<void> recordOffline({required String invoiceId, required int amountPaise, required String method, String? reference, String? note}) =>
      api.rpc('record_offline_payment', {
        'p_invoice_id': invoiceId,
        'p_amount_paise': amountPaise,
        'p_method': method,
        'p_reference': (reference == null || reference.isEmpty) ? null : reference,
        'p_note': (note == null || note.isEmpty) ? null : note,
      });

  /// Builds the receipt PDF on the phone and returns its path in the app's temporary folder.
  Future<String> downloadReceipt(String receiptId, {required bool asOwner, required String fileName}) async {
    final details = await api.rpc<Map<String, dynamic>>('receipt_details', {'p_id': receiptId});
    final bytes = await buildReceiptPdf(details);
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}${Platform.pathSeparator}$fileName.pdf';
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }
}

final paymentsRepositoryProvider = Provider((ref) => PaymentsRepository(ref.watch(backendProvider)));
final tenantHistoryProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).history());
final tenantOrdersProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).myOrders());
final ownerOrdersProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).ownerOrders());
final ownerLedgerProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).ledger());
