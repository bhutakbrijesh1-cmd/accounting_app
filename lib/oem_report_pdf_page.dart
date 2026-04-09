import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';
import 'number_formatting.dart';

class OemPart {
  final String details;
  final String amount;
  final String rate;
  final String tRate;
  final String total;
  final String unit;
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

  Map<String, dynamic> toMap() {
    return {
      'details': details,
      'amount': amount,
      'rate': rate,
      'tRate': tRate,
      'total': total,
      'unit': unit,
      'isBold': isBold,
      'isGst': isGst,
      'isOtherExp': isOtherExp,
    };
  }

  factory OemPart.fromMap(Map<String, dynamic> map) {
    return OemPart(
      details: map['details'] ?? '',
      amount: map['amount'] ?? '',
      rate: map['rate'] ?? '',
      tRate: map['tRate'] ?? '',
      total: map['total'] ?? '',
      unit: map['unit'] ?? '',
      isBold: map['isBold'] ?? false,
      isGst: map['isGst'] ?? false,
      isOtherExp: map['isOtherExp'] ?? false,
    );
  }

  List<String> toPdfRow(String date, String details, String ctns) {
    return [date, details, ctns, amount, rate, tRate, total];
  }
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

  Map<String, dynamic> toMap() {
    return {
      'date': date,
      'details': details,
      'ctns': ctns,
      'parts': parts.map((x) => x.toMap()).toList(),
      'isOpeningBalance': isOpeningBalance,
    };
  }

  factory OemRow.fromMap(Map<String, dynamic> map) {
    return OemRow(
      date: map['date'] ?? '',
      details: map['details'] ?? '',
      ctns: map['ctns'] ?? '',
      parts: List<OemPart>.from(
        map['parts']?.map((x) => OemPart.fromMap(x)) ?? [],
      ),
      isOpeningBalance: map['isOpeningBalance'] ?? false,
    );
  }

  String get total => parts.isNotEmpty ? parts.first.total : '';
}

class OemReportData {
  final String reportDate;
  final List<OemRow> rows;

  OemReportData({required this.reportDate, required this.rows});

  Map<String, dynamic> toMap() {
    return {
      'reportDate': reportDate,
      'rows': rows.map((x) => x.toMap()).toList(),
    };
  }

  factory OemReportData.fromMap(Map<String, dynamic> map) {
    return OemReportData(
      reportDate: map['reportDate'] ?? '',
      rows: List<OemRow>.from(map['rows']?.map((x) => OemRow.fromMap(x)) ?? []),
    );
  }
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

