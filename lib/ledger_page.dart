import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'database_helper.dart';
import 'number_formatting.dart';

class LedgerPage extends StatefulWidget {
  final String partyName;
  const LedgerPage({super.key, required this.partyName});

  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  final DatabaseHelper dbHelper = DatabaseHelper.instance;
  final ScrollController _scrollController = ScrollController();
  bool _isAppBarCollapsed = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final bool isCollapsed =
        _scrollController.hasClients &&
        _scrollController.offset > (200 - kToolbarHeight);
    if (isCollapsed != _isAppBarCollapsed) {
      setState(() {
        _isAppBarCollapsed = isCollapsed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<int?>(
      future: dbHelper.findPartyByName(widget.partyName),
      builder: (context, partySnap) {
        if (!partySnap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final partyId = partySnap.data!;

        return Scaffold(
          body: StreamBuilder<List<Map<String, dynamic>>>(
            stream: dbHelper.getTransactionsStream(partyId),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final transactions = snapshot.data ?? [];

              return CustomScrollView(
                controller: _scrollController,
                slivers: [
                  _buildStickyHeader(),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: _buildTransactionsTable(transactions),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildStickyHeader() {
    return SliverAppBar(
      expandedHeight: 200.0,
      pinned: true,
      elevation: 0,
      backgroundColor: const Color(0xFF1A237E),
      flexibleSpace: FlexibleSpaceBar(
        title: AnimatedOpacity(
          opacity: _isAppBarCollapsed ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: Text(
            widget.partyName,
            style: const TextStyle(color: Colors.white, fontSize: 18),
          ),
        ),
        background: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1A237E), Color(0xFF3949AB)],
            ),
          ),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  widget.partyName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'LEDGER STATEMENT',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransactionsTable(List<Map<String, dynamic>> transactions) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columnSpacing: 20,
        headingRowColor: WidgetStateProperty.all(Colors.grey[200]),
        columns: const [
          DataColumn(
            label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          DataColumn(
            label: Text(
              'Details',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          DataColumn(
            label: Text('Debit', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          DataColumn(
            label: Text(
              'Credit',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          DataColumn(
            label: Text(
              'Balance',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
        rows: transactions.map((tx) {
          final debit = tx['total_debit'] ?? 0.0;
          final credit = tx['credit'] ?? 0.0;
          return DataRow(
            cells: [
              DataCell(
                Text(
                  tx['date'] != null
                      ? DateFormat(
                          'dd/MM/yy',
                        ).format(DateTime.parse(tx['date']))
                      : '-',
                ),
              ),
              DataCell(
                SizedBox(
                  width: 150,
                  child: Text(tx['details'] ?? '-', softWrap: true),
                ),
              ),
              DataCell(
                Text(
                  formatAmountDisplay(debit),
                  style: const TextStyle(color: Colors.red),
                ),
              ),
              DataCell(
                Text(
                  formatAmountDisplay(credit),
                  style: const TextStyle(color: Colors.green),
                ),
              ),
              const DataCell(
                Text('0.00'),
              ), // Logic for running balance can be added here
            ],
          );
        }).toList(),
      ),
    );
  }
}
