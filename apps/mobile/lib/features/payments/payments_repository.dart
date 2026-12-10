import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/api_client.dart';
import '../../core/providers.dart';
import 'payment_models.dart';

/// Random key per Pay tap, so a double tap or a retry never creates two payments.
String newIdempotencyKey() {
  final r = Random.secure();
  return List.generate(24, (_) => r.nextInt(36).toRadixString(36)).join();
}

class PaymentsRepository {
  PaymentsRepository(this.api);
  final ApiClient api;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  // tenant
  Future<Payee> lookup({String? phone, String? code}) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/tenant/payees/lookup', queryParameters: {'phone': ?phone, 'code': ?code});
        return Payee.fromJson(res.data!);
      });

  Future<PaymentOrder> createOrder(List<String> invoiceIds, String idempotencyKey) => _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/tenant/payment-orders',
            data: {'invoiceIds': invoiceIds}, options: Options(headers: {'Idempotency-Key': idempotencyKey}));
        return PaymentOrder.fromJson(res.data!);
      });

  Future<PaymentOrder> order(String id) => _guard(() async {
        final res = await api.dio.get<Map<String, dynamic>>('/tenant/payment-orders/$id');
        return PaymentOrder.fromJson(res.data!);
      });

  Future<List<PaymentOrder>> myOrders() => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/tenant/payment-orders');
        return res.data!.map((o) => PaymentOrder.fromJson(o as Map<String, dynamic>)).toList();
      });

  Future<PaymentOrder> submitUtr(String orderId, String utr) => _guard(() async {
        final res = await api.dio.post<Map<String, dynamic>>('/tenant/payment-orders/$orderId/utr', data: {'utr': utr});
        return PaymentOrder.fromJson(res.data!);
      });

  Future<void> cancel(String orderId) => _guard(() async {
        await api.dio.post('/tenant/payment-orders/$orderId/cancel');
      });

  Future<List<HistoryEntry>> history() => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/tenant/payments');
        return res.data!.map((h) => HistoryEntry.fromJson(h as Map<String, dynamic>)).toList();
      });

  // owner
  Future<List<PaymentOrder>> ownerOrders() => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/owner/payment-orders');
        return res.data!.map((o) => PaymentOrder.fromJson(o as Map<String, dynamic>)).toList();
      });

  Future<void> confirm(String orderId, {int? amountReceivedPaise}) => _guard(() async {
        await api.dio.post('/owner/payment-orders/$orderId/confirm', data: {'amountReceivedPaise': ?amountReceivedPaise});
      });

  Future<void> reject(String orderId, String reason) => _guard(() async {
        await api.dio.post('/owner/payment-orders/$orderId/reject', data: {'reason': reason});
      });

  Future<List<LedgerEntry>> ledger() => _guard(() async {
        final res = await api.dio.get<List<dynamic>>('/owner/payments');
        return res.data!.map((l) => LedgerEntry.fromJson(l as Map<String, dynamic>)).toList();
      });

  Future<List<OpenInvoice>> openInvoices() => _guard(() async {
        final unpaid = await api.dio.get<List<dynamic>>('/owner/invoices', queryParameters: {'status': 'UNPAID'});
        final partial = await api.dio.get<List<dynamic>>('/owner/invoices', queryParameters: {'status': 'PARTIAL'});
        return [...unpaid.data!, ...partial.data!].map((i) => OpenInvoice.fromJson(i as Map<String, dynamic>)).toList();
      });

  Future<void> recordOffline({required String invoiceId, required int amountPaise, required String method, String? reference, String? note}) =>
      _guard(() async {
        await api.dio.post('/owner/payments/offline', data: {
          'invoiceId': invoiceId,
          'amountPaise': amountPaise,
          'method': method,
          if (reference != null && reference.isNotEmpty) 'reference': reference,
          if (note != null && note.isNotEmpty) 'note': note,
        });
      });

  /// Downloads a receipt PDF to the app's temporary folder and returns its path.
  Future<String> downloadReceipt(String receiptId, {required bool asOwner, required String fileName}) => _guard(() async {
        final dir = await getTemporaryDirectory();
        final path = '${dir.path}${Platform.pathSeparator}$fileName.pdf';
        await api.dio.download('/${asOwner ? 'owner' : 'tenant'}/receipts/$receiptId/pdf', path);
        return path;
      });
}

final paymentsRepositoryProvider = Provider((ref) => PaymentsRepository(ref.watch(apiClientProvider)));
final tenantHistoryProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).history());
final tenantOrdersProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).myOrders());
final ownerOrdersProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).ownerOrders());
final ownerLedgerProvider = FutureProvider.autoDispose((ref) => ref.watch(paymentsRepositoryProvider).ledger());
