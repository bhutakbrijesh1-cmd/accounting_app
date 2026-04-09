class TypeUtils {
  static int tI(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static double tD(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0.0;
    return 0.0;
  }

  /// Rules for Rates and CBM/KG:
  /// - Min 2 decimals always (5 -> 5.00)
  /// - If 3rd decimal exists and is > 0 show it (0.025 -> 0.025)
  /// - If 3rd decimal is 0 show 2 (0.020 -> 0.02)
  static String formatDynamicRate(double value) {
    final String fixed3 = value.toStringAsFixed(3);
    if (fixed3.endsWith('0')) {
      return value.toStringAsFixed(2);
    } else {
      return fixed3;
    }
  }

  /// Shorthand for formatDynamicRate
  static String fDR(dynamic v) => formatDynamicRate(tD(v));
}
