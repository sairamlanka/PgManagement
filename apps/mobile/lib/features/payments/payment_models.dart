class OrderItem {
  OrderItem({required this.invoiceId, required this.period, required this.amountPaise, required this.beneficiaryName, required this.isSelf, this.tenantId, this.room, this.bed});
  final String invoiceId, period, beneficiaryName;
  final int amountPaise;
  final bool isSelf;
  final String? tenantId, room, bed;

  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
        invoiceId: j['invoiceId'] as String,
        period: j['period'] as String,
        amountPaise: j['amountPaise'] as int,
        beneficiaryName: j['beneficiaryName'] as String,
        isSelf: j['isSelf'] as bool? ?? false,
        tenantId: j['tenantId'] as String?,
        room: j['room'] as String?,
        bed: j['bed'] as String?,
      );
}

enum OrderStatus { created, awaitingConfirmation, confirmed, rejected, expired }

OrderStatus orderStatusFromApi(String s) => switch (s) {
      'CREATED' => OrderStatus.created,
      'AWAITING_CONFIRMATION' => OrderStatus.awaitingConfirmation,
      'CONFIRMED' => OrderStatus.confirmed,
      'REJECTED' => OrderStatus.rejected,
      _ => OrderStatus.expired,
    };

String orderStatusLabel(OrderStatus s) => switch (s) {
      OrderStatus.created => 'Not paid yet',
      OrderStatus.awaitingConfirmation => 'Awaiting owner confirmation',
      OrderStatus.confirmed => 'Paid',
      OrderStatus.rejected => 'Rejected by owner',
      OrderStatus.expired => 'Expired',
    };

class PaymentOrder {
  PaymentOrder({
    required this.id,
    required this.reference,
    required this.status,
    required this.amountTotalPaise,
    required this.payeeVpa,
    this.payeeName,
    this.upiUrl,
    this.utr,
    this.rejectReason,
    required this.createdAt,
    this.payerName,
    this.payerPhone,
    this.receivedPaise,
    required this.items,
  });
  final String id, reference, payeeVpa;
  final OrderStatus status;
  final int amountTotalPaise;
  final String? payeeName, upiUrl, utr, rejectReason, payerName, payerPhone;
  final int? receivedPaise;
  final DateTime createdAt;
  final List<OrderItem> items;

  factory PaymentOrder.fromJson(Map<String, dynamic> j) => PaymentOrder(
        id: j['id'] as String,
        reference: j['reference'] as String,
        status: orderStatusFromApi(j['status'] as String),
        amountTotalPaise: j['amountTotalPaise'] as int,
        payeeVpa: j['payeeVpa'] as String,
        payeeName: j['payeeName'] as String?,
        upiUrl: j['upiUrl'] as String?,
        utr: j['utr'] as String?,
        rejectReason: j['rejectReason'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        payerName: j['payerName'] as String?,
        payerPhone: j['payerPhone'] as String?,
        receivedPaise: (j['payment'] as Map<String, dynamic>?)?['amountReceivedPaise'] as int?,
        items: (j['items'] as List).map((i) => OrderItem.fromJson(i as Map<String, dynamic>)).toList(),
      );
}

class PayeeInvoice {
  PayeeInvoice({required this.id, required this.period, required this.outstandingPaise});
  final String id, period;
  final int outstandingPaise;
}

class Payee {
  Payee({required this.displayName, this.propertyName, required this.outstandingPaise, required this.invoices});
  final String displayName;
  final String? propertyName;
  final int outstandingPaise;
  final List<PayeeInvoice> invoices;

  factory Payee.fromJson(Map<String, dynamic> j) => Payee(
        displayName: j['displayName'] as String,
        propertyName: j['propertyName'] as String?,
        outstandingPaise: j['outstandingPaise'] as int,
        invoices: (j['invoices'] as List)
            .map((i) => PayeeInvoice(id: i['id'] as String, period: i['period'] as String, outstandingPaise: i['outstandingPaise'] as int))
            .toList(),
      );
}

enum HistoryDirection { self, paidForOther, paidForMe }

class HistoryEntry {
  HistoryEntry({required this.receiptId, required this.receiptNo, required this.period, required this.amountPaise, required this.paidAt, required this.method, this.utr, required this.direction, this.otherParty});
  final String receiptId, receiptNo, period, method;
  final int amountPaise;
  final DateTime paidAt;
  final String? utr, otherParty;
  final HistoryDirection direction;

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        receiptId: j['receiptId'] as String,
        receiptNo: j['receiptNo'] as String,
        period: j['period'] as String,
        amountPaise: j['amountPaise'] as int,
        paidAt: DateTime.parse(j['paidAt'] as String),
        method: j['method'] as String,
        utr: j['utr'] as String?,
        direction: switch (j['direction']) {
          'SELF' => HistoryDirection.self,
          'PAID_FOR_OTHER' => HistoryDirection.paidForOther,
          _ => HistoryDirection.paidForMe,
        },
        otherParty: j['otherParty'] as String?,
      );
}

class LedgerBeneficiary {
  LedgerBeneficiary({required this.receiptId, required this.tenantName, required this.room, required this.period, required this.amountPaise});
  final String receiptId, tenantName, room, period;
  final int amountPaise;
}

class LedgerEntry {
  LedgerEntry({required this.paymentId, required this.confirmedAt, required this.method, required this.amountReceivedPaise, this.utr, this.note, this.payerName, required this.beneficiaries});
  final String paymentId, method;
  final DateTime confirmedAt;
  final int amountReceivedPaise;
  final String? utr, note, payerName;
  final List<LedgerBeneficiary> beneficiaries;

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
        paymentId: j['paymentId'] as String,
        confirmedAt: DateTime.parse(j['confirmedAt'] as String),
        method: j['method'] as String,
        amountReceivedPaise: j['amountReceivedPaise'] as int,
        utr: j['utr'] as String?,
        note: j['note'] as String?,
        payerName: j['payerName'] as String?,
        beneficiaries: (j['beneficiaries'] as List)
            .map((b) => LedgerBeneficiary(
                  receiptId: b['receiptId'] as String,
                  tenantName: b['tenantName'] as String,
                  room: b['room'] as String,
                  period: b['period'] as String,
                  amountPaise: b['amountPaise'] as int,
                ))
            .toList(),
      );
}

class OpenInvoice {
  OpenInvoice({required this.id, required this.tenantName, required this.period, required this.outstandingPaise, required this.place});
  final String id, tenantName, period, place;
  final int outstandingPaise;

  factory OpenInvoice.fromJson(Map<String, dynamic> j) => OpenInvoice(
        id: j['id'] as String,
        tenantName: j['tenantName'] as String,
        period: j['period'] as String,
        outstandingPaise: j['outstandingPaise'] as int,
        place: 'Room ${j['roomNumber']} · Bed ${j['bedLabel']}',
      );
}
