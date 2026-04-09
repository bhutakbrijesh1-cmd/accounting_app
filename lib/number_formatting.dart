/// Global helper function for formatting amounts to exactly 2 decimal places.
/// This ensures a professional ledger appearance across the entire app.
///
/// Rules:
/// - All amounts display with exactly 2 decimals (e.g., 500.00, 2510.47)
/// - Null values display as '0.00'
/// - Handles both numeric types and string representations
///
/// Examples:
///   - 500 -> '500.00'
///   - 2510.47 -> '2510.47'
///   - 184.3855 -> '184.39' (rounded for display, full precision stored in DB)
///   - null -> '0.00'
String formatAmountDisplay(dynamic value) {
  if (value == null) return '0.00';

  double? numValue;
  if (value is num) {
    numValue = value.toDouble();
  } else if (value is String) {
    numValue = double.tryParse(value.trim());
  }

  return (numValue ?? 0.0).toStringAsFixed(2);
}

/// Legacy function maintained for backward compatibility.
/// For new code, use formatAmountDisplay() instead.
///
/// Formats a numeric value based on the column name.
/// Now simplified to always return 2 decimal places for consistency.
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

  // ARCHITECTURE RULE: Dynamic Decimal Logic for specific columns
  final List<String> dynamicCols = [
    'Rate',
    'T.Rate',
    'CBM/KG',
    'CBM Rate',
    'CBM/KG Rate',
    'Rate (CBM)',
  ];
  final upCol = columnName.toUpperCase();

  if (dynamicCols.any((c) => c.toUpperCase() == upCol)) {
    // Use the logic: min 2 digits, show 3rd if it's > 0
    final String fixed3 = numValue.toStringAsFixed(3);
    if (fixed3.endsWith('0')) {
      return numValue.toStringAsFixed(2);
    } else {
      return fixed3;
    }
  }

  // Professional Ledger standard: Always return 2 decimal places
  return numValue.toStringAsFixed(2);
}
