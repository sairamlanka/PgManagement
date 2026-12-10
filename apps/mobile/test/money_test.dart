import 'package:flutter_test/flutter_test.dart';
import 'package:pg_manager/core/money.dart';

void main() {
  test('formats paise as Indian rupees', () {
    expect(formatRupees(800000), '₹8,000');
    expect(formatRupees(10000000), '₹1,00,000');
    expect(formatRupees(800050), '₹8,000.50');
  });

  test('parses typed rupees into paise', () {
    expect(parseRupeesToPaise('8000'), 800000);
    expect(parseRupeesToPaise('8,000.5'), 800050);
    expect(parseRupeesToPaise('₹ 1,00,000'), 10000000);
    expect(parseRupeesToPaise('abc'), isNull);
    expect(parseRupeesToPaise('-5'), isNull);
  });
}
