import 'package:flutter_test/flutter_test.dart';
import 'package:pg_manager/core/validators.dart';

void main() {
  test('phone accepts Indian mobiles with or without +91', () {
    expect(Validators.phone('9876543210'), isNull);
    expect(Validators.phone('+91 98765 43210'), isNull);
    expect(Validators.phone('12345'), isNotNull);
    expect(Validators.phone('5876543210'), isNotNull);
  });

  test('password matches the API rule', () {
    expect(Validators.password('short1'), isNotNull);
    expect(Validators.password('longpassword'), isNotNull);
    expect(Validators.password('longpassw0rd'), isNull);
  });
}
