import 'package:flutter/material.dart';
import 'package:excel/excel.dart';

/// UNIVERSAL Excel color parsing module (SPEC v11.0)
/// Resolves background colors deterministically across all Excel representations.
class ExcelColorParser {
  /// Primary implementation for Flutter.
  static Color parseCellColor(dynamic cell) {
    if (cell == null) return Colors.transparent;

    // Attempt to extract style
    dynamic style;
    if (cell is Data) {
      style = cell.cellStyle;
    } else {
      try {
        // Support both .style and .cellStyle dynamic access
        style = (cell as dynamic).style ?? (cell as dynamic).cellStyle;
      } catch (_) {}
    }

    if (style == null) return Colors.transparent;

    // --- STRATEGY 1: Standard Background Color ---
    String hex = '';
    try {
      final dynamic bg = style.backgroundColor;
      if (bg is String) {
        hex = bg;
      } else if (bg != null) {
        hex = bg.colorHex ?? bg.hexCode ?? '';
      }
    } catch (_) {}

    // Legacy/Mock Fallback: check style.fill.backgroundColor
    if (hex.isEmpty) {
      try {
        final dynamic fill = style.fill;
        final dynamic fillBg = fill?.backgroundColor;
        if (fillBg is String) {
          hex = fillBg;
        } else if (fillBg != null) {
          hex = fillBg.hexCode ?? fillBg.colorHex ?? '';
        }
      } catch (_) {}
    }

    Color result = _parseHex(hex);

    // --- STRATEGY 2: Indexed Colors (Legacy/Compatibility) ---
    // If standard hex failed/transparent, check for indexed color
    if (result == Colors.transparent) {
      try {
        final dynamic bg = style.backgroundColor;
        // Check if 'indexed' property exists
        var idx = bg?.indexed;
        idx ??= style.fill?.backgroundColor?.indexed;
        if (idx is int && _indexedColors.containsKey(idx)) {
          result = _parseHex(_indexedColors[idx]!);
        }
      } catch (_) {}
    }

    // --- STRATEGY 3: Theme Colors (Standard Office Palette) ---
    // If Hex is missing, it might be a Theme Color (0-9)
    if (result == Colors.transparent) {
      try {
        final dynamic bg = (style as dynamic).backgroundColor;
        // Check for 'theme' property (dynamic) - often 'theme' or 'themeIndex'
        var themeIdx;
        try {
          themeIdx = bg?.theme?.index;
        } catch (_) {}
        if (themeIdx == null) {
          try {
            themeIdx = bg?.theme;
          } catch (_) {}
        }

        if (themeIdx is int && _themeColors.containsKey(themeIdx)) {
          result = _parseHex(_themeColors[themeIdx]!);
        }
      } catch (_) {}
    }

    // --- STRATEGY 4: Tinting ---
    if (result == Colors.transparent) {
      return Colors.transparent;
    }

    // Apply Tint (Shared logic)
    double? tint;
    try {
      // Check dynamic locations for tint
      final dynamic dynStyle = style;
      tint = dynStyle.backgroundColor?.tint?.toDouble();

      if (tint == null) {
        final dynamic bgColor = (style as dynamic).backgroundColor;
        if (bgColor != null) tint = bgColor.tint?.toDouble();
      }
    } catch (_) {}

    if (tint != null && tint != 0.0) {
      result = _applyTint(result, tint);
    }

    // Final validation
    if (result.a == 0.0) {
      return Colors.transparent;
    }

    // FORCE OPACITY & VISIBILITY (User Requirement: "1% to 100% detect")
    // 1. Force full alpha (opacity). If Excel had 1% transparency, we make it 100% visible.
    result = result.withValues(alpha: 1.0);

    // 2. Ensure it's not washed out (Too close to white)
    // If luminance is super high, darken slightly to verify detection
    if (_isNearWhite(result)) {
      // Darken by 5% to make it visible against white background
      result = _darken(result, 0.05);
    }

    return result;
  }

  static bool _isNearWhite(Color c) {
    // Luminance 0.0-1.0. White is 1.0.
    return c.computeLuminance() > 0.98;
  }

  static Color _darken(Color c, double amount) {
    final hsv = HSVColor.fromColor(c);
    // Decrease value (darken)
    final darker = hsv.withValue((hsv.value - amount).clamp(0.0, 1.0));
    return darker.toColor();
  }

