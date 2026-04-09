import 'lib/number_formatting.dart';

class MockObject {
  @override
  String toString() => '3';
}

void main() {
  void check(dynamic input, String column, String expected) {
    final String res = formatNumber(input, column);
    if (res != expected) {
      print(
        'FAIL: input=$input col=$column -> got "$res", expected "$expected"',
      );
    } else {
      print('PASS: input=$input col=$column -> "$res"');
    }
  }

  print('--- Testing Variable Precision Columns ---');
  check('3', 'AMOUNT', '3.00');
  check('3.00', 'AMOUNT', '3.00');
  check('3.009', 'AMOUNT', '3.009');
  check('3.9900', 'AMOUNT', '3.99');
  check('3.9990', 'AMOUNT', '3.999');
  check('0', 'AMOUNT', '0.00');
  check(0, 'AMOUNT', '0.00');
  check(3, 'AMOUNT', '3.00');
  check(3.009, 'AMOUNT', '3.009');

  // Test Mock Object (simulating Excel CellValue)
  check(MockObject(), 'AMOUNT', '3.00');

  print('--- Testing Standard Columns ---');
  check('3', 'OTHER_COLUMN', '3.00');
  // Standard matches toStringAsFixed(2), so 3.009 -> 3.01
  check('3.009', 'OTHER_COLUMN', '3.01');
  check(
    0,
    'TOTAL DEBIT (footer logic separates this, but checking function behavior)',
    '0.00',
  );

  print('--- Done ---');
}
