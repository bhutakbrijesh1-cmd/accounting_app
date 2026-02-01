
import 'dart:io';
import 'package:excel/excel.dart' as excel_lib;

Map<String, dynamic> parseExcelLogic(List<int> bytes) {
  print('TESTING_PARSER_LOGIC');
  try {
    final excel = excel_lib.Excel.decodeBytes(bytes);
    if (excel.tables.isEmpty) {
      return {'error': 'No tables'};
    }

    final sheet = excel.tables[excel.tables.keys.first]!;
    if (sheet.rows.isEmpty) {
      return {'error': 'Empty sheet'};
    }

    final headers = sheet.rows.first.map((cell) {
      final value = cell?.value;
      if (value == null) return '';
      return value.toString().trim().toUpperCase();
    }).toList();

    print('Headers: $headers');
    
    final List<Map<String, dynamic>> rows = [];
    for (var i = 1; i < sheet.maxRows; i++) {
        if (i >= sheet.rows.length) break;
        final row = sheet.rows[i];
        if (row.isEmpty) continue;
        
        final Map<String, dynamic> rowData = {};
        for (var j = 0; j < headers.length; j++) {
           if (j < row.length) {
              rowData[headers[j]] = row[j]?.value;
           }
        }
        rows.add(rowData);
    }
    return {'headers': headers, 'rows': rows};
  } catch (e, stack) {
    print('Error: $e');
    print(stack);
    return {'error': e.toString()};
  }
}

void main() async {
  final file = File('test_colors_full.xlsx');
  if (!file.existsSync()) {
    print('File not found. Run generate_test_excel.dart first.');
    return;
  }
  
  final bytes = await file.readAsBytes();
  final result = parseExcelLogic(bytes);
  
  if (result.containsKey('error')) {
    print('FAILED: ${result['error']}');
  } else {
    print('SUCCESS: Parsed ${result['rows'].length} rows');
  }
}
