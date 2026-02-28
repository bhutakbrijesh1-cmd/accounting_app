import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'number_formatting.dart';

class DayBookPdfPage extends StatelessWidget {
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

  Future<Uint8List> _buildPdf(PdfPageFormat format) async {
    final pdf = pw.Document();
    final font = pw.Font.helvetica();
    final boldFont = pw.Font.helveticaBold();
    
    // Define Colors
    const PdfColor primaryColor = PdfColors.blueGrey900;
    const PdfColor accentColor = PdfColors.blueAccent700;
    const PdfColor tableHeaderColor = PdfColor.fromInt(0xFFECEFF1); // Light Grey
    const PdfColor zebraColor = PdfColor.fromInt(0xFFFAFAFA); // Very Light Grey

    // Build Column Widths
    final Map<int, pw.TableColumnWidth> columnWidths = {
      0: const pw.FixedColumnWidth(60), // Date
      1: const pw.FlexColumnWidth(2),   // Party Name
      2: const pw.FlexColumnWidth(3),   // Details
      3: const pw.FixedColumnWidth(70), // Credit (In)
      4: const pw.FixedColumnWidth(70), // Debit (Out)
    };

    pdf.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: PdfPageFormat.a4.landscape,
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
                        'DAY BOOK REPORT',
                        style: pw.TextStyle(
                          fontSize: 20,
                          fontWeight: pw.FontWeight.bold,
                          color: primaryColor,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'DIGITAL ACCOUNTS',
                        style: const pw.TextStyle(
                          fontSize: 10,
                          color: PdfColors.grey600,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      if (startDate != null && endDate != null)
                      pw.Text(
                        'Period: ${DateFormat('dd MMM yyyy').format(startDate!)} - ${DateFormat('dd MMM yyyy').format(endDate!)}',
                         style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: primaryColor),
                      ),
                      pw.Text(
                        'Generated on',
                        style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey500),
                      ),
                      pw.Text(
                        DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now()),
                        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: primaryColor),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 10),
              // Balance Summary in Header
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                decoration: pw.BoxDecoration(
                  color: PdfColors.blue50,
                  borderRadius: pw.BorderRadius.circular(4),
                  border: pw.Border.all(color: accentColor),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Row(
                      children: [
                        pw.Text('TOTAL IN: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: primaryColor)),
                        pw.Text(formatAmountDisplay(totalIn), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12, color: PdfColors.green800)),
                      ],
                    ),
                    pw.Row(
                       children: [
                        pw.Text('TOTAL OUT: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: primaryColor)),
                        pw.Text(formatAmountDisplay(totalOut), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12, color: PdfColors.red800)),
                      ],
                    ),
                    pw.Row(
                       children: [
                        pw.Text('NET BALANCE: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: primaryColor)),
                        pw.Text(formatAmountDisplay(totalIn - totalOut), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12, color: accentColor)),
                      ],
                    ),
                  ]
                )
              ),
              pw.SizedBox(height: 10),
              pw.Container(height: 2, color: accentColor),
              pw.SizedBox(height: 20),
            ],
            // Repeating Table Header
            pw.Table(
              columnWidths: columnWidths,
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(
                    color: tableHeaderColor,
                    border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5)),
                  ),
                  children: [
                    'DATE', 
                    'PARTY', 
                    'DETAILS', 
                    'CREDIT (IN)', 
                    'DEBIT (OUT)'
                  ].map((text) => pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: pw.Text(
                      text,
                      style: pw.TextStyle(font: boldFont, fontSize: 8, color: primaryColor),
                      textAlign: ['PARTY', 'DETAILS'].contains(text) ? pw.TextAlign.left : pw.TextAlign.right, 
                    ),
                  )).toList(),
                ),
              ],
            ),
          ],
        ),
        footer: (context) => pw.Column(
          children: [
             pw.Divider(color: PdfColors.grey300),
             pw.Padding(
               padding: const pw.EdgeInsets.only(top: 10),
               child: pw.Row(
                 mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                 children: [
                   pw.Text('Digital Accounts App', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey500)),
                   pw.Text(
                     'Page ${context.pageNumber} of ${context.pagesCount}',
                     style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey500),
                   ),
                 ],
               ),
             )
          ]
        ),
        build: (context) => [
          pw.Table(
            columnWidths: columnWidths,
            children: [
              // Rows
              ...transactions.asMap().entries.map((entry) {
                 final index = entry.key;
                 final tx = entry.value;
                 final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
                 final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
                 final party = tx['party_name']?.toString() ?? '-';
                 final details = tx['details']?.toString() ?? '-';
                 
                 final bool isEven = index % 2 == 0;
                 
                 return pw.TableRow(
                   decoration: pw.BoxDecoration(
                     color: isEven ? zebraColor : PdfColors.white,
                   ),
                   children: [
                     // Date
                     pw.Padding(
                       padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                       child: pw.Text(
                         tx['date'] != null ? DateFormat('dd-MM-yyyy').format(DateTime.parse(tx['date'])) : '-',
                         style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
                         textAlign: pw.TextAlign.right
                       ),
                     ),
                     // Party
                     pw.Padding(
                       padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                       child: pw.Text(
                         party,
                         style: pw.TextStyle(fontSize: 8, color: PdfColors.black, fontWeight: pw.FontWeight.bold),
                         textAlign: pw.TextAlign.left
                       ),
                     ),
                     // Details
                     pw.Padding(
                       padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                       child: pw.Text(
                         details,
                         style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey800),
                         textAlign: pw.TextAlign.left
                       ),
                     ),
                     // Credit
                     pw.Padding(
                       padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                       child: pw.Text(
                         credit > 0 ? formatAmountDisplay(credit) : '-',
                         style: pw.TextStyle(fontSize: 8, color: PdfColors.green800, fontWeight: credit > 0 ? pw.FontWeight.bold : null),
                         textAlign: pw.TextAlign.right
                       ),
                     ),
                     // Debit
                     pw.Padding(
                       padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                       child: pw.Text(
                         debit > 0 ? formatAmountDisplay(debit) : '-',
                         style: pw.TextStyle(fontSize: 8, color: PdfColors.red800, fontWeight: debit > 0 ? pw.FontWeight.bold : null),
                         textAlign: pw.TextAlign.right
                       ),
                     ),
                   ]
                 );
              }),
            ]
          ),
        ],
      ),
    );

    return pdf.save();
  }

  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape);
      await Printing.sharePdf(
          bytes: pdfBytes, 
          filename: 'DayBook_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf'
      );
    } catch (e) {
      if (context.mounted) {
         ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error generating PDF: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape);
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: 'DayBook_Report',
      );
    } catch (e) {
       if (context.mounted) {
         ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error printing PDF: $e'), backgroundColor: Colors.red));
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
             shadows: [Shadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2))],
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
                color: Colors.black.withOpacity(0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
        ),
        backgroundColor: const Color(0xFF0A192F), // Fallback
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
         actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                    Text('Share PDF', style: TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'print',
                child: Row(
                  children: [
                    Icon(Icons.print_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text('Print PDF', style: TextStyle(fontWeight: FontWeight.w600)),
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
        child: PdfPreview(
          build: (format) => _buildPdf(format),
          canDebug: false,
          allowPrinting: false, // Use custom action
          allowSharing: false, // Use custom action
          canChangeOrientation: false,
          canChangePageFormat: false,
          pdfFileName: 'DayBook_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
          loadingWidget: const Center(
             child: Column(
               mainAxisSize: MainAxisSize.min,
               children: [
                 CircularProgressIndicator(color: Color(0xFF1A237E)),
                 SizedBox(height: 16),
                 Text('Generating Report...', style: TextStyle(color: Color(0xFF0A192F), fontWeight: FontWeight.bold))
               ],
             )
          ),
        ),
      ),
    );
  }
}