  static Color _applyTint(Color color, double tint) {
    int r = (color.r * 255).round();
    int g = (color.g * 255).round();
    int b = (color.b * 255).round();
    final double a = color.a;

    // Excel tint algorithm
    // If tint < 0: Darken (Mix with Black)
    // If tint > 0: Lighten (Mix with White)

    if (tint < 0) {
      r = (r * (1.0 + tint)).round();
      g = (g * (1.0 + tint)).round();
      b = (b * (1.0 + tint)).round();
    } else {
      r = (r * (1.0 - tint) + (255 - 255 * (1.0 - tint))).round();
      g = (g * (1.0 - tint) + (255 - 255 * (1.0 - tint))).round();
      b = (b * (1.0 - tint) + (255 - 255 * (1.0 - tint))).round();
    }

    return Color.from(
      alpha: a,
      red: r.clamp(0, 255) / 255.0,
      green: g.clamp(0, 255) / 255.0,
      blue: b.clamp(0, 255) / 255.0,
    );
  }

  static Color _parseHex(String hex) {
    if (hex.isEmpty) return Colors.transparent;
    String clean = hex.replaceAll('#', '').trim().toUpperCase();
    if (clean.toLowerCase() == 'none') return Colors.transparent;

    if (clean.length == 3) {
      clean = clean.split('').map((c) => '$c$c').join('');
    }
    if (clean.length == 6) {
      clean = 'FF$clean'; // Add opacity
    }
    if (clean.length == 8) {
      try {
        int val = int.parse(clean, radix: 16);
        if ((val & 0xFF000000) == 0 && (val & 0x00FFFFFF) != 0) {
          val = val | 0xFF000000;
        }
        return Color(val);
      } catch (e) {
        return Colors.transparent;
      }
    }
    return Colors.transparent;
  }

  // Standard Office Theme Palette (approximate)
  // Maps Theme Index (0-9) to Hex
  static const Map<int, String> _themeColors = {
    0: 'FFFFFF', // Light 1 (White)
    1: '000000', // Dark 1 (Black)
    2: 'E7E6E6', // Light 2 (Lt Grey)
    3: '44546A', // Dark 2 (Dk Blue/Grey)
    4: '5B9BD5', // Accent 1 (Blue)
    5: 'ED7D31', // Accent 2 (Orange) - Common
    6: 'A5A5A5', // Accent 3 (Grey)
    7: 'FFC000', // Accent 4 (Gold) - Common
    8: '4472C4', // Accent 5 (Dk Blue)
    9: '70AD47', // Accent 6 (Green)
  };

  // Standard Excel Indexed Colors (0-63)
  static const Map<int, String> _indexedColors = {
    0: '000000',
    1: 'FFFFFF',
    2: 'FF0000',
    3: '00FF00',
    4: '0000FF',
    5: 'FFFF00',
    6: 'FF00FF',
    7: '00FFFF',
    8: '000000',
    9: 'FFFFFF',
    10: 'FF0000',
    11: '00FF00',
    12: '0000FF',
    13: 'FFFF00',
    14: 'FF00FF',
    15: '00FFFF',
    16: '800000',
    17: '008000',
    18: '000080',
    19: '808000',
    20: '800080',
    21: '008080',
    22: 'C0C0C0',
    23: '808080',
    24: '9999FF',
    25: '993366',
    26: 'FFFFCC',
    27: 'CCFFFF',
    28: '660066',
    29: 'FF8080',
    30: '0066CC',
    31: 'CCCCFF',
    32: '000080',
    33: 'FF00JP',
    34: 'FFFF00',
    35: '00FFFF',
    36: '800080',
    37: '800000',
    38: '008080',
    39: '0000FF',
    40: '00CCFF',
    41: 'CCFFFF',
    42: 'CCFFCC',
    43: 'FFFF99',
    44: '99CCFF',
    45: 'FF99CC',
    46: 'CC99FF',
    47: 'FFCC99',
    48: '3366FF',
    49: '33CCCC',
    50: '99CC00',
    51: 'FFCC00',
    52: 'FF9900',
    53: 'FF6600',
    54: '666699',
    55: '969696',
    56: '003366',
    57: '339966',
    58: '003300',
    59: '333300',
    60: '993300',
    61: '993366',
    62: '333399',
    63: '333333',
  };
}
