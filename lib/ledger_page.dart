import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'database_helper.dart';
import 'add_transaction_page.dart'; // Import the AddTransactionPage

class LedgerPage extends StatefulWidget {
  final int partyId;
  final String partyName;

  const LedgerPage({super.key, required this.partyId, required this.partyName});

  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  final dbHelper = DatabaseHelper.instance;
  late Future<List<Map<String, dynamic>>> _transactionsFuture;
  bool _isVerticalView = true;
  DateTime? _startDate;
  DateTime? _endDate;
  late String _currentPartyName;
  bool _nameChanged = false;

  @override
  void initState() {
    super.initState();
    _currentPartyName = widget.partyName;
    _refreshTransactions();
  }

  void _refreshTransactions() {
    setState(() {
      _transactionsFuture = dbHelper.getTransactionsForParty(widget.partyId, startDate: _startDate, endDate: _endDate);
    });
  }

  Future<void> _navigateToEditTransaction(Map<String, dynamic> transaction) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddTransactionPage(transaction: transaction), // Pass transaction to edit
      ),
    );
    if (result == true) {
      _refreshTransactions();
    }
  }

  Future<void> _deleteTransaction(int transactionId) async {
    bool? confirmDelete = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm Delete'),
        content: const Text('Are you sure you want to delete this transaction?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );

    if (confirmDelete == true) {
      await dbHelper.deleteTransaction(transactionId);
      _refreshTransactions();
    }
  }

  // ... (other methods like _showEditPartyDialog, _showFilterDialog, etc. remain the same) ...
  Future<void> _showEditPartyDialog() async {
    final editController = TextEditingController(text: _currentPartyName);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Party Name'),
        content: TextField(
          controller: editController,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Enter new name'),
          textCapitalization: TextCapitalization.characters,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              if (editController.text.trim().isNotEmpty) {
                Navigator.pop(context, editController.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != _currentPartyName) {
      await dbHelper.updatePartyName(widget.partyId, newName);
      setState(() {
        _currentPartyName = newName;
        _nameChanged = true;
      });
    }
  }

  Future<void> _showFilterDialog() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2101),
      initialDateRange: _startDate != null && _endDate != null
          ? DateTimeRange(start: _startDate!, end: _endDate!)
          : null,
    );

    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
      _refreshTransactions();
    }
  }

  void _clearFilter() {
    setState(() {
      _startDate = null;
      _endDate = null;
    });
    _refreshTransactions();
  }


  @override
  Widget build(BuildContext context) {
    return WillPopScope(
       onWillPop: () async {
        Navigator.pop(context, _nameChanged);
        return false;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF5F5F5),
        appBar: AppBar(
           leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.black),
            onPressed: () => Navigator.pop(context, _nameChanged),
          ),
          title: GestureDetector(
            onLongPress: _showEditPartyDialog,
            child: Text(_currentPartyName, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          centerTitle: true,
          backgroundColor: Colors.white,
          elevation: 1,
          foregroundColor: Colors.black,
          actions: [
            IconButton(tooltip: 'Filter by Date', icon: const Icon(Icons.filter_list), onPressed: _showFilterDialog),
            IconButton(tooltip: 'Toggle View', icon: Icon(_isVerticalView ? Icons.table_chart_outlined : Icons.view_list_outlined), onPressed: () => setState(() => _isVerticalView = !_isVerticalView)),
          ],
        ),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: _transactionsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!snapshot.hasData || snapshot.data!.isEmpty) {
              return const Center(child: Text('No transactions found for the selected filter.'));
            }

            final transactions = _calculateRunningBalance(snapshot.data!);
            final totals = _calculateTotals(transactions);

            return Column(
              children: [
                if (_startDate != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                    child: Chip(
                      label: Text('Filter: ${DateFormat.yMMMd().format(_startDate!)} - ${DateFormat.yMMMd().format(_endDate!)}'),
                      onDeleted: _clearFilter,
                    ),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      _buildLedgerSummaryCard(totals['totalDebit']!, totals['totalCredit']!, totals['balance']!),
                      if (_isVerticalView)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Text('Transactions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        ),
                      _isVerticalView
                        ? _buildTransactionList(transactions)
                        : _buildTransactionTable(transactions),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ... (other build methods remain the same) ...
  List<Map<String, dynamic>> _calculateRunningBalance(List<Map<String, dynamic>> transactions) {
    double runningBalance = 0;
    return transactions.map((tx) {
      final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
      final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
      runningBalance += debit - credit;
      var mutableTx = Map<String, dynamic>.from(tx);
      mutableTx['balance'] = runningBalance;
      return mutableTx;
    }).toList();
  }

  Map<String, double> _calculateTotals(List<Map<String, dynamic>> transactions) {
    double totalDebit = 0;
    double totalCredit = 0;
    for (var tx in transactions) {
      totalDebit += (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
      totalCredit += (tx['credit'] as num?)?.toDouble() ?? 0.0;
    }
    return {
      'totalDebit': totalDebit,
      'totalCredit': totalCredit,
      'balance': totalDebit - totalCredit,
    };
  }

  Widget _buildLedgerSummaryCard(double totalDebit, double totalCredit, double balance) {
    return Card(
      margin: const EdgeInsets.all(16.0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 4,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            colors: [Color(0xFF005AA7), Color(0xFFFFFDE4)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Final Balance', style: TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 8),
            Text(
              '₹ ${balance.toStringAsFixed(2)}',
              style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold),
            ),
            const Divider(color: Colors.white54, height: 30),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildBalanceDetail('Total Debit', '₹ ${totalDebit.toStringAsFixed(2)}', Colors.red.shade300),
                _buildBalanceDetail('Total Credit', '₹ ${totalCredit.toStringAsFixed(2)}', Colors.green.shade300),
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget _buildBalanceDetail(String title, String amount, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(color: Colors.white70, fontSize: 14)),
        Text(amount, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 18)),
      ],
    );
  }

  Widget _buildTransactionList(List<Map<String, dynamic>> transactions) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      itemCount: transactions.length,
      itemBuilder: (context, index) {
        final tx = transactions[index];
        final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
        final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
        final bool isDebitEntry = debit > 0;
        final date = DateTime.tryParse(tx['date'] ?? '');
        final double balance = tx['balance'] as double;

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ExpansionTile(
            title: Text((tx['details'] ?? 'No Details').toString().toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(date != null ? DateFormat.yMMMd().format(date) : 'No Date'),
            trailing: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${isDebitEntry ? '- ' : '+ '}${isDebitEntry ? debit.toStringAsFixed(2) : credit.toStringAsFixed(2)}',
                  style: TextStyle(color: isDebitEntry ? Colors.red : Colors.green, fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text('Bal: ${balance.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ),
            children: <Widget>[
              const Divider(),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: _buildExpandedDetails(tx),
              ),
              ButtonBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => _navigateToEditTransaction(tx), child: const Text('EDIT')),
                  TextButton(onPressed: () => _deleteTransaction(tx['id']), child: const Text('DELETE', style: TextStyle(color: Colors.red))),
                ],
              )
            ],
          ),
        );
      },
    );
  }

  Widget _buildExpandedDetails(Map<String, dynamic> tx) {
    // ... (rest of the _buildExpandedDetails method remains the same) ...
    final bool isCredit = ((tx['credit'] as num?)?.toDouble() ?? 0.0) > 0;

    if (isCredit) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8.0),
          child: Text('This is a credit entry.', style: TextStyle(color: Colors.grey, fontStyle: FontStyle.italic)),
        ),
      );
    }

    return Column(
      children: [
        _detailRow('Invoice No.', tx['invoice_no']?.toString()),
        _detailRow('CTNS', tx['ctns']?.toString()),
        _detailRow('Amount', tx['amount']?.toString()),
        _detailRow('Rate', tx['rate']?.toString()),
        _detailRow('T.Rate', tx['t_rate']?.toString()),
        _detailRow('CBM/KG', tx['cbm_kg']?.toString()),
        _detailRow('CBM Rate', tx['cbm_rate']?.toString()),
        _detailRow('GST', tx['gst']?.toString()),
        _detailRow('Other Expenses', tx['other_expenses']?.toString()),
      ],
    );
  }

  Widget _detailRow(String title, String? value) {
    final displayValue = (value == null || value.isEmpty || value == '0.0' || value == '0') ? '-' : value.toUpperCase();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: const TextStyle(color: Colors.grey)),
          Text(displayValue, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildTransactionTable(List<Map<String, dynamic>> transactions) {
    final columns = [
      'DATE', 'DETAILS', 'CTNS', 'AMOUNT', 'RATE', 'CBM/KG', 'CBM RATE',
      'T.RATE', 'INVOICE NO.', 'GST', 'OTHER EXPENSES', 'DEBIT', 'CREDIT', 'BALANCE', 'ACTIONS'
    ];

    String formatValue(dynamic value) {
      if (value == null) return '-';
      if (value is double) {
        if (value == 0.0) return '-';
        return value.toStringAsFixed(2);
      }
      if (value.toString().isEmpty) return '-';
      return value.toString().toUpperCase();
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columnSpacing: 25,
        headingRowColor: MaterialStateProperty.all(Colors.grey.shade200),
        headingTextStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: Colors.grey.shade800,
        ),
        columns: columns.map((c) => DataColumn(label: Text(c))).toList(),
        rows: transactions.map((tx) {
          final date = DateTime.tryParse(tx['date'] ?? '');
          final double balance = tx['balance'] as double;
          return DataRow(
            cells: [
              DataCell(Text(date != null ? DateFormat('dd-MM-yy').format(date) : '-')),
              DataCell(Text(formatValue(tx['details']))),
              DataCell(Text(formatValue(tx['ctns']))),
              DataCell(Text(formatValue(tx['amount']))),
              DataCell(Text(formatValue(tx['rate']))),
              DataCell(Text(formatValue(tx['cbm_kg']))),
              DataCell(Text(formatValue(tx['cbm_rate']))),
              DataCell(Text(formatValue(tx['t_rate']))),
              DataCell(Text(formatValue(tx['invoice_no']))),
              DataCell(Text(formatValue(tx['gst']))),
              DataCell(Text(formatValue(tx['other_expenses']))),
              DataCell(Text(formatValue(tx['total_debit']))),
              DataCell(Text(formatValue(tx['credit']))),
              DataCell(Text(balance.toStringAsFixed(2))),
              DataCell(PopupMenuButton(
                itemBuilder: (context) => [
                  PopupMenuItem(child: const Text('Edit'), onTap: () => _navigateToEditTransaction(tx)),
                  PopupMenuItem(child: const Text('Delete', style: TextStyle(color: Colors.red)), onTap: () => _deleteTransaction(tx['id']))
                ],
              )),
            ],
          );
        }).toList(),
      ),
    );
  }
}
