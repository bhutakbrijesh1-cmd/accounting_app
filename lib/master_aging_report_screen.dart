import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:digital_accounts/party_details_page.dart';
import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/utils/type_utils.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:excel/excel.dart' as ex;

enum AgingMode { sevenDays, weekWise, monthWise }

class MasterAgingReportScreen extends StatefulWidget {
  final String? filter; // 'debtors' or 'creditors'
  const MasterAgingReportScreen({super.key, this.filter});

  @override
  State<MasterAgingReportScreen> createState() =>
      _MasterAgingReportScreenState();
}

class _MasterAgingReportScreenState extends State<MasterAgingReportScreen> {
  AgingMode _selectedMode = AgingMode.sevenDays;
  late Future<List<Map<String, dynamic>>> _agingDataFuture;

  final Color _primaryBlue = const Color(0xFF1A237E);

  @override
  void initState() {
    super.initState();
    _agingDataFuture = _fetchMasterAgingData();
  }

  DateTime? _parseDate(dynamic dateValue) {
    if (dateValue == null) return null;
    final String dateStr = dateValue.toString();
    if (dateStr.isEmpty) return null;

    try {
      // 1. Try ISO format (YYYY-MM-DD...)
      return DateTime.parse(dateStr);
    } catch (_) {}

    try {
      // 2. Try DD-MM-YYYY or DD/MM/YYYY
      final List<String> parts = dateStr.contains('-')
          ? dateStr.split('-')
          : dateStr.split('/');
      if (parts.length >= 3) {
        final int day = int.parse(parts[0]);
        final int month = int.parse(parts[1]);
        final int year = int.parse(parts[2].substring(0, 4));
        return DateTime(year, month, day);
      }
    } catch (_) {}

    return null;
  }

  Future<List<Map<String, dynamic>>> _fetchMasterAgingData() async {
    // Fetch parties and balances
    List<Map<String, dynamic>> partiesWithBalance = await DatabaseHelper
        .instance
        .getPartiesWithBalance();

    // Apply filter if specified
    if (widget.filter == 'debtors') {
      partiesWithBalance = partiesWithBalance
          .where((p) => (p['balance'] ?? 0.0) > 0)
          .toList();
    } else if (widget.filter == 'creditors') {
      partiesWithBalance = partiesWithBalance
          .where((p) => (p['balance'] ?? 0.0) < 0)
          .toList();
    }

    // Fetch ALL transactions for grouping
    final db = await DatabaseHelper.instance.database;
    final List<Map<String, dynamic>> allTransactions = await db.query(
      'transactions',
    );

    // Group transactions by party_id
    final Map<int, List<Map<String, dynamic>>> partyTransactions = {};
    for (var tx in allTransactions) {
      final int pid = tx['party_id'] as int;
      partyTransactions.putIfAbsent(pid, () => []).add(tx);
    }

    final List<Map<String, dynamic>> reportData = [];
    final DateTime now = DateTime.now();
    final DateTime todayStart = DateTime(now.year, now.month, now.day);
    final DateTime currentMonday = todayStart.subtract(
      Duration(days: todayStart.weekday - 1),
    );

    for (var party in partiesWithBalance) {
      final int pid = party['id'] as int;
      final List<Map<String, dynamic>> txs = partyTransactions[pid] ?? [];

      final Map<String, dynamic> row = {
        'name': party['name'],
        'balance': TypeUtils.tD(party['balance']),
        'daily': List.filled(7, 0.0),
        'weekly': List.filled(5, 0.0),
        'monthly': List.filled(6, 0.0),
      };

      for (var tx in txs) {
        final double debit = TypeUtils.tD(tx['total_debit']);
        final double credit = TypeUtils.tD(tx['credit']);
        final double net = debit - credit;

        final DateTime? txDate = _parseDate(tx['date']);
        if (txDate == null) continue;
        final DateTime txDay = DateTime(txDate.year, txDate.month, txDate.day);

        // Daily Logic
        final int dayDiff = todayStart.difference(txDay).inDays;
        if (dayDiff >= 0 && dayDiff < 7) {
          row['daily'][dayDiff] += net;
        }

        // Weekly Logic (Monday start)
        for (int i = 0; i < 5; i++) {
          final DateTime weekStart = currentMonday.subtract(
            Duration(days: i * 7),
          );
          final DateTime weekEnd = weekStart.add(
            const Duration(days: 6, hours: 23, minutes: 59),
          );
          if (txDate.isAfter(weekStart.subtract(const Duration(seconds: 1))) &&
              txDate.isBefore(weekEnd.add(const Duration(seconds: 1)))) {
            row['weekly'][i] += net;
            break;
          }
        }

        // Monthly Logic
        for (int i = 0; i < 6; i++) {
          final DateTime monthStart = DateTime(now.year, now.month - i, 1);
          final DateTime nextMonthStart = DateTime(
            now.year,
            now.month - i + 1,
            1,
          );
          if (txDate.isAfter(monthStart.subtract(const Duration(seconds: 1))) &&
              txDate.isBefore(nextMonthStart)) {
            row['monthly'][i] += net;
            break;
          }
        }
      }

      // Only include parties with either a balance or transactions in the viewed periods
      final bool hasActivity =
          row['balance'] != 0 ||
          row['daily'].any((v) => v != 0) ||
          row['weekly'].any((v) => v != 0) ||
          row['monthly'].any((v) => v != 0);

      if (hasActivity) {
        reportData.add(row);
      }
    }

    // Sort by name
    reportData.sort(
      (a, b) => (a['name'] as String).compareTo(b['name'] as String),
    );
    return reportData;
  }

