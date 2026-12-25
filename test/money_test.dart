import 'package:couple_wallet/features/home/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats rupees with Indian grouping', () {
    expect(formatRupees(0), '₹0.00');
    expect(formatRupees(999.5), '₹999.50');
    expect(formatRupees(1234567), '₹12,34,567.00');
    expect(formatRupees(-1500), '-₹1,500.00');
  });

  test('accepts only positive amounts with up to 2 decimals', () {
    expect(validateAmount('10'), isNull);
    expect(validateAmount('10.55'), isNull);
    for (final bad in ['', '0', '-5', '1.234', '1,000', 'abc']) {
      expect(validateAmount(bad), isNotNull, reason: bad);
    }
  });
}
