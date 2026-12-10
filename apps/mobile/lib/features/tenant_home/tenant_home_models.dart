class InvoiceSummary {
  InvoiceSummary({required this.id, required this.invoiceNo, required this.period, required this.amountDuePaise, required this.outstandingPaise, required this.status, required this.dueDate});
  final String id, invoiceNo, period, status;
  final int amountDuePaise, outstandingPaise;
  final DateTime dueDate;

  bool get isOpen => status == 'UNPAID' || status == 'PARTIAL';

  factory InvoiceSummary.fromJson(Map<String, dynamic> j) => InvoiceSummary(
        id: j['id'] as String,
        invoiceNo: j['invoiceNo'] as String,
        period: j['period'] as String,
        amountDuePaise: j['amountDuePaise'] as int,
        outstandingPaise: j['outstandingPaise'] as int,
        status: j['status'] as String,
        dueDate: DateTime.parse(j['dueDate'] as String),
      );
}

class RecentPayment {
  RecentPayment({required this.receiptId, required this.receiptNo, required this.period, required this.amountPaise, required this.paidAt, required this.paidBySelf});
  final String receiptId, receiptNo, period;
  final int amountPaise;
  final DateTime paidAt;
  final bool paidBySelf;

  factory RecentPayment.fromJson(Map<String, dynamic> j) => RecentPayment(
        receiptId: j['receiptId'] as String,
        receiptNo: j['receiptNo'] as String,
        period: j['period'] as String,
        amountPaise: j['amountPaise'] as int,
        paidAt: DateTime.parse(j['paidAt'] as String),
        paidBySelf: j['paidBySelf'] as bool,
      );
}

class TenantHome {
  TenantHome({
    required this.fullName,
    required this.tenantCode,
    this.propertyName,
    this.roomNumber,
    this.bedLabel,
    this.monthlyRentPaise,
    this.currentMonth,
    required this.outstandingPaise,
    this.nextDueDate,
    required this.openInvoices,
    required this.recentPayments,
  });
  final String fullName, tenantCode;
  final String? propertyName, roomNumber, bedLabel;
  final int? monthlyRentPaise;
  final InvoiceSummary? currentMonth;
  final int outstandingPaise;
  final DateTime? nextDueDate;
  final List<InvoiceSummary> openInvoices;
  final List<RecentPayment> recentPayments;

  factory TenantHome.fromJson(Map<String, dynamic> j) {
    final stay = j['stay'] as Map<String, dynamic>?;
    return TenantHome(
      fullName: j['fullName'] as String,
      tenantCode: j['tenantCode'] as String,
      propertyName: stay?['propertyName'] as String?,
      roomNumber: stay?['roomNumber'] as String?,
      bedLabel: stay?['bedLabel'] as String?,
      monthlyRentPaise: stay?['monthlyRentPaise'] as int?,
      currentMonth: j['currentMonth'] == null ? null : InvoiceSummary.fromJson(j['currentMonth'] as Map<String, dynamic>),
      outstandingPaise: j['outstandingPaise'] as int,
      nextDueDate: j['nextDueDate'] == null ? null : DateTime.parse(j['nextDueDate'] as String),
      openInvoices: (j['openInvoices'] as List).map((i) => InvoiceSummary.fromJson(i as Map<String, dynamic>)).toList(),
      recentPayments: (j['recentPayments'] as List).map((p) => RecentPayment.fromJson(p as Map<String, dynamic>)).toList(),
    );
  }
}
