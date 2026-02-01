
import 'dart:ui';

class AdvancedColorParser {
  /// Dummy implementation to satisfy build requirements.
  /// Falls back to ExcelColorParser in the calling code.
  static Map<String, int> parse(List<int> bytes) {
    // Returning empty map triggers fallback to standard parser in excel_import_page.dart
    return {};
  }
}
