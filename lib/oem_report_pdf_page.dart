import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class OemPart {
  final String details;
  final String amount;
  final String rate;
  final String tRate;
  final String total;
  final String unit; // NEW: To store 'cbm' or 'kg/pcs/mtr'
  final bool isBold;
  final bool isGst;
  final bool isOtherExp;

  OemPart({
    this.details = '',
    this.amount = '',
    this.rate = '',
    this.tRate = '',
    this.total = '',
    this.unit = '',
    this.isBold = false,
    this.isGst = false,
    this.isOtherExp = false,
  });
}

class OemRow {
  final String date;
  final String details;
  final String ctns;
  final List<OemPart> parts;
  final bool isOpeningBalance;

  OemRow({
    required this.date,
    required this.details,
    this.ctns = '',
    this.parts = const [],
    this.isOpeningBalance = false,
  });

  // Legacy compatibility for G.Total calculation if needed, 
  // though we'll likely iterate through parts now.
  String get total => parts.isNotEmpty ? parts.first.total : '';
}

class OemReportData {
  final String reportDate;
  final List<OemRow> rows;

  OemReportData({
    required this.reportDate,
    required this.rows,
  });
}

class OemReportPdfPage extends StatefulWidget {
  final String partyName;
  final List<OemReportData> reports;

  const OemReportPdfPage({
    super.key,
    required this.partyName,
    required this.reports,
  });

  @override
  State<OemReportPdfPage> createState() => _OemReportPdfPageState();
}

