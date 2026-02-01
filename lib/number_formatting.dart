
/// Formats a numeric value based on the column name.
///
/// General rule: 2 decimal places fixed (0.00).
/// Specific rule for 'CBM/KG RATE' (and potentially others):
/// - Minimum 2 decimal places.
/// - Remove trailing zeros if more than 2 decimal places.
/// - Examples:
///   - 0.99900 -> 0.999
///   - 0.9900 -> 0.99
///   - 0.999900 -> 0.9999
///   - 0.900 -> 0.90
String formatNumber(dynamic value, String columnName) {
  if (value == null) return '-';
  if (value is String && value == '-') return '-';

  double? numValue;
  if (value is num) {
    numValue = value.toDouble();
  } else {
    numValue = double.tryParse(value.toString().trim());
  }

  if (numValue == null) return value.toString();
  if (numValue == 0) return '0.00'; // Or '-' if zero should be hidden, but requirement says 0.00 usually.

  // Check if this column needs variable precision
  // The user mentioned "CBM/KG RATE". We can include others if they match the "RATE" pattern
  // or if explicitly requested. For now, strictly following "CBM/KG RATE".
  // Note: The user provided list: ['AMOUNT', 'RATE', 'CBM/KG', 'CBM/KG RATE', 'T.RATE', 'GST', 'OTHER EXPENSES', 'TOTAL DEBIT', 'CREDIT']
  // It seems 'RATE' might also benefit from high precision if it's a currency rate, but usually 'RATE' in standard context is 2 decimals.
  // The user explicitly gave examples for "CBM/KG RATE". I will apply it to that specific column.
  
  final bool isVariablePrecision = ['AMOUNT', 'RATE', 'CBM/KG', 'CBM/KG RATE', 'T.RATE', 'GST', 'OTHER EXPENSES', 'CREDIT'].contains(columnName.toUpperCase());

  if (isVariablePrecision) {
    final String basic = numValue.toString();
    // If it's something like 10.0, we want 10.00
    // If it's 0.99900, we want 0.999
    
    // Simplest way: Convert to string, check decimal places.
    // If decimals < 2, pad to 2.
    // If decimals > 2, trim trailing zeros.
    
    if (!basic.contains('.')) {
      return '$basic.00';
    }

    final List<String> parts = basic.split('.');
    final String integerPart = parts[0];
    final String decimalPart = parts[1];

    if (decimalPart.length < 2) {
      return '$integerPart.${decimalPart.padRight(2, '0')}';
    }

    // Remove trailing zeros, but ensure at least 2 length
    String trimmedDecimal = decimalPart;
    while (trimmedDecimal.length > 2 && trimmedDecimal.endsWith('0')) {
      trimmedDecimal = trimmedDecimal.substring(0, trimmedDecimal.length - 1);
    }
    
    return '$integerPart.$trimmedDecimal';
  } else {
    return numValue.toStringAsFixed(2);
  }
}
