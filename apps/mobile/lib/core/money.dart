import 'package:intl/intl.dart';

final _inr = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _inrPaise = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

/// API amounts are integer paise. Shows ₹8,000 or ₹8,000.50 when there are paise.
String formatRupees(int paise) => paise % 100 == 0 ? _inr.format(paise ~/ 100) : _inrPaise.format(paise / 100);

/// Parses a rupee amount typed by a user ("8000" or "8,000.50") into paise.
int? parseRupeesToPaise(String input) {
  final cleaned = input.replaceAll(RegExp(r'[,₹\s]'), '');
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(cleaned)) return null;
  final parts = cleaned.split('.');
  final rupees = int.parse(parts[0]);
  final paise = parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0;
  return rupees * 100 + paise;
}
