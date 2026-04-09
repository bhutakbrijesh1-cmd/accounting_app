import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'number_formatting.dart';

class DayBookPdfPage extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final double totalIn;
  final double totalOut;
  final DateTime? startDate;
  final DateTime? endDate;

  const DayBookPdfPage({
    super.key,
    required this.transactions,
    required this.totalIn,
    required this.totalOut,
    this.startDate,
    this.endDate,
  });

  @override
  State<DayBookPdfPage> createState() => _DayBookPdfPageState();
}

class _DayBookPdfPageState extends State<DayBookPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4.landscape;

  Future<Uint8List> _buildPdf(PdfPageFormat format) async {
    final pdf = pw.Document();
    final font = pw.Font.helvetica();
    final boldFont = pw.Font.helveticaBold();

    // Define Colors
    const PdfColor primaryColor = PdfColors.blueGrey900;
    const PdfColor tableHeaderColor = PdfColor.fromInt(
      0xFFECEFF1,
    ); // Light Grey
    const PdfColor zebraColor = PdfColor.fromInt(0xFFFAFAFA); // Very Light Grey

    // Build Column Widths
    final Map<int, pw.TableColumnWidth> columnWidths = {
      0: const pw.FixedColumnWidth(60), // Date
      1: const pw.FlexColumnWidth(2), // Party Name
      2: const pw.FlexColumnWidth(3), // Details
      3: const pw.FixedColumnWidth(70), // Credit (In)
      4: const pw.FixedColumnWidth(70), // Debit (Out)
    };

    pdf.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: format,
          theme: pw.ThemeData.withFont(base: font, bold: boldFont),
          orientation: pw.PageOrientation.landscape,
          margin: const pw.EdgeInsets.all(30),
        ),
        header: (context) => pw.Column(
          children: [
            if (context.pageNumber == 1) ...[
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'DAY BOOK',
                        style: pw.TextStyle(
                          color: primaryColor,
                          fontSize: 28,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'Detailed Transaction Report',
                        style: const pw.TextStyle(
                          color: PdfColors.grey700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'Generated on:',
                        style: const pw.TextStyle(
                          color: PdfColors.grey600,
                          fontSize: 10,
                        ),
                      ),
                      pw.Text(
                        DateFormat(
                          'dd MMM yyyy, hh:mm a',
                        ).format(DateTime.now()),
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 20),

              // Summary Cards
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  _buildSummaryCardForPdf(
                    'Total In (Credit)',
                    widget.totalIn,
                    PdfColors.green700,
                  ),
                  _buildSummaryCardForPdf(
                    'Total Out (Debit)',
                    widget.totalOut,
                    PdfColors.red700,
                  ),
                  if (widget.startDate != null || widget.endDate != null)
                    _buildSummaryCardForPdf(
                      'Period',
                      0,
                      primaryColor,
                      isDate: true,
                      dateText:
                          '${widget.startDate != null ? DateFormat('dd/MM/yy').format(widget.startDate!) : ''} - ${widget.endDate != null ? DateFormat('dd/MM/yy').format(widget.endDate!) : ''}',
                    ),
                ],
              ),
              pw.SizedBox(height: 20),
            ] else ...[
              // Compact Header for Sub-pages
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Day Book Report - Continued',
                    style: pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey700,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Date: ${DateFormat('dd MMM yyyy').format(DateTime.now())}',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 10),
            ],

            // Table Header - Always visible on every page
            pw.Container(
              decoration: const pw.BoxDecoration(
                color: tableHeaderColor,
                borderRadius: pw.BorderRadius.vertical(
                  top: pw.Radius.circular(6),
                ),
              ),
              padding: const pw.EdgeInsets.symmetric(
                vertical: 8,
                horizontal: 8,
              ),
              child: pw.Table(
                columnWidths: columnWidths,
                children: [
                  pw.TableRow(
                    children: [
                      pw.Text(
                        'DATE',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: primaryColor,
                        ),
                      ),
                      pw.Text(
                        'PARTY NAME',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: primaryColor,
                        ),
                      ),
                      pw.Text(
                        'DETAILS',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: primaryColor,
                        ),
                      ),
                      pw.Text(
                        'CREDIT (IN)',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.green800,
                        ),
                        textAlign: pw.TextAlign.right,
                      ),
                      pw.Text(
                        'DEBIT (OUT)',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.red800,
                        ),
                        textAlign: pw.TextAlign.right,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        footer: (context) => pw.Column(
          children: [
            pw.Divider(color: PdfColors.grey400, thickness: 0.5),
            pw.SizedBox(height: 5),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Confidential Report',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey600,
                  ),
                ),
                pw.Text(
                  'Page ${context.pageNumber} of ${context.pagesCount}',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey600,
                  ),
                ),
              ],
            ),
          ],
        ),
        build: (context) => [
          pw.Table(
            columnWidths: columnWidths,
            children: [
              ...widget.transactions.asMap().entries.map((entry) {
                final int index = entry.key;
                final Map<String, dynamic> tx = entry.value;
                final bool isEven = index % 2 == 0;

                final double credit =
                    (tx['type'] == 'Credit' || tx['type'] == 'Sale')
                    ? (tx['amount'] ?? 0.0).abs()
                    : 0.0;
                final double debit =
                    (tx['type'] == 'Debit' ||
                        tx['type'] == 'Purchase' ||
                        tx['type'] == 'Return')
                    ? (tx['amount'] ?? 0.0).abs()
                    : 0.0;
                final String rawDate = tx['date'] ?? '';
                String formattedDate = '';
                try {
                  final DateTime parsed = DateTime.parse(rawDate);
                  formattedDate = DateFormat('dd\nMMM').format(parsed);
                } catch (e) {
                  formattedDate = rawDate;
                }

                return pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: isEven ? zebraColor : PdfColors.white,
                    border: const pw.Border(
                      bottom: pw.BorderSide(
                        color: PdfColor.fromInt(0xFFEEEEEE),
                        width: 0.5,
                      ),
                    ),
                  ),
                  verticalAlignment: pw.TableCellVerticalAlignment.middle,
                  children: [
                    // Date
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: pw.Text(
                        formattedDate,
                        style: const pw.TextStyle(fontSize: 9),
                        textAlign: pw.TextAlign.center,
                      ),
                    ),
                    // Party Name
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: pw.Text(
                        tx['party_name'] ?? 'Unknown',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    // Details
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: pw.Text(
                        tx['details'] ?? '',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey800,
                        ),
                      ),
                    ),
                    // Credit
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: pw.Text(
                        credit > 0 ? formatAmountDisplay(credit) : '-',
                        style: pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.green800,
                          fontWeight: credit > 0 ? pw.FontWeight.bold : null,
                        ),
                        textAlign: pw.TextAlign.right,
                      ),
                    ),
                    // Debit
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: pw.Text(
                        debit > 0 ? formatAmountDisplay(debit) : '-',
                        style: pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.red800,
                          fontWeight: debit > 0 ? pw.FontWeight.bold : null,
                        ),
                        textAlign: pw.TextAlign.right,
                      ),
                    ),
                  ],
                );
              }),
            ],
          ),
        ],
      ),
    );

    return pdf.save();
  }

  pw.Widget _buildSummaryCardForPdf(
    String title,
    double value,
    PdfColor color, {
    bool isDate = false,
    String? dateText,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: PdfColors.grey300, width: 0.5),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
          pw.SizedBox(height: 4),
          if (isDate)
            pw.Text(
              dateText ?? '',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: color,
              ),
            )
          else
            pw.Text(
              formatAmountDisplay(value),
              style: pw.TextStyle(
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: color,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat);
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename:
            'DayBook_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating PDF: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat);
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: 'DayBook_Report',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error printing PDF: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text(
          'EXPORT PREVIEW',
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
        backgroundColor: const Color(0xFF0A192F), // Fallback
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
                await _sharePdf(context);
              } else if (value == 'print') {
                await _printPdf(context);
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'share',
                child: Row(
                  children: [
                    Icon(Icons.share_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Share PDF',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'print',
                child: Row(
                  children: [
                    Icon(Icons.print_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Print PDF',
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
      body: Container(
        color: const Color(0xFFF1F5F9), // Light Blue-Grey background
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
              iconTheme: WidgetStateProperty.all(const IconThemeData(size: 14)),
            ),
            visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            iconTheme: const IconThemeData(size: 14),
            textTheme: const TextTheme(
              labelLarge: TextStyle(fontSize: 10),
              bodyMedium: TextStyle(fontSize: 10),
            ),
          ),
          child: PdfPreview(
            build: (format) => _buildPdf(format),
            canDebug: false,
            allowPrinting: false, // Use custom action
            allowSharing: false, // Use custom action
            canChangeOrientation: false,
            initialPageFormat: PdfPageFormat.a4.landscape,
            onPageFormatChanged: (format) {
              setState(() {
                _currentFormat = format;
              });
            },
            pageFormats: const {'A4': PdfPageFormat.a4, 'A5': PdfPageFormat.a5},
            pdfFileName:
                'DayBook_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
            loadingWidget: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Color(0xFF1A237E)),
                  SizedBox(height: 16),
                  Text(
                    'Generating Report...',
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
    );
  }
}
