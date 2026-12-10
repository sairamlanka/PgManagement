import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'period_label.dart';

/// Draws a rent receipt on the phone from the receipt details the database returns (only to the owner, the
/// payer, or the tenant it's for). The built-in PDF font has no rupee sign, so amounts use "Rs.".
Future<Uint8List> buildReceiptPdf(Map<String, dynamic> r) async {
  String rs(int paise) {
    final f = NumberFormat.decimalPattern('en_IN');
    final whole = f.format(paise ~/ 100);
    final p = paise % 100;
    return 'Rs. $whole${p == 0 ? '' : '.${p.toString().padLeft(2, '0')}'}';
  }

  final method = switch (r['method']) { 'CASH' => 'Cash', 'BANK_TRANSFER' => 'Bank transfer', _ => 'UPI' };
  final rows = <List<String>>[
    ['Receipt no.', '${r['receiptNo']}'],
    ['Date', DateFormat('d MMM yyyy').format(DateTime.parse(r['issuedAt'] as String).toLocal())],
    ['Tenant', '${r['tenantName']}'],
    ['Room', '${r['roomBed']}'],
    ['Rent for', periodLabel(r['period'] as String)],
    ['Invoice', '${r['invoiceNo']}'],
    ['Paid by', method],
    if (r['utr'] != null) ['UPI reference', '${r['utr']}'],
    if (r['paidBy'] != null) ['Paid on behalf by', '${r['paidBy']}'],
  ];

  final doc = pw.Document(title: 'Receipt ${r['receiptNo']}');
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a5,
    margin: const pw.EdgeInsets.all(32),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text('${r['propertyName']}', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      pw.Text('${r['propertyAddress']}', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
      pw.Text('${r['ownerName']}', style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
      pw.SizedBox(height: 20),
      pw.Text('RENT RECEIPT', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, letterSpacing: 1.5)),
      pw.SizedBox(height: 12),
      ...rows.map((row) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Row(children: [
              pw.SizedBox(width: 120, child: pw.Text(row[0], style: const pw.TextStyle(color: PdfColors.grey700))),
              pw.Expanded(child: pw.Text(row[1])),
            ]),
          )),
      pw.Divider(height: 24),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text('Amount received', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        pw.Text(rs((r['amountPaise'] as num).toInt()), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
      ]),
      pw.Spacer(),
      pw.Text('Paid directly to the PG owner. Confirmed by the owner in PG Manager.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
    ]),
  ));
  return doc.save();
}
