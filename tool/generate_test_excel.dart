import 'dart:io';
import 'package:excel/excel.dart';

void main() {
  final excel = Excel.createExcel();

  // Remove default sheet
  if (excel.tables.keys.isNotEmpty) {
    excel.delete(excel.tables.keys.first);
  }

  final Sheet sheet = excel['Sheet1'];

  // --- Headers ---
  // Matches _standardColumns in excel_import_page.dart
  final List<String> headers = [
    'PARTY NAME',
    'DATE',
    'DETAILS',
    'CTNS',
    'AMOUNT',
    'RATE',
    'CBM/KG',
    'CBM/KG RATE',
    'T.RATE',
    'INVOICE NO.',
    'GST',
    'OTHER EXPENSES',
    'TOTAL DEBIT',
    'CREDIT',
  ];

  for (int i = 0; i < headers.length; i++) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0),
    );
    cell.value = TextCellValue(headers[i]);
    cell.cellStyle = CellStyle(
      bold: true,
      horizontalAlign: HorizontalAlign.Center,
    );
  }

  // --- Data Rows with Colors ---

  // Row 1: Standard Red (FFFF0000)
  _addRow(
    sheet,
    1,
    '2023-10-01',
    'Test Red',
    100,
    ExcelColor.fromHexString('#FFFF0000'),
    headers,
  );

  // Row 2: Standard Green (FF00FF00)
  _addRow(
    sheet,
    2,
    '2023-10-02',
    'Test Green',
    200,
    ExcelColor.fromHexString('#FF00FF00'),
    headers,
  );

  // Row 3: Blue (FF0000FF)
  _addRow(
    sheet,
    3,
    '2023-10-03',
    'Test Blue',
    300,
    ExcelColor.fromHexString('#FF0000FF'),
    headers,
  );

  // Row 4: Yellow (FFFFFF00)
  _addRow(
    sheet,
    4,
    '2023-10-04',
    'Test Yellow',
    400,
    ExcelColor.fromHexString('#FFFFFF00'),
    headers,
  );

  // Row 5: Orange (FFFFA500)
  _addRow(
    sheet,
    5,
    '2023-10-05',
    'Test Orange',
    500,
    ExcelColor.fromHexString('#FFFFA500'),
    headers,
  );

  // Row 6: Translucent Red (80FF0000)
  _addRow(
    sheet,
    6,
    '2023-10-06',
    'Translucent Red',
    600,
    ExcelColor.fromHexString('#80FF0000'),
    headers,
  );

  // Row 7: RGB Short Code (F00 -> FF0000)
  _addRow(
    sheet,
    7,
    '2023-10-07',
    'Short RGB #F00',
    700,
    ExcelColor.fromHexString('#F00'),
    headers,
  );

  // Save
  final fileBytes = excel.save();
  final file = File('test_colors_full.xlsx'); // New filename

  if (fileBytes != null) {
    file
      ..createSync(recursive: true)
      ..writeAsBytesSync(fileBytes);
    print('Created ${file.absolute.path}');
  }
}

void _addRow(
  Sheet sheet,
  int rowIndex,
  String date,
  String details,
  int amount,
  ExcelColor? color,
  List<String> headers,
) {
  // Mapping data to columns
  final Map<String, dynamic> rowData = {
    'PARTY NAME': 'Test Party',
    'DATE': date,
    'DETAILS': details,
    'CTNS': '1',
    'AMOUNT': amount,
    'RATE': '0',
    'CBM/KG': '0',
    'CBM/KG RATE': '0',
    'T.RATE': '0',
    'INVOICE NO.': 'INV-$rowIndex',
    'GST': '0',
    'OTHER EXPENSES': '0',
    'TOTAL DEBIT': amount,
    'CREDIT': 0,
  };

  for (int i = 0; i < headers.length; i++) {
    final String header = headers[i];
    final val = rowData[header];
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: i, rowIndex: rowIndex),
    );

    if (val is int) {
      cell.value = IntCellValue(val);
    } else if (val is double)
      cell.value = DoubleCellValue(val);
    else
      cell.value = TextCellValue(val.toString());

    // Apply color only to DETAILS column for testing
    if (header == 'DETAILS' && color != null) {
      cell.cellStyle = CellStyle(
        backgroundColorHex: color,
        fontFamily: getFontFamily(FontFamily.Arial),
      );
    }
  }
}
