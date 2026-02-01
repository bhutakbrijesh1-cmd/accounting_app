import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import 'dart:convert';
import 'dart:typed_data';

class AdvancedColorParser {
  /// Parses the raw bytes of an XLSX file to extract cell background colors.
  /// Returns a map of Cell Address (e.g., "A1") -> Color Value (ARGB Int).
  static Map<String, int> parse(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);

      // 1. Locate Styles, Sheet, and Theme
      ArchiveFile? stylesFile = _findFile(archive, 'xl/styles.xml');
      ArchiveFile? sheetFile = _findFile(archive, 'xl/worksheets/sheet1.xml');
      ArchiveFile? themeFile = _findFile(archive, 'xl/theme/theme1.xml');
      
      // Fallback for Sheet
      if (sheetFile == null) {
         for (var f in archive.files) {
             if (f.name.startsWith('xl/worksheets/sheet') && f.name.endsWith('.xml')) {
                 sheetFile = f;
                 break;
             }
         }
      }

      if (stylesFile == null || sheetFile == null) {
        print('ADVANCED_PARSER: Missing styles or sheet XML.');
        return {};
      }

      // 2. Parse Theme (Optional but recommended)
      List<int> themeColors = []; // ARGB ints
      if (themeFile != null) {
         try {
           final themeXml = XmlDocument.parse(utf8.decode(themeFile.content as List<int>));
           themeColors = _parseThemeColors(themeXml);
         } catch (e) {
           print('THEME_PARSE_ERROR: $e');
         }
      }
      
      // Defaults if theme fail (Standard Office 2007+)
      if (themeColors.isEmpty) {
        themeColors = [
           0xFFFFFFFF, // 0: lt1
           0xFF000000, // 1: dk1
           0xFFEEECE1, // 2: lt2 (approx)
           0xFF1F497D, // 3: dk2 (approx)
           0xFF4F81BD, // 4: accent1
           0xFFC0504D, // 5: accent2
           0xFF9BBB59, // 6: accent3
           0xFF8064A2, // 7: accent4
           0xFF4BACC6, // 8: accent5
           0xFFF79646, // 9: accent6
        ];
      }

      // 3. Parse Styles
      final stylesXml = XmlDocument.parse(utf8.decode(stylesFile.content as List<int>));
      final fills = _parseFills(stylesXml, themeColors);
      final cellXfs = _parseCellXfs(stylesXml);
      
      print('ADVANCED_PARSER: Found ${fills.length} fills and ${cellXfs.length} Xfs.');

      // 4. Parse Sheet
      final sheetXml = XmlDocument.parse(utf8.decode(sheetFile.content as List<int>));
      final result = <String, int>{};

      final sheetData = sheetXml.findAllElements('sheetData').firstOrNull;
      if (sheetData == null) return {};

      // Used "r" attribute for row index optimization? No, just iterate.
      for (var row in sheetData.findAllElements('row')) {
        for (var c in row.findAllElements('c')) {
           final ref = c.getAttribute('r'); // e.g. "A1"
           final sIndexStr = c.getAttribute('s'); // Style Index
           
           if (ref != null && sIndexStr != null) {
              final sIndex = int.tryParse(sIndexStr);
              if (sIndex != null && sIndex < cellXfs.length) {
                 final fillId = cellXfs[sIndex];
                 if (fillId < fills.length) {
                    final color = fills[fillId];
                    if (color != null) {
                       result[ref] = color;
                    }
                 }
              }
           }
        }
      }
      