  // Static function moved to Widget class for access from Isolate
  static Future<Uint8List> generateOemPdfIsolate(
    Map<String, dynamic> params,
  ) async {
    final pdf = pw.Document();
    final font = pw.Font.helvetica();
    final boldFont = pw.Font.helveticaBold();

    final String partyName = params['partyName'];
    final bool isA5 = params['format'] == 'a5';
    final PdfPageFormat format = isA5 ? PdfPageFormat.a5 : PdfPageFormat.a4;
    final bool isPreview = params['isPreview'] ?? false;
    final int previewLimit = params['previewLimit'] ?? 200;

    // Optimized: Handled raw data or object list with minimal overhead
    final List<dynamic> reportsData = params['reports'];
    final List<OemReportData> reports;

    if (reportsData.isNotEmpty && reportsData.first is Map) {
      reports = reportsData
          .cast<Map<String, dynamic>>()
          .map((e) => OemReportData.fromMap(e))
          .toList();
    } else {
      reports = reportsData.cast<OemReportData>();
    }

    final double margin = isA5 ? 15 : 30;
    final double titleSize = isA5 ? 22 : 30;
    final double subTitleSize = isA5 ? 16 : 22;
    final double smallLabelSize = isA5 ? 7 : 9;
    final double headerFontSize = isA5 ? 9 : 12;
    final double bodyFontSize = isA5 ? 8.5 : 11;
    final double rowMinHeight = isA5 ? 16.0 : 21.0;
    final double cellPadding = isA5 ? 1.0 : 2.0;
    final double unitFontSize = isA5 ? 6 : 7.5;
    final double footerLabelSize = isA5 ? 13 : 17;
    final double footerValueSize = isA5 ? 12 : 15;
    final double footerRowHeight = isA5 ? 20 : 25;

    int processedRows = 0;

    for (var report in reports) {
      final int remaining = isPreview
          ? (previewLimit - processedRows)
          : 1000000;
      if (remaining <= 0) break;

      // Slice the report rows to strictly respect previewLimit
      final List<OemRow> reportRows = isPreview
          ? report.rows.take(remaining.clamp(0, report.rows.length)).toList()
          : report.rows;

      if (reportRows.isEmpty) continue;

      double gTotal = 0;
      for (var row in reportRows) {
        for (var part in row.parts) {
          if (part.total.isNotEmpty) {
            gTotal += double.tryParse(part.total) ?? 0;
          }
        }
      }

      const int chunkSize = 200;
      final int totalChunks = (reportRows.length / chunkSize).ceil();

      for (int chunkIndex = 0; chunkIndex < totalChunks; chunkIndex++) {
        final int start = chunkIndex * chunkSize;
        final int end = (start + chunkSize < reportRows.length)
            ? start + chunkSize
            : reportRows.length;
        final List<OemRow> chunkRows = reportRows.sublist(start, end);

        pdf.addPage(
          pw.MultiPage(
            maxPages: 200,
            pageTheme: pw.PageTheme(
              pageFormat: format,
              theme: pw.ThemeData.withFont(base: font, bold: boldFont),
              margin: pw.EdgeInsets.all(margin),
            ),
            header: (context) {
              return pw.Column(
                children: [
                  if (context.pageNumber == 1 ||
                      (reports.length > 1 &&
                          chunkIndex == 0 &&
                          context.pageNumber > 1)) ...[
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          'ORDER & ESTIMATE MEMO',
                          style: pw.TextStyle(fontSize: smallLabelSize),
                        ),
                        pw.Text(
                          'Date: ${report.reportDate}',
                          style: pw.TextStyle(fontSize: smallLabelSize),
                        ),
                      ],
                    ),
                    pw.SizedBox(height: isA5 ? 3 : 10),
                    pw.Center(
                      child: pw.Text(
                        partyName.toUpperCase(),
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
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          '${partyName.toUpperCase()} - ORDER & ESTIMATE MEMO',
                          style: pw.TextStyle(
                            fontSize: isA5 ? 8 : 10,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          'Date: ${report.reportDate}',
                          style: pw.TextStyle(fontSize: smallLabelSize),
                        ),
                      ],
                    ),
                    pw.SizedBox(height: isA5 ? 2 : 5),
                  ],
                  pw.Table(
                    tableWidth: pw.TableWidth.max,
                    border: pw.TableBorder.all(
                      color: PdfColors.black,
                      width: 0.5,
                    ),
                    columnWidths: {
                      0: const pw.FlexColumnWidth(1.2),
                      1: const pw.FlexColumnWidth(2.5),
                      2: const pw.FlexColumnWidth(1.1),
                      3: const pw.FlexColumnWidth(1.5),
                      4: const pw.FlexColumnWidth(1.2),
                      5: const pw.FlexColumnWidth(1.2),
                      6: const pw.FlexColumnWidth(1.8),
                    },
                    children: [
                      pw.TableRow(
                        children:
                            [
                              'DATE',
                              'DETAILS',
                              'CTNS',
                              'AMOUNT',
                              'RATE',
                              'T.RATE',
                              'TOTAL',
                            ].asMap().entries.map((entry) {
                              final text = entry.value;
                              final isTotal = text == 'TOTAL';
                              return pw.Container(
                                padding: pw.EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: isA5 ? 2 : 4,
                                ),
                                alignment: isTotal
                                    ? pw.Alignment.centerRight
                                    : pw.Alignment.center,
                                child: pw.Text(
                                  text,
                                  style: pw.TextStyle(
                                    fontWeight: pw.FontWeight.bold,
                                    fontSize: headerFontSize,
                                  ),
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
                        style: pw.TextStyle(
                          fontSize: isA5 ? 8 : 10,
                          color: PdfColors.grey700,
                        ),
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
                  0: const pw.FlexColumnWidth(1.2),
                  1: const pw.FlexColumnWidth(2.5),
                  2: const pw.FlexColumnWidth(1.1),
                  3: const pw.FlexColumnWidth(1.5),
                  4: const pw.FlexColumnWidth(1.2),
                  5: const pw.FlexColumnWidth(1.2),
                  6: const pw.FlexColumnWidth(1.8),
                },
                children: [
                  ...chunkRows.expand((row) {
                    final List<OemPart> nonGstParts = row.parts
                        .where((p) => !p.isGst)
                        .toList();
                    final List<OemPart> gstParts = row.parts
                        .where((p) => p.isGst)
                        .toList();
                    final List<pw.TableRow> groupedRows = [];

                    if (nonGstParts.isNotEmpty) {
                      groupedRows.add(
                        pw.TableRow(
                          verticalAlignment: pw.TableCellVerticalAlignment.full,
                          children: [
                            _renderMultiLineCell(
                              nonGstParts
                                  .asMap()
                                  .entries
                                  .map((e) => e.key == 0 ? row.date : '"')
                                  .toList(),
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                            pw.Container(
                              alignment: pw.Alignment.center,
                              padding: pw.EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: isA5 ? 2 : 4,
                              ),
                              child: _renderDetailsStatic(
                                row.details,
                                bodyFontSize,
                                isA5: isA5,
                              ),
                            ),
                            _renderMultiLineCell(
                              nonGstParts
                                  .asMap()
                                  .entries
                                  .map((e) => e.key == 0 ? row.ctns : '"')
                                  .toList(),
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                            _renderMultiLineCell(
                              nonGstParts.map((p) => p.amount).toList(),
                              units: nonGstParts.map((p) => p.unit).toList(),
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                            _renderMultiLineCell(
                              nonGstParts.map((p) => p.rate).toList(),
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                            _renderMultiLineCell(
                              nonGstParts.map((p) => p.tRate).toList(),
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                            _renderMultiLineCell(
                              nonGstParts.map((p) => p.total).toList(),
                              align: pw.Alignment.centerRight,
                              isBold: true,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                            ),
                          ],
                        ),
                      );
                    }

                    for (var gstPart in gstParts) {
                      groupedRows.add(
                        pw.TableRow(
                          verticalAlignment:
                              pw.TableCellVerticalAlignment.middle,
                          children: [
                            _renderTableCell(
                              '"',
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                            pw.Container(
                              alignment: pw.Alignment.center,
                              padding: pw.EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: cellPadding,
                              ),
                              child: _renderDetailsStatic(
                                gstPart.details,
                                bodyFontSize,
                                isA5: isA5,
                              ),
                            ),
                            _renderTableCell(
                              '"',
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                            _renderTableCell(
                              gstPart.amount,
                              unit: gstPart.unit,
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              unitFontSize: unitFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                            _renderTableCell(
                              gstPart.rate,
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                            _renderTableCell(
                              gstPart.tRate,
                              align: pw.Alignment.center,
                              fontSize: bodyFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                            _renderTableCell(
                              gstPart.total,
                              align: pw.Alignment.centerRight,
                              isBold: true,
                              fontSize: bodyFontSize,
                              minHeight: rowMinHeight,
                              cellPadding: cellPadding,
                              borderBottom: false,
                            ),
                          ],
                        ),
                      );
                    }
                    return groupedRows;
                  }),
                ],
              ),
              if (chunkIndex == totalChunks - 1)
                pw.Table(
                  tableWidth: pw.TableWidth.max,
                  border: const pw.TableBorder(
                    left: pw.BorderSide(color: PdfColors.black, width: 0.5),
                    right: pw.BorderSide(color: PdfColors.black, width: 0.5),
                    bottom: pw.BorderSide(color: PdfColors.black, width: 0.5),
                    verticalInside: pw.BorderSide(
                      color: PdfColors.black,
                      width: 0.5,
                    ),
                  ),
                  columnWidths: {
                    0: const pw.FlexColumnWidth(8.7),
                    1: const pw.FlexColumnWidth(1.8),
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
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: footerLabelSize,
                              color: PdfColors.red700,
                            ),
                          ),
                        ),
                        pw.Container(
                          height: footerRowHeight,
                          padding: const pw.EdgeInsets.symmetric(horizontal: 4),
                          alignment: pw.Alignment.centerRight,
                          child: pw.FittedBox(
                            fit: pw.BoxFit.scaleDown,
                            child: pw.Text(
                              formatAmountDisplay(gTotal),
                              style: pw.TextStyle(
                                fontWeight: pw.FontWeight.bold,
                                fontSize: footerValueSize,
                                color: gTotal < 0
                                    ? PdfColors.red
                                    : PdfColors.black,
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
        processedRows += reportRows.length;
      }
    }

    return pdf.save();
  }

  static pw.Widget _renderMultiLineCell(
    List<String> values, {
    List<String>? units,
    pw.Alignment align = pw.Alignment.center,
    bool isBold = false,
    double fontSize = 11,
    double unitFontSize = 7.5,
    double minHeight = 21.0,
    double cellPadding = 2.0,
  }) {
    // Optimized: Use Column instead of Table. Nested tables are extremely expensive.
    return pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      children: values.asMap().entries.map((entry) {
        final index = entry.key;
        final value = entry.value;
        final unit = (units != null && index < units.length)
            ? units[index]
            : '';
        final isLast = index == values.length - 1;

        return _renderTableCell(
          value,
          unit: unit,
          align: align,
          isBold: isBold,
          fontSize: fontSize,
          unitFontSize: unitFontSize,
          minHeight: minHeight,
          cellPadding: cellPadding,
          borderBottom: !isLast,
        );
      }).toList(),
    );
  }

  static pw.Widget _renderDetailsStatic(
    String text,
    double fontSize, {
    required bool isA5,
  }) {
    if (text.isEmpty) return pw.SizedBox();
    final bracketRegex = RegExp(r'\[(.*?)\]');
    final matches = bracketRegex.allMatches(text);
    String mainText = text;
    final List<String> subtitles = [];
    for (final match in matches) {
      final fullMatch = match.group(0)!;
      subtitles.add(fullMatch);
      mainText = mainText.replaceFirst(fullMatch, '');
    }
    mainText = mainText.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (mainText.isEmpty && subtitles.isNotEmpty) {
      mainText = subtitles.removeAt(0);
    }
    return pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        if (mainText.isNotEmpty)
          pw.Text(
            _customWrapStatic(mainText, isA5: isA5),
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: fontSize,
            ),
            textAlign: pw.TextAlign.center,
          ),
        ...subtitles.map(
          (sub) => pw.Text(
            sub,
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.normal,
              fontSize: fontSize * 0.85,
              color: PdfColors.black,
            ),
            textAlign: pw.TextAlign.center,
          ),
        ),
      ],
    );
  }

  static pw.Widget _renderTableCell(
    String text, {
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
          : (align == pw.Alignment.centerRight
                ? pw.TextAlign.right
                : pw.TextAlign.left),
    );

    pw.Widget content;
    if (unit.isNotEmpty) {
      final List<String> unitLines = unit == 'kg/pcs/mtr'
          ? ['kg/pc', 'mtr']
          : [unit];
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
            children: unitLines
                .map(
                  (line) => pw.Text(
                    line,
                    style: pw.TextStyle(
                      fontSize: unitFontSize,
                      color: PdfColors.black,
                      fontWeight: pw.FontWeight.normal,
                    ),
                  ),
                )
                .toList(),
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
      decoration: borderBottom
          ? const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.black, width: 0.5),
              ),
            )
          : null,
      child: (wrap || text.isEmpty)
          ? content
          : pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              alignment: align,
              child: content,
            ),
    );
  }

  static String _customWrapStatic(String text, {bool isA5 = false}) {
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
}

class _OemReportPdfPageState extends State<OemReportPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4;
  int _previewLimit = 200;
  bool _isPreloading = false;
  late int _totalRows;

  @override
  void initState() {
    super.initState();
    _totalRows = widget.reports.fold<int>(0, (sum, r) => sum + r.rows.length);
    _startBackgroundPreload();
  }

  Future<void> _startBackgroundPreload() async {
    if (_isPreloading) return;
    _isPreloading = true;

    while (_previewLimit < _totalRows) {
      await Future.delayed(const Duration(milliseconds: 120));
      if (!mounted) break;

      setState(() {
        _previewLimit = (_previewLimit + 300 > _totalRows)
            ? _totalRows
            : _previewLimit + 300;
      });
    }

    if (mounted) {
      setState(() {
        _isPreloading = false;
      });
    }
  }

  Future<Uint8List> _buildPdf(
    PdfPageFormat format, {
    bool isPreview = false,
    int? customLimit,
  }) async {
    // Optimized: Only call toMap() for full generation (share/print) to keep main thread fast for preview.
    // For preview, we pass the data and let the isolate handle it.
    final params = {
      'partyName': widget.partyName,
      'reports': isPreview
          ? widget.reports
          : widget.reports.map((e) => e.toMap()).toList(),
      'format': format == PdfPageFormat.a5 ? 'a5' : 'a4',
      'isPreview': isPreview,
      'previewLimit': isPreview ? (customLimit ?? _previewLimit) : 1000000,
    };

    return compute(OemReportPdfPage.generateOemPdfIsolate, params);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text(
          'OEM REPORT',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
            fontSize: 18,
            shadows: [
              Shadow(
                color: Colors.black45,
                blurRadius: 4,
                offset: Offset(0, 2),
              ),
            ],
          ),
        ),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF0A192F), // Deep Navy
                Color(0xFF1A237E), // Royal Blue
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
        ),
        backgroundColor: const Color(0xFF0A192F),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (value) async {
              if (value == 'share') {
                final pdfBytes = await _buildPdf(
                  _currentFormat,
                  isPreview: false,
                );
                await Printing.sharePdf(
                  bytes: pdfBytes,
                  filename:
                      'OEM_Report_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
                );
              } else if (value == 'print') {
                final pdfBytes = await _buildPdf(
                  _currentFormat,
                  isPreview: false,
                );
                await Printing.layoutPdf(
                  onLayout: (format) async => pdfBytes,
                  name: 'OEM_Report',
                );
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'share',
                child: Row(
                  children: [
                    Icon(Icons.share_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Share Full PDF',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'print',
                child: Row(
                  children: [
                    Icon(Icons.print_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Print Full PDF',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          Container(
            color: const Color(0xFFF1F5F9),
            child: Theme(
              data: Theme.of(context).copyWith(
                appBarTheme: const AppBarTheme(toolbarHeight: 20),
                bottomAppBarTheme: const BottomAppBarThemeData(
                  height: 20,
                  padding: EdgeInsets.zero,
                ),
                navigationBarTheme: NavigationBarThemeData(
                  height: 20,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                  iconTheme: WidgetStateProperty.all(
                    const IconThemeData(size: 14),
                  ),
                ),
                visualDensity: const VisualDensity(
                  horizontal: -4,
                  vertical: -4,
                ),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                iconTheme: const IconThemeData(size: 14),
                textTheme: const TextTheme(
                  labelLarge: TextStyle(fontSize: 10),
                  bodyMedium: TextStyle(fontSize: 10),
                ),
              ),
              child: PdfPreview(
                maxPageWidth: 700,
                build: (format) => _buildPdf(format, isPreview: true),
                canDebug: false,
                allowPrinting: false,
                allowSharing: false,
                canChangeOrientation: false,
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
                pdfFileName:
                    'OEM_Report_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
                loadingWidget: const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Color(0xFF1A237E)),
                      SizedBox(height: 16),
                      Text(
                        'Generating Preview...',
                        style: TextStyle(
                          color: Color(0xFF0A192F),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_isPreloading)
            Positioned(
              bottom: 20,
              left: 20,
              right: 20,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFC62828),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Progressive Loading: $_previewLimit / $_totalRows',
                        style: const TextStyle(
                          color: Color(0xFFC62828),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
