import 'package:flutter/material.dart';
import 'package:excel/excel.dart';

/// UNIVERSAL Excel color parsing module (SPEC v11.0)
/// Resolves background colors deterministically across all Excel representations.
class ExcelColorParser {
  /// Primary implementation for Flutter.
  static Color parseCellColor(dynamic cell) {
    if (cell == null) return Colors.transparent;
    
    // Type check for Data (from excel package)
    if (cell is! Data) {
       // Graceful fallback if passed a non-Data object (e.g. testing mock)
       try {
         // Attempt legacy property access for mocks/old code if strictly needed, 
         // but for this task we assume 'excel' package objects.
         // If generic dynamic, check for style property (MockCell)
         dynamic style = (cell as dynamic).style; 
         if (style != null) {
            // Check for mock fill
             try {
                if (style.fill?.patternType == 'none') return Colors.transparent;
                var hex = style.fill?.backgroundColor?.getHexString();
                if (hex != null) return _parseHex(hex);
             } catch(_) {}
         }
       } catch (_) {}
       
       return Colors.transparent;
    }

    final Data data = cell;
    final CellStyle? style = data.cellStyle;

    if (style == null) return Colors.transparent;

    // In excel ^4.0.0, backgroundColor is directly on CellStyle
    // There is no exposed '.fill' property on CellStyle in this version.
    
    final ExcelColor excelColor = style.backgroundColor;
    
    // Get the hex string. ExcelColor handles 'none' and defaults.
    String hex = excelColor.colorHex;

    // Filter 'none'
    if (hex.toLowerCase() == 'none') {
      return Colors.transparent;
    }
    
    // Parse the hex
    // ExcelColor usually returns ARGB (e.g. FFFFFF00 for yellow)
    return _parseHex(hex);
  }

  static Color _parseHex(String hex) {
    if (hex.isEmpty) return Colors.transparent;
    
    String clean = hex.replaceAll('#', '').trim().toUpperCase();
    
    // Handle short codes? F00 -> FF0000
    if (clean.length == 3) {
      clean = clean.split('').map((c) => '$c$c').join('');
    }
    
    if (clean.length == 6) {
      clean = 'FF$clean'; // Add full opacity
    }
    
    if (clean.length == 8) {
      try {
        int val = int.parse(clean, radix: 16);
        
        // CORRECTION LOOPHOLE: 
        // Some Excel parsers return '00RRGGBB' for solid colors (ignoring alpha).
        // If Alpha is 00 but RGB is NOT 000000 (Black), we assume it's opaque.
        // We also allow actual transparent/black checks.
        
        if ((val & 0xFF000000) == 0) {
           // Alpha is 0. Check RGB.
           if ((val & 0x00FFFFFF) != 0) {
              // RGB is present, so force Alpha to FF
              val = val | 0xFF000000;
           }
        }
        
        // Special case: If value is 0 (Transparent/Black?) 
        // Excel often treats 00000000 as transparent if it was 'none', but we filtered 'none'.
        // If actual black (FF000000), return black.
        return Color(val);
      } catch (_) {
        return Colors.transparent;
      }
    }
    
    return Colors.transparent;
  }
}