  @override
  Widget build(BuildContext context) {
    String title = 'Master Aging Report';
    if (widget.filter == 'debtors') {
      title = 'TO COLLECT (Aging)';
    } else if (widget.filter == 'creditors')
      title = 'TO PAY (Aging)';

    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 1,
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf, color: Colors.red),
            tooltip: 'Export PDF',
            onPressed: () async {
              final data = await _agingDataFuture;
              _exportToPDF(data);
            },
          ),
          IconButton(
            icon: const Icon(Icons.table_view, color: Colors.green),
            tooltip: 'Export Excel',
            onPressed: () async {
              final data = await _agingDataFuture;
              _exportToExcel(data);
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() {
                _agingDataFuture = _fetchMasterAgingData();
              });
            },
          ),
        ],
      ),
      body: Column(
        children: [
          _buildFilterBar(),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _agingDataFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                } else if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return const Center(
                    child: Text('No data found for the selected periods.'),
                  );
                }

                final data = snapshot.data!;
                return _buildScrollableTable(data);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      color: Colors.grey.shade50,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildToggleItem(AgingMode.sevenDays, '7 Days'),
          const SizedBox(width: 8),
          _buildToggleItem(AgingMode.weekWise, 'Week Wise'),
          const SizedBox(width: 8),
          _buildToggleItem(AgingMode.monthWise, 'Month Wise'),
        ],
      ),
    );
  }

  Widget _buildToggleItem(AgingMode mode, String label) {
    final bool isSelected = _selectedMode == mode;
    return InkWell(
      onTap: () {
        setState(() {
          _selectedMode = mode;
        });
      },
      borderRadius: BorderRadius.circular(30),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? _primaryBlue : Colors.white,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
            color: isSelected ? _primaryBlue : Colors.grey.shade300,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: _primaryBlue.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.grey.shade700,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildScrollableTable(List<Map<String, dynamic>> data) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    // Dynamic width calculation for "Screen Fit"
    // New baseWidth: 80 (Name) + 80 (Bal) + (7 * 60) (Daily) = 580
    // OR: 80 (Name) + 80 (Bal) + (5 * 80) (Weekly) = 560
    final double baseWidth = _selectedMode == AgingMode.sevenDays ? 580 : 560;
    final double scaleFactor = (isLandscape && screenWidth > baseWidth)
        ? (screenWidth / baseWidth)
        : 1.0;

    return Container(
      width: double.infinity,
      color: Colors.white,
      child: SingleChildScrollView(
        scrollDirection: Axis.vertical,
        physics: const BouncingScrollPhysics(),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Theme(
            data: Theme.of(context).copyWith(
              dividerColor: Colors.grey.shade200,
              dataTableTheme: DataTableThemeData(
                headingRowColor: WidgetStateProperty.all(Colors.grey.shade50),
                headingTextStyle: TextStyle(
                  color: Colors.grey.shade800,
                  fontWeight: FontWeight.bold,
                  fontSize: isLandscape ? 11 : 9,
                ),
                columnSpacing: 0,
                horizontalMargin: 0,
              ),
            ),
            child: DataTable(
              headingRowHeight: 40,
              dataRowMinHeight: 35,
              dataRowMaxHeight: 40,
              horizontalMargin: 0,
              columnSpacing: 0,
              border: TableBorder(
                horizontalInside: BorderSide(
                  color: Colors.grey.shade400,
                  width: 1,
                ),
              ),
              columns: _buildColumns(scaleFactor),
              rows: _buildRows(data, scaleFactor),
            ),
          ),
        ),
      ),
    );
  }

  List<DataColumn> _buildColumns(double scale) {
    final List<DataColumn> columns = [
      DataColumn(label: _buildHeaderCompact('PARTY NAME', 0, 80 * scale)),
      DataColumn(label: _buildHeaderCompact('BALANCE', 1, 80 * scale)),
    ];

    final DateTime now = DateTime.now();

    if (_selectedMode == AgingMode.sevenDays) {
      columns.addAll([
        DataColumn(label: _buildHeaderCompact('T.DAY', 2, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('YS.DAY', 3, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('3rd.DAY', 4, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('4TH.DAY', 5, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('5TH.DAY', 6, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('6TH.DAY', 7, 60 * scale)),
        DataColumn(label: _buildHeaderCompact('7TH.DAY', 8, 60 * scale)),
      ]);
    } else if (_selectedMode == AgingMode.weekWise) {
      columns.addAll([
        DataColumn(label: _buildHeaderCompact('THIS W.', 2, 80 * scale)),
        DataColumn(label: _buildHeaderCompact('LAST W.', 3, 80 * scale)),
        DataColumn(label: _buildHeaderCompact('3rd W.', 4, 80 * scale)),
        DataColumn(label: _buildHeaderCompact('4TH W.', 5, 80 * scale)),
        DataColumn(label: _buildHeaderCompact('5TH W.', 6, 80 * scale)),
      ]);
    } else if (_selectedMode == AgingMode.monthWise) {
      for (int i = 0; i < 6; i++) {
        String label;
        if (i == 0) {
          label = 'THIS M.';
        } else if (i == 1)
          label = 'LAST M.';
        else if (i == 2)
          label = '3rd M.';
        else if (i == 3)
          label = '4TH M.';
        else if (i == 4)
          label = '5TH M.';
        else
          label = '6TH M.';

        columns.add(
          DataColumn(label: _buildHeaderCompact(label, i + 2, 80 * scale)),
        );
      }
    }

    return columns;
  }

  Widget _buildHeaderCompact(String title, int colIndex, double width) {
    Alignment alignment = Alignment.center;
    if (colIndex == 0) {
      alignment = Alignment.centerLeft;
    } else if (colIndex == 1)
      alignment = Alignment.centerRight;

    return Container(
      width: width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: alignment,
      decoration: BoxDecoration(
        color: colIndex % 2 == 0 ? Colors.grey.shade100 : Colors.white,
        border: Border(
          right: BorderSide(color: Colors.grey.shade300, width: 0.5),
        ),
      ),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: Colors.black,
        ),
      ),
    );
  }

  List<DataRow> _buildRows(List<Map<String, dynamic>> dataList, double scale) {
    return dataList.asMap().entries.map((entry) {
      final Map<String, dynamic> data = entry.value;

      final List<DataCell> cells = [
        _buildCompactCell(
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      PartyDetailsPage(partyName: data['name']),
                ),
              );
            },
            child: _MarqueeWidget(
              text: data['name'].toString(),
              style: const TextStyle(
                color: Colors.blue,
                fontWeight: FontWeight.bold,
                fontSize: 10,
              ),
            ),
          ),
          0,
          80 * scale,
        ),
        _buildCompactCell(
          _MarqueeWidget(
            text: _formatCurrency(data['balance']),
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
            alignment: Alignment.centerRight,
          ),
          1,
          80 * scale,
        ),
      ];

      if (_selectedMode == AgingMode.sevenDays) {
        final List<double> values = List<double>.from(data['daily']);
        for (int i = 0; i < values.length; i++) {
          cells.add(
            _buildCompactCell(
              _MarqueeWidget(
                text: _formatCurrency(values[i]),
                style: const TextStyle(fontSize: 8.5),
                alignment: Alignment.center,
              ),
              i + 2,
              60 * scale,
            ),
          );
        }
      } else if (_selectedMode == AgingMode.weekWise) {
        final List<double> values = List<double>.from(data['weekly']);
        for (int i = 0; i < values.length; i++) {
          cells.add(
            _buildCompactCell(
              _MarqueeWidget(
                text: _formatCurrency(values[i]),
                style: const TextStyle(fontSize: 8.5),
                alignment: Alignment.center,
              ),
              i + 2,
              80 * scale,
            ),
          );
        }
      } else if (_selectedMode == AgingMode.monthWise) {
        final List<double> values = List<double>.from(data['monthly']);
        for (int i = 0; i < values.length; i++) {
          cells.add(
            _buildCompactCell(
              _MarqueeWidget(
                text: _formatCurrency(values[i]),
                style: const TextStyle(fontSize: 8.5),
                alignment: Alignment.center,
              ),
              i + 2,
              80 * scale,
            ),
          );
        }
      }

      return DataRow(cells: cells);
    }).toList();
  }

  DataCell _buildCompactCell(Widget child, int colIndex, double width) {
    return DataCell(
      Container(
        width: width,
        constraints: const BoxConstraints(minHeight: 35),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: colIndex % 2 == 0 ? Colors.grey.shade100 : Colors.white,
          border: Border(
            right: BorderSide(color: Colors.grey.shade300, width: 0.5),
          ),
        ),
        child: child,
      ),
    );
  }

  String _formatCurrency(double amount) {
    if (amount == 0) return '-';
    return NumberFormat.currency(symbol: '', decimalDigits: 2).format(amount);
  }

  Future<void> _exportToPDF(List<Map<String, dynamic>> data) async {
    final pdf = pw.Document();

    // Define headers based on mode
    final List<String> headers = ['PARTY NAME', 'BALANCE'];
    if (_selectedMode == AgingMode.sevenDays) {
      headers.addAll(['T.DAY', 'YS.DAY', '3rd', '4TH', '5TH', '6TH', '7TH']);
    } else if (_selectedMode == AgingMode.weekWise) {
      headers.addAll(['THIS W.', 'LAST W.', '3rd W.', '4TH W.', '5TH W.']);
    } else {
      headers.addAll([
        'THIS M.',
        'LAST M.',
        '3rd M.',
        '4TH M.',
        '5TH M.',
        '6TH M.',
      ]);
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Text(
              'MASTER AGING REPORT - ${DateFormat('dd-MM-yyyy').format(DateTime.now())}',
            ),
          ),
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: data.map((row) {
              final List<String> cells = [
                row['name'].toString(),
                _formatCurrency(row['balance']),
              ];
              final List<double> values = _selectedMode == AgingMode.sevenDays
                  ? row['daily']
                  : (_selectedMode == AgingMode.weekWise
                        ? row['weekly']
                        : row['monthly']);
              cells.addAll(values.map((v) => _formatCurrency(v)));
              return cells;
            }).toList(),
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8,
            ),
            cellStyle: const pw.TextStyle(fontSize: 7),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
            cellAlignment: pw.Alignment.centerRight,
            columnWidths: {0: const pw.FixedColumnWidth(100)},
            cellAlignments: {0: pw.Alignment.centerLeft},
          ),
        ],
      ),
    );

    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdf.save(),
    );
  }

  Future<void> _exportToExcel(List<Map<String, dynamic>> data) async {
    final excel = ex.Excel.createExcel();
    final ex.Sheet sheetObject = excel['Aging Report'];
    excel.delete('Sheet1');

    // Headers
    final List<ex.CellValue> headers = [
      ex.TextCellValue('PARTY NAME'),
      ex.TextCellValue('BALANCE'),
    ];
    if (_selectedMode == AgingMode.sevenDays) {
      headers.addAll([
        ex.TextCellValue('T.DAY'),
        ex.TextCellValue('YS.DAY'),
        ex.TextCellValue('3rd.DAY'),
        ex.TextCellValue('4TH.DAY'),
        ex.TextCellValue('5TH.DAY'),
        ex.TextCellValue('6TH.DAY'),
        ex.TextCellValue('7TH.DAY'),
      ]);
    } else if (_selectedMode == AgingMode.weekWise) {
      headers.addAll([
        ex.TextCellValue('THIS W.'),
        ex.TextCellValue('LAST W.'),
        ex.TextCellValue('3rd W.'),
        ex.TextCellValue('4TH W.'),
        ex.TextCellValue('5TH W.'),
      ]);
    } else {
      headers.addAll([
        ex.TextCellValue('THIS M.'),
        ex.TextCellValue('LAST M.'),
        ex.TextCellValue('3rd M.'),
        ex.TextCellValue('4TH M.'),
        ex.TextCellValue('5TH M.'),
        ex.TextCellValue('6TH M.'),
      ]);
    }
    sheetObject.appendRow(headers);

    // Data
    for (var row in data) {
      final List<ex.CellValue> cells = [
        ex.TextCellValue(row['name'].toString()),
        ex.DoubleCellValue(row['balance'].toDouble()),
      ];
      final List<double> values = _selectedMode == AgingMode.sevenDays
          ? row['daily']
          : (_selectedMode == AgingMode.weekWise
                ? row['weekly']
                : row['monthly']);
      cells.addAll(values.map((v) => ex.DoubleCellValue(v.toDouble())));
      sheetObject.appendRow(cells);
    }

    final directory = await getTemporaryDirectory();
    final path = '${directory.path}/Master_Aging_Report.xlsx';
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(excel.encode()!);

    await Share.shareXFiles([XFile(path)], text: 'Master Aging Report');
  }
}

class _MarqueeWidget extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Alignment alignment;

  const _MarqueeWidget({
    required this.text,
    required this.style,
    this.alignment = Alignment.centerLeft,
  });

  @override
  State<_MarqueeWidget> createState() => _MarqueeWidgetState();
}

class _MarqueeWidgetState extends State<_MarqueeWidget> {
  late ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startScrolling();
    });
  }

  void _startScrolling() async {
    while (mounted) {
      if (!_scrollController.hasClients) return;

      final double maxScroll = _scrollController.position.maxScrollExtent;
      if (maxScroll > 0) {
        await Future.delayed(const Duration(seconds: 2));
        if (!mounted) return;

        await _scrollController.animateTo(
          maxScroll,
          duration: Duration(milliseconds: (maxScroll * 40).toInt()),
          curve: Curves.linear,
        );

        if (!mounted) return;
        await Future.delayed(const Duration(seconds: 2));

        if (!mounted) return;
        _scrollController.jumpTo(0);
      } else {
        await Future.delayed(const Duration(seconds: 1));
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      alignment: widget.alignment,
      child: SingleChildScrollView(
        controller: _scrollController,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: Text(
          widget.text,
          style: widget.style,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
        ),
      ),
    );
  }
}
