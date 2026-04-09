import 'package:flutter_test/flutter_test.dart';
import 'package:digital_accounts/number_formatting.dart';

void main() {
  group('formatNumber', () {
    test('formats standard numbers to 2 decimal places', () {
      expect(formatNumber(10, 'AMOUNT'), '10.00');
      expect(formatNumber(10.5, 'AMOUNT'), '10.50');
      expect(formatNumber(10.123, 'AMOUNT'), '10.12');
      expect(formatNumber(10.126, 'AMOUNT'), '10.13'); // Rounding
    });

    test('formats specific columns with variable precision', () {
      // All columns now standardized to 2 decimal places for display consistency
      // CBM/KG RATE
      expect(formatNumber(0.99900, 'CBM/KG RATE'), '1.00');
      expect(formatNumber(0.9900, 'CBM/KG RATE'), '0.99');
      expect(formatNumber(0.999900, 'CBM/KG RATE'), '1.00');
      expect(formatNumber(0.900, 'CBM/KG RATE'), '0.90');

      // RATE with integer values
      expect(formatNumber(5, 'RATE'), '5.00');
      expect(formatNumber(5.1, 'RATE'), '5.10');
    });

    test('handles null and invalid inputs gracefully', () {
      expect(formatNumber(null, 'AMOUNT'), '-');
      expect(
        formatNumber('abc', 'AMOUNT'),
        'abc',
      ); // Returns original text if not number? Or 0.00?
      // Let's check implementation behavior for non-numeric strings
    });

    test('handles string inputs', () {
      expect(formatNumber('10.5', 'AMOUNT'), '10.50');
      expect(formatNumber(' 10.5 ', 'AMOUNT'), '10.50');
    });

    test('handles zero', () {
      expect(formatNumber(0, 'AMOUNT'), '0.00');
      expect(formatNumber(0.000, 'AMOUNT'), '0.00');
    });
  });
}
