import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'number_formatting.dart';

class PartyLedgerPdfPage extends StatefulWidget {
  final String partyName;
  final List<Map<String, dynamic>> transactions;
  final double totalDebit;
  final double totalCredit;
  final double balance;
  final List<String> selectedColumns;
  final DateTime? startDate;
  final DateTime? endDate;

  const PartyLedgerPdfPage({
    super.key,
    required this.partyName,
    required this.transactions,
    required this.totalDebit,
    required this.totalCredit,
    required this.balance,
    required this.selectedColumns,
    this.startDate,
    this.endDate,
  });

  @override
  State<PartyLedgerPdfPage> createState() => _PartyLedgerPdfPageState();

  // Static function moved to Widget class for access from compute isolate
  static Future<Uint8List> generatePdfIsolate(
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
    final List<Map<String, dynamic>> allTransactions =
        List<Map<String, dynamic>>.from(params['transactions']);

    // Strictly respect previewLimit for the entire document
    final List<Map<String, dynamic>> transactions = isPreview
        ? allTransactions.take(previewLimit).toList()
        : allTransactions;

    final double balance = params['balance'];
    final List<String> selectedColumns = List<String>.from(
      params['selectedColumns'],
    );
    final DateTime? startDate = params['startDate'] != null
        ? DateTime.parse(params['startDate'])
        : null;
    final DateTime? endDate = params['endDate'] != null
        ? DateTime.parse(params['endDate'])
        : null;

    // Define Colors
    const PdfColor primaryColor = PdfColors.blueGrey900;
    const PdfColor accentColor = PdfColors.blueAccent700;
    const PdfColor tableHeaderColor = PdfColor.fromInt(0xFFECEFF1);
    const PdfColor zebraColor = PdfColor.fromInt(0xFFFAFAFA);

    // Add pages in chunks to avoid OOM
    const int chunkSize = 200;
    for (var i = 0; i < transactions.length; i += chunkSize) {
      final chunk = transactions.sublist(
        i,
        (i + chunkSize) > transactions.length
            ? transactions.length
            : (i + chunkSize),
      );

      pdf.addPage(
        pw.MultiPage(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(32),
          footer: (pw.Context context) => pw.Container(
            alignment: pw.Alignment.centerRight,
            margin: const pw.EdgeInsets.only(top: 10),
            child: pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
          build: (pw.Context context) {
            return [
              _buildHeader(
                partyName,
                startDate,
                endDate,
                primaryColor,
                accentColor,
              ),
              _buildSummaryCard(
                params['totalDebit'],
                params['totalCredit'],
                balance,
                primaryColor,
                accentColor,
              ),
              _buildTransactionTable(
                chunk,
                selectedColumns,
                tableHeaderColor,
                zebraColor,
                font,
                boldFont,
              ),
              if (i + chunk.length >= transactions.length)
                _buildClosingBalance(balance, boldFont),
            ];
          },
        ),
      );
    }

    return pdf.save();
  }

  static pw.Widget _buildHeader(
    String party,
    DateTime? start,
    DateTime? end,
    PdfColor primary,
    PdfColor accent,
  ) {
    final df = DateFormat('dd MMM, yyyy');
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'PARTY LEDGER',
                  style: pw.TextStyle(
                    color: accent,
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  party.toUpperCase(),
                  style: pw.TextStyle(
                    color: primary,
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (start != null && end != null)
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Text(
                  '${df.format(start)} - ${df.format(end)}',
                  style: const pw.TextStyle(
                    fontSize: 10,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
          ],
        ),
        pw.SizedBox(height: 20),
      ],
    );
  }

  static pw.Widget _buildSummaryCard(
    dynamic tDebit,
    dynamic tCredit,
    double bal,
    PdfColor primary,
    PdfColor accent,
  ) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 20),
      padding: const pw.EdgeInsets.all(15),
      decoration: pw.BoxDecoration(
        color: primary,
        borderRadius: pw.BorderRadius.circular(8),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
        children: [
          _summaryItem(
            'TOTAL DEBIT',
            formatAmountDisplay(tDebit),
            PdfColors.red300,
          ),
          pw.Container(
            width: 1,
            height: 30,
            color: const PdfColor.fromInt(0x33FFFFFF),
          ),
          _summaryItem(
            'TOTAL CREDIT',
            formatAmountDisplay(tCredit),
            PdfColors.green300,
          ),
          pw.Container(
            width: 1,
            height: 30,
            color: const PdfColor.fromInt(0x33FFFFFF),
          ),
          _summaryItem(
            'CLOSING BALANCE',
            'Rs. ${formatAmountDisplay(bal)}',
            PdfColors.white,
          ),
        ],
      ),
    );
  }

  static pw.Widget _summaryItem(String label, String value, PdfColor color) {
    return pw.Column(
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            color: PdfColors.white,
            fontSize: 7,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          value,
          style: pw.TextStyle(
            color: color,
            fontSize: 13,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    );
  }

  static pw.Widget _buildTransactionTable(
    List<Map<String, dynamic>> txs,
    List<String> selectedCols,
    PdfColor headerCol,
    PdfColor zebraCol,
    pw.Font font,
    pw.Font bold,
  ) {
    final bool showCtns = selectedCols.contains('CTNS');
    final bool showAmount = selectedCols.contains('AMOUNT');
    final bool showRate = selectedCols.contains('RATE');
    final bool showTRate = selectedCols.contains('T.RATE');
    final bool showCbm = selectedCols.contains('CBM/KG');
    final bool showCbmRate = selectedCols.contains('CBM/KG RATE');
    final bool showInvoice = selectedCols.contains('INVOICE NO');
    final bool showGst = selectedCols.contains('GST');
    final bool showOther = selectedCols.contains('OTHER EXP');

    final List<String> headers = ['DATE', 'DETAILS'];
    if (showCtns) headers.add('CTNS');
    if (showAmount) headers.add('AMOUNT');
    if (showRate) headers.add('RATE');
    if (showTRate) headers.add('T.RATE');
    if (showCbm) headers.add('CBM/KG');
    if (showCbmRate) headers.add('CBM RATE');
    if (showInvoice) headers.add('INVOICE');
    if (showGst) headers.add('GST');
    if (showOther) headers.add('OTH EXP');
    headers.addAll(['DEBIT', 'CREDIT']);

    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: txs.map((tx) {
        final List<String> row = [
          tx['date'] != null
              ? DateFormat('dd/MM/yy').format(DateTime.parse(tx['date']))
              : '-',
          tx['details'] ?? '-',
        ];
        if (showCtns) row.add(tx['ctns']?.toString() ?? '-');
        if (showAmount) row.add(formatAmountDisplay(tx['amount']));
        if (showRate) row.add(formatAmountDisplay(tx['rate']));
        if (showTRate) row.add(formatAmountDisplay(tx['t_rate']));
        if (showCbm) row.add(formatAmountDisplay(tx['cbm_kg']));
        if (showCbmRate) row.add(formatAmountDisplay(tx['cbm_rate']));
        if (showInvoice) row.add(tx['invoice_no'] ?? '-');
        if (showGst) row.add(formatAmountDisplay(tx['gst']));
        if (showOther) row.add(formatAmountDisplay(tx['other_expenses']));

        row.add(formatAmountDisplay(tx['total_debit']));
        row.add(formatAmountDisplay(tx['credit']));
        return row;
      }).toList(),
      headerStyle: pw.TextStyle(
        font: bold,
        fontSize: 8,
        color: PdfColors.white,
      ),
      cellStyle: pw.TextStyle(font: font, fontSize: 8),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey900),
      rowDecoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.grey200, width: 0.5),
        ),
      ),
      cellAlignment: pw.Alignment.center,
      columnWidths: {
        0: const pw.FixedColumnWidth(55),
        1: const pw.FlexColumnWidth(2),
      },
    );
  }

  static pw.Widget _buildClosingBalance(double bal, pw.Font bold) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      padding: const pw.EdgeInsets.all(10),
      decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Text(
            'CLOSING BALANCE:  ',
            style: pw.TextStyle(
              font: bold,
              fontSize: 10,
              color: PdfColors.blueGrey900,
            ),
          ),
          pw.Text(
            'Rs. ${formatAmountDisplay(bal)}',
            style: pw.TextStyle(
              font: bold,
              fontSize: 12,
              color: PdfColors.blueGrey900,
            ),
          ),
        ],
      ),
    );
  }
}