      print('ADVANCED_PARSER: Successfully mapped ${result.length} colored cells.');
      return result;

    } catch (e) {
      print('ADVANCED_PARSER_ERROR: $e');
      return {};
    }
  }

  static ArchiveFile? _findFile(Archive archive, String path) {
    try {
      return archive.findFile(path);
    } catch (_) {
       for(final f in archive.files) {
          if (f.name == path) return f;
       }
       return null;
    }
  }
  
  static List<int> _parseThemeColors(XmlDocument doc) {
     final colors = <int>[];
     // a:clrScheme -> a:dk1, a:lt1, a:dk2, a:lt2, a:accent1...6, a:hlink, a:folHlink
     // The order is FIXED in standard.
     
     final clrScheme = doc.findAllElements('a:clrScheme').firstOrNull; // Namespaces usually 'a'
     if (clrScheme == null) return [];
     
     // Helper to extract hex from sysClr or srgbClr
     int getColor(XmlElement parent) {
        final srgbClr = parent.findElements('a:srgbClr').firstOrNull;
        if (srgbClr != null) {
           return _hexToInt(srgbClr.getAttribute('val') ?? '000000') ?? 0xFF000000;
        }
        final sysClr = parent.findElements('a:sysClr').firstOrNull;
        if (sysClr != null) {
           final lastClr = sysClr.getAttribute('lastClr');
           if (lastClr != null) return _hexToInt(lastClr) ?? 0xFFFFFFFF;
           
           final val = sysClr.getAttribute('val');
           if (val == 'windowText') return 0xFF000000;
           if (val == 'window') return 0xFFFFFFFF;
        }
        return 0xFF000000; // Fallback
     }
     
     // Order matters: dk1, lt1, dk2, lt2, accent1-6, hlink, folHlink
     final mapping = [
       'a:dk1', 'a:lt1', 'a:dk2', 'a:lt2', 
       'a:accent1', 'a:accent2', 'a:accent3', 'a:accent4', 'a:accent5', 'a:accent6'
     ];
     
     for (var tag in mapping) {
        final node = clrScheme.findElements(tag).firstOrNull;
        if (node != null) {
           colors.add(getColor(node));
        } else {
           colors.add(0xFF000000);
        }
     }
     
     return colors;
  }

  static List<int?> _parseFills(XmlDocument doc, List<int> themeColors) {
    final fills = <int?>[];
    final fillsNode = doc.findAllElements('fills').firstOrNull;
    if (fillsNode == null) return [];

    for (var fill in fillsNode.findAllElements('fill')) {
       int? colorInt;
       final patternFill = fill.findElements('patternFill').firstOrNull;
       if (patternFill != null) {
          final fgColor = patternFill.findElements('fgColor').firstOrNull;
          if (fgColor != null) {
             // 1. Check RGB
             final rgb = fgColor.getAttribute('rgb');
             if (rgb != null) {
                colorInt = _hexToInt(rgb);
             } else {
                // 2. Check Theme
                final themeStr = fgColor.getAttribute('theme');
                if (themeStr != null) {
                   final themeIdx = int.tryParse(themeStr) ?? 0;
                   if (themeIdx < themeColors.length) {
                      colorInt = themeColors[themeIdx];
                      
                      // 3. Check Tint
                      final tintStr = fgColor.getAttribute('tint');
                      if (tintStr != null) {
                         final tint = double.tryParse(tintStr) ?? 0.0;
                         colorInt = _applyTint(colorInt!, tint);
                      }
                   }
                }
             }
          }
       }
       fills.add(colorInt);
    }
    return fills;
  }
  
  static int _applyTint(int color, double tint) {
      if (tint == 0) return color;
      
      final a = (color >> 24) & 0xFF;
      var r = (color >> 16) & 0xFF;
      var g = (color >> 8) & 0xFF;
      var b = color & 0xFF;
      
      if (tint > 0) {
         // Lighten (mix with white)
         // New = Old * (1-tint) + 255 * tint
         r = (r * (1 - tint) + 255 * tint).round();
         g = (g * (1 - tint) + 255 * tint).round();
         b = (b * (1 - tint) + 255 * tint).round();
      } else {
         // Darken (mix with black) -> Linear Shade
         // New = Old * (1+tint)
         // Note: tint is negative e.g. -0.25
         // So factor is 0.75
         final factor = 1 + tint;
         r = (r * factor).round();
         g = (g * factor).round();
         b = (b * factor).round();
      }
      
      return (a << 24) | (r << 16) | (g << 8) | b;
  }
  
  static List<int> _parseCellXfs(XmlDocument doc) {
    final xfs = <int>[];
    final cellXfsNode = doc.findAllElements('cellXfs').firstOrNull;
    if (cellXfsNode == null) return [];

    for (var xf in cellXfsNode.findAllElements('xf')) {
       final fillId = int.tryParse(xf.getAttribute('fillId') ?? '0') ?? 0;
       xfs.add(fillId);
    }
    return xfs;
  }

  static int? _hexToInt(String hex) {
     String clean = hex.trim();
     if (clean.length == 8) {
       try { return int.parse(clean, radix: 16); } catch (_) {}
     } else if (clean.length == 6) {
       try { return int.parse('FF$clean', radix: 16); } catch (_) {}
     }
     return null;
  }
}