class _OemReportPdfPageState extends State<OemReportPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4;

  Future<Uint8List> _buildPdf(PdfPageFormat format) async {
    final pdf = pw.Document();
    final font = pw.Font.helvetica();
    final boldFont = pw.Font.helveticaBold();

    // Calculate Grand Total - REMOVED (Replaced by per-report logic)


    final bool isA5 = format == PdfPageFormat.a5;

    // Scaling Factors
    final double margin = isA5 ? 15 : 30;
    final double titleSize = isA5 ? 22 : 30;
    final double subTitleSize = isA5 ? 16 : 22;
    final double smallLabelSize = isA5 ? 7 : 9;
    final double headerFontSize = isA5 ? 9 : 12;
    final double bodyFontSize = isA5 ? 8.5 : 11;
    final double unitFontSize = isA5 ? 6 : 7.5;
    final double footerLabelSize = isA5 ? 13 : 17;
    final double footerValueSize = isA5 ? 12 : 15;
    final double footerRowHeight = isA5 ? 20 : 25;
    final double rowMinHeight = isA5 ? 16.0 : 21.0;
    final double cellPadding = isA5 ? 1.0 : 2.0;

    for (var report in widget.reports) {
      double gTotal = 0;
      for (var row in report.rows) {
        for (var part in row.parts) {
          if (part.total.isNotEmpty) {
            gTotal += double.tryParse(part.total) ?? 0;
          }
        }
      }

      pdf.addPage(
        pw.MultiPage(
          pageTheme: pw.PageTheme(
            pageFormat: format,
            theme: pw.ThemeData.withFont(base: font, bold: boldFont),
            margin: pw.EdgeInsets.all(margin),
          ),
          header: (context) {
            return pw.Column(
              children: [
                if (context.pageNumber == 1 || widget.reports.length > 1) ...[
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('ORDER & ESTIMATE MEMO', style: pw.TextStyle(fontSize: smallLabelSize)),
                      pw.Text('Date: ${report.reportDate}', style: pw.TextStyle(fontSize: smallLabelSize)),
                    ],
                  ),
                  pw.SizedBox(height: isA5 ? 3 : 10),
                  pw.Center(
                    child: pw.Text(
                      widget.partyName.toUpperCase(),
                      style: pw.TextStyle(
                        fontSize: titleSize,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.red700,
                      ),
                    ),
                  ),
                  pw.Center(
                    child: pw.Text(
                      'ORDER & ESTIMATE MEMO',
                      style: pw.TextStyle(
                        fontSize: subTitleSize,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: isA5 ? 3 : 10),
                ] else ...[
                  // Condensed header for subsequent pages
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('${widget.partyName.toUpperCase()} - ORDER & ESTIMATE MEMO', style: pw.TextStyle(fontSize: isA5 ? 8 : 10, fontWeight: pw.FontWeight.bold)),
                      pw.Text('Date: ${report.reportDate}', style: pw.TextStyle(fontSize: smallLabelSize)),
                    ],
                  ),
                  pw.SizedBox(height: isA5 ? 2 : 5),
                ],
                // REPEATING TABLE HEADER
                pw.Table(
                  tableWidth: pw.TableWidth.max,
                  border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
                  columnWidths: {
                    0: const pw.FlexColumnWidth(1.2), // DATE
                    1: const pw.FlexColumnWidth(2.5), // DETAILS
                    2: const pw.FlexColumnWidth(1.1), // CTNS
                    3: const pw.FlexColumnWidth(1.5), // AMOUNT
                    4: const pw.FlexColumnWidth(1.2), // RATE
                    5: const pw.FlexColumnWidth(1.2), // T.RATE
                    6: const pw.FlexColumnWidth(1.8), // TOTAL
                  },
                  children: [
                    pw.TableRow(
                      children: [
                        'DATE', 'DETAILS', 'CTNS', 'AMOUNT', 'RATE', 'T.RATE', 'TOTAL'
                      ].asMap().entries.map((entry) {
                        final text = entry.value;
                        final isTotal = text == 'TOTAL';
                        return pw.Container(
                          padding: pw.EdgeInsets.symmetric(horizontal: 2, vertical: isA5 ? 2 : 4),
                          alignment: isTotal ? pw.Alignment.centerRight : pw.Alignment.center,
                          child: pw.Text(
                            text,
                            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: headerFontSize),
                            softWrap: false,
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ],
            );
          },
          footer: (context) {
            return pw.Container(
              margin: pw.EdgeInsets.only(top: isA5 ? 5 : 10),
              child: pw.Stack(
                children: [
                  if (context.pageNumber < context.pagesCount)
                    pw.Align(
                      alignment: pw.Alignment.center,
                      child: pw.Text(
                        'continue...',
                        style: pw.TextStyle(
                          fontSize: isA5 ? 8 : 10,
                          color: PdfColors.grey700,
                          fontStyle: pw.FontStyle.italic,
                        ),
                      ),
                    ),
                  pw.Align(
                    alignment: pw.Alignment.centerRight,
                    child: pw.Text(
                      'Page ${context.pageNumber} of ${context.pagesCount}',
                      style: pw.TextStyle(fontSize: isA5 ? 8 : 10, color: PdfColors.grey700),
                    ),
                  ),
                ],
              ),
            );
          },
          build: (context) => [
            pw.Table(
              tableWidth: pw.TableWidth.max,
              border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
              columnWidths: {
                0: const pw.FlexColumnWidth(1.2), // DATE
                1: const pw.FlexColumnWidth(2.5), // DETAILS
                2: const pw.FlexColumnWidth(1.1), // CTNS
                3: const pw.FlexColumnWidth(1.5), // AMOUNT
                4: const pw.FlexColumnWidth(1.2), // RATE
                5: const pw.FlexColumnWidth(1.2), // T.RATE
                6: const pw.FlexColumnWidth(1.8), // TOTAL
              },
              children: [
                // Data Rows
                ...report.rows.expand((row) {
                  // Split parts into Group A (non-GST) and then individual GST parts (which will be their own rows)
                  final List<OemPart> nonGstParts = row.parts.where((p) => !p.isGst).toList();
                  final List<OemPart> gstParts = row.parts.where((p) => p.isGst).toList();

                  final List<pw.TableRow> groupedRows = [];

                  // 1. Group A: Main Transaction Parts
                  if (nonGstParts.isNotEmpty) {
                    groupedRows.add(pw.TableRow(
                      verticalAlignment: pw.TableCellVerticalAlignment.full,
                      children: [
                        // DATE (Stacked sub-rows)
                        _multiLineCell(nonGstParts.asMap().entries.map((e) => e.key == 0 ? row.date : '"').toList(), align: pw.Alignment.center, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding),

                        // DETAILS (The "Smart Work" merged cell - perfectly centered vertically)
                        pw.Container(
                          alignment: pw.Alignment.center,
                          padding: pw.EdgeInsets.symmetric(horizontal: 4, vertical: isA5 ? 2 : 4),
                          child: _renderDetails(row.details, bodyFontSize, isA5: isA5),
                        ),

                        // CTNS (Stacked sub-rows)
                        _multiLineCell(nonGstParts.asMap().entries.map((e) => e.key == 0 ? row.ctns : '"').toList(), align: pw.Alignment.center, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding),
                        // NUMERIC COLUMNS
                        _multiLineCell(
                          nonGstParts.map((p) => p.amount).toList(),
                          units: nonGstParts.map((p) => p.unit).toList(),
                          align: pw.Alignment.center,
                          fontSize: bodyFontSize,
                          unitFontSize: unitFontSize,
                          minHeight: rowMinHeight,
                          cellPadding: cellPadding,
                        ),
                        _multiLineCell(nonGstParts.map((p) => p.rate).toList(), align: pw.Alignment.center, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding),
                        _multiLineCell(nonGstParts.map((p) => p.tRate).toList(), align: pw.Alignment.center, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding),
                        _multiLineCell(nonGstParts.map((p) => p.total).toList(), align: pw.Alignment.centerRight, isBold: true, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding),
                      ],
                    ));
                  }

                  // 2. GST Parts: Each gets its own row as per sample image
                  for (var gstPart in gstParts) {
                    groupedRows.add(pw.TableRow(
                      verticalAlignment: pw.TableCellVerticalAlignment.middle,
                      children: [
                        _tableCell('"', align: pw.Alignment.center, fontSize: bodyFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                        pw.Container(
                          alignment: pw.Alignment.center,
                          padding: pw.EdgeInsets.symmetric(horizontal: 2, vertical: cellPadding),
                          child: _renderDetails(gstPart.details, bodyFontSize, isA5: isA5),
                        ),
                        _tableCell('"', align: pw.Alignment.center, fontSize: bodyFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                        _tableCell(gstPart.amount, unit: gstPart.unit, align: pw.Alignment.center, fontSize: bodyFontSize, unitFontSize: unitFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                        _tableCell(gstPart.rate, align: pw.Alignment.center, fontSize: bodyFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                        _tableCell(gstPart.tRate, align: pw.Alignment.center, fontSize: bodyFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                        _tableCell(gstPart.total, align: pw.Alignment.centerRight, isBold: true, fontSize: bodyFontSize, minHeight: rowMinHeight, cellPadding: cellPadding, borderBottom: false),
                      ],
                    ));
                  }

                  return groupedRows;
                }).toList(),
              ],
            ),
            // Merged Grand Total Footer
            pw.Table(
              tableWidth: pw.TableWidth.max,
              border: pw.TableBorder(
                left: pw.BorderSide(color: PdfColors.black, width: 0.5),
                right: pw.BorderSide(color: PdfColors.black, width: 0.5),
                bottom: pw.BorderSide(color: PdfColors.black, width: 0.5),
                verticalInside: pw.BorderSide(color: PdfColors.black, width: 0.5),
              ),
              columnWidths: {
                0: const pw.FlexColumnWidth(8.7), //DATE + DETAILS + CTNS + AMOUNT + RATE + T.RATE (1.2+2.5+1.1+1.5+1.2+1.2)
                1: const pw.FlexColumnWidth(1.8), // TOTAL
              },
              children: [
                pw.TableRow(
                  verticalAlignment: pw.TableCellVerticalAlignment.middle,
                  children: [
                    pw.Container(
                      height: footerRowHeight,
                      alignment: pw.Alignment.center,
                      child: pw.Text(
                        'CLOSING BALANCE',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: footerLabelSize, color: PdfColors.red700)
                      ),
                    ),
                    pw.Container(
                      height: footerRowHeight,
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4),
                      alignment: pw.Alignment.centerRight,
                      child: pw.FittedBox(
                        fit: pw.BoxFit.scaleDown,
                        child: pw.Text(
                          gTotal.toStringAsFixed(2),
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: footerValueSize,
                            color: gTotal < 0 ? PdfColors.red : PdfColors.black,
                          ),
                          softWrap: false,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
    } // End Loop

    return pdf.save();
  }

  pw.Widget _multiPartCell(List<String> values, {required pw.Alignment align, bool isBold = false}) {
    return pw.Container(
      child: pw.Column(
        children: values.asMap().entries.map((entry) {
          final index = entry.key;
          final value = entry.value;
          final content = pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
            textAlign: align == pw.Alignment.centerRight ? pw.TextAlign.right : (align == pw.Alignment.center ? pw.TextAlign.center : pw.TextAlign.left),
          );

          return pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(4),
            decoration: index > 0 ? const pw.BoxDecoration(
              border: pw.Border(top: pw.BorderSide(color: PdfColors.black, width: 0.5)),
            ) : null,
            child: value.isEmpty 
              ? content 
              : pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: align,
                  child: content,
                ),
          );
        }).toList(),
      ),
    );
  }

  pw.Widget _multiLineCell(List<String> values, {
    List<String>? units, 
    pw.Alignment align = pw.Alignment.center, 
    bool isBold = false, 
    double fontSize = 11, 
    double unitFontSize = 7.5,
    double minHeight = 21.0,
    double cellPadding = 2.0,
  }) {
    return pw.Table(
      children: values.asMap().entries.map((entry) {
        final index = entry.key;
        final value = entry.value;
        final unit = (units != null && index < units.length) ? units[index] : '';
        final isLast = index == values.length - 1;
        
        return pw.TableRow(
          children: [
            _tableCell(
              value,
              unit: unit,
              align: align,
              isBold: isBold,
              fontSize: fontSize,
              unitFontSize: unitFontSize,
              minHeight: minHeight,
              cellPadding: cellPadding,
              borderBottom: !isLast, // Only internal lines
            ),
          ],
        );
      }).toList(),
    );
  }

  pw.Widget _renderDetails(String text, double fontSize, {required bool isA5}) {
    if (text.isEmpty) return pw.SizedBox();

    // Extract content inside [square brackets]
    final bracketRegex = RegExp(r'\[(.*?)\]');
    final matches = bracketRegex.allMatches(text);
    
    String mainText = text;
    final List<String> subtitles = [];

    for (final match in matches) {
      final fullMatch = match.group(0)!;
      subtitles.add(fullMatch); // Keep brackets
      mainText = mainText.replaceFirst(fullMatch, '');
    }

    // Clean up extra spaces
    mainText = mainText.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (mainText.isEmpty && subtitles.isNotEmpty) {
      // If ONLY brackets were provided, use the first one as main text to avoid empty space
      mainText = subtitles.removeAt(0);
    }

    return pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        if (mainText.isNotEmpty)
          pw.Text(
            _customWrap(mainText, isA5: isA5),
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: fontSize),
            textAlign: pw.TextAlign.center,
          ),
        ...subtitles.map((sub) => pw.Text(
          sub,
          style: pw.TextStyle(
            fontWeight: pw.FontWeight.normal, 
            fontSize: fontSize * 0.85, 
            color: PdfColors.black,
          ),
          textAlign: pw.TextAlign.center,
        )),
      ],
    );
  }

  pw.Widget _tableCell(String text, {
    String unit = '',
    pw.Alignment align = pw.Alignment.center, 
    bool isBold = false, 
    bool wrap = false, 
    double fontSize = 13,
    double unitFontSize = 7.5,
    double minHeight = 21.0,
    double cellPadding = 2.0,
    bool borderBottom = true,
  }) {
    final bool isNegative = text.startsWith('-');
    final mainText = pw.Text(
      text,
      style: pw.TextStyle(
        fontSize: fontSize,
        fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: isNegative ? PdfColors.red : PdfColors.black,
      ),
      softWrap: wrap,
      textAlign: align == pw.Alignment.center 
          ? pw.TextAlign.center 
          : (align == pw.Alignment.centerRight ? pw.TextAlign.right : pw.TextAlign.left),
    );

    pw.Widget content;
    if (unit.isNotEmpty) {
      // Split 'kg/pcs/mtr' into two lines for a more compact and 'smart' look
      final List<String> unitLines = unit == 'kg/pcs/mtr' ? ['kg/pc', 'mtr'] : [unit];

      content = pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Container(
            padding: const pw.EdgeInsets.only(right: 5),
            child: mainText,
          ),
          pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: unitLines.map((line) => pw.Text(
              line,
              style: pw.TextStyle(
                fontSize: unitFontSize,
                color: PdfColors.black,
                fontWeight: pw.FontWeight.normal,
              ),
            )).toList(),
          ),
        ],
      );
    } else {
      content = mainText;
    }

    return pw.Container(
      width: double.infinity,
      constraints: pw.BoxConstraints(minHeight: minHeight), 
      padding: pw.EdgeInsets.symmetric(horizontal: 2, vertical: cellPadding),
      alignment: align,
      decoration: borderBottom ? const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: PdfColors.black, width: 0.5)),
      ) : null,
      child: (wrap || text.isEmpty)
        ? content
        : pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            alignment: align,
            child: content,
          ),
    );
  }

  String _customWrap(String text, {bool isA5 = false}) {
    if (text.isEmpty) return '';
    final int limit = isA5 ? 10 : 15;
    final List<String> words = text.split(' ');
    String result = '';
    String currentLine = '';
    
    for (int i = 0; i < words.length; i++) {
      if (currentLine.isEmpty) {
        currentLine = words[i];
      } else {
        currentLine += ' ${words[i]}';
      }
      
      if (currentLine.length > limit && i < words.length - 1) {
        result += '$currentLine\n';
        currentLine = '';
      }
    }
    result += currentLine;
    return result;
  }

  String _wrapDetails(String text) {
    if (text.length <= 25) return text;
    final List<String> words = text.split(' ');
    String wrapped = '';
    String line = '';
    for (String word in words) {
      if ((line + word).length > 25) {
        wrapped += '$line\n';
        line = '$word ';
      } else {
        line += '$word ';
      }
    }
    wrapped += line.trim();
    return wrapped;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('OEM REPORT'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) async {
              if (value == 'share') {
                final pdfBytes = await _buildPdf(_currentFormat);
                await Printing.sharePdf(bytes: pdfBytes, filename: 'OEM_Report.pdf');
              } else if (value == 'print') {
                final pdfBytes = await _buildPdf(_currentFormat);
                await Printing.layoutPdf(onLayout: (format) async => pdfBytes);
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'share',
                child: Row(
                  children: [
                    Icon(Icons.share, color: Colors.black54),
                    SizedBox(width: 12),
                    Text('Share PDF'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'print',
                child: Row(
                  children: [
                    Icon(Icons.print, color: Colors.black54),
                    SizedBox(width: 12),
                    Text('Print PDF'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: PdfPreview(
        build: (format) => _buildPdf(format),
        allowPrinting: false,
        allowSharing: false,
        initialPageFormat: PdfPageFormat.a4,
        onPageFormatChanged: (format) {
          setState(() {
            _currentFormat = format;
          });
        },
        pageFormats: const {
          'A4': PdfPageFormat.a4,
          'A5': PdfPageFormat.a5,
        },
      ),
    );
  }
}