class _PartyLedgerPdfPageState extends State<PartyLedgerPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4;
  int _previewLimit = 200;
  bool _isPreloading = false;
  late int _totalRows;

  @override
  void initState() {
    super.initState();
    _totalRows = widget.transactions.length;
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
    final params = {
      'partyName': widget.partyName,
      'transactions': widget.transactions,
      'totalDebit': widget.totalDebit,
      'totalCredit': widget.totalCredit,
      'balance': widget.balance,
      'selectedColumns': widget.selectedColumns,
      'startDate': widget.startDate?.toIso8601String(),
      'endDate': widget.endDate?.toIso8601String(),
      'format': format == PdfPageFormat.a5 ? 'a5' : 'a4',
      'isPreview': isPreview,
      'previewLimit': isPreview
          ? (customLimit ?? _previewLimit)
          : widget.transactions.length,
    };

    return compute(PartyLedgerPdfPage.generatePdfIsolate, params);
  }

  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat, isPreview: false);
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename:
            '${widget.partyName}_Ledger_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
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
      final pdfBytes = await _buildPdf(_currentFormat, isPreview: false);
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: '${widget.partyName}_Ledger',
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
        title: Text(
          '${widget.partyName.toUpperCase()} REPORT',
          style: const TextStyle(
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
                      'Share Full PDF',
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
                    '${widget.partyName}_Ledger_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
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
                          color: Color(0xFF1A237E),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Progressive Loading: $_previewLimit / $_totalRows',
                        style: const TextStyle(
                          color: Color(0xFF1A237E),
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
