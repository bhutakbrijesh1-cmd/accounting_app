import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:digital_accounts/utils/excel_color_parser.dart';

// Synthetic logic for Mocks to satisfy the legacy fallback path in ExcelColorParser
class MockStyle {
  final MockFill? fill;
  MockStyle({this.fill});
}

class MockFill {
  final String? type;
  final dynamic patternType;
  final MockColor?
  backgroundColor; // We now prioritize backgroundColor in parser fallback
  MockFill({this.type, this.patternType, this.backgroundColor});
}

class MockColor {
  final String? hexCode;
  MockColor({this.hexCode});

  String getHexString() => hexCode ?? '';
}

class MockCell {
  final MockStyle? style;
  MockCell({this.style});
}

void main() {
  group('ExcelColorParser (Universal Spec v11.0)', () {
    test('Rule A: patternType == none returns transparent', () {
      final cell = MockCell(
        style: MockStyle(fill: MockFill(patternType: 'none')),
      );
      expect(ExcelColorParser.parseCellColor(cell), Colors.transparent);
    });

    test('Rule B: Standard Hex #RRGGBB normalization', () {
      final cell = MockCell(
        style: MockStyle(
          fill: MockFill(backgroundColor: MockColor(hexCode: '#336699')),
        ),
      );
      // Spec v11.0 forces alpha to 0xFF
      expect(ExcelColorParser.parseCellColor(cell), const Color(0xFF336699));
    });

    test('Rule B: ARGB Hex normalization (Force Alpha 0xFF)', () {
      final cell = MockCell(
        style: MockStyle(
          fill: MockFill(backgroundColor: MockColor(hexCode: '80336699')),
        ),
      );
      // Spec v11.0 forces alpha to 0xFF even if 0x80 was provided
      expect(ExcelColorParser.parseCellColor(cell), const Color(0xFF336699));
    });

    test('Rule E: Final safety default to transparent', () {
      final cell = MockCell(
        style: MockStyle(fill: MockFill(backgroundColor: MockColor())),
      );
      expect(ExcelColorParser.parseCellColor(cell), Colors.transparent);
    });

    test('Missing style/fill returns transparent', () {
      expect(ExcelColorParser.parseCellColor(null), Colors.transparent);
      expect(ExcelColorParser.parseCellColor(MockCell()), Colors.transparent);
    });

    test('Short Hex Expansion #F00 -> #FF0000', () {
      // Legacy fallback passes hex cleanly
      final cell = MockCell(
        style: MockStyle(
          fill: MockFill(backgroundColor: MockColor(hexCode: '#F00')),
        ),
      );
      expect(ExcelColorParser.parseCellColor(cell), const Color(0xFFFF0000));
    });
  });
}
