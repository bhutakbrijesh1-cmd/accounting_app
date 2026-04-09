import 'dart:io';
import 'package:digital_accounts/utils/advanced_excel_parser.dart';

void main() async {
  final file = File('test_colors_full.xlsx');
  if (!file.existsSync()) {
    print('File not found. Run generate_test_excel.dart first.');
    return;
  }

  print('Reading ${file.path}...');
  final bytes = await file.readAsBytes();

  print('Running AdvancedColorParser...');
  try {
    final result = AdvancedColorParser.parse(bytes);

    if (result.isEmpty) {
      print('FAILED: No colors detected.');
    } else {
      print('SUCCESS: Detected ${result.length} colored cells.');
      result.forEach((key, value) {
        print('$key: 0x${value.toRadixString(16).toUpperCase()}');
      });
    }
  } catch (e, st) {
    print('CRASH: $e');
    print(st);
  }
}
