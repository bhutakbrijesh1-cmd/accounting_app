import 'package:digital_accounts/add_transaction_page.dart';
import 'package:digital_accounts/database_helper.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class PartyDetailsPage extends StatefulWidget {
  final String partyName;

  const PartyDetailsPage({super.key, required this.partyName});

  @override
  _PartyDetailsPageState createState() => _PartyDetailsPageState();
}

class _PartyDetailsPageState extends State<PartyDetailsPage> {
  late Future<Map<String, dynamic>> _partyDataFuture;
  int? _expandedTxId;

  @override
  void initState() {
    super.initState();
    _partyDataFuture = _fetchPartyData();
  }

  Future<Map<String, dynamic>> _fetchPartyData() async {
    final dbHelper = DatabaseHelper.instance;
    final partyId = await dbHelper.findPartyByName(widget.partyName);
    if (partyId == null) {
      return {
        'id': null,
        'transactions': [],
        'total_debit': 0.0,
        'total_credit': 0.0,
        'balance': 0.0,
      };
    }

    final transactions = await dbHelper.getTransactionsForParty(partyId);
    double totalDebit = 0;
    double totalCredit = 0;
    double runningBalance = 0;

    final transactionsWithBalance = transactions.map((tx) {
      final newTx = Map<String, dynamic>.from(tx);
      final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
      final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
      totalDebit += debit;
      totalCredit += credit;
      runningBalance += (debit - credit);
      newTx['running_balance'] = runningBalance;
      return newTx;
    }).toList();

    return {
      'id': partyId,
      'transactions': transactionsWithBalance,
      'total_debit': totalDebit,
      'total_credit': totalCredit,
      'balance': runningBalance,
    };
  }

  void _refreshData() {
    setState(() {
      _expandedTxId = null; 
      _partyDataFuture = _fetchPartyData();
    });
  }

  Future<void> _deleteTransaction(int txId) async {
    bool? confirm = await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: const Text('Are you sure you want to delete this transaction?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );

    if (confirm == true) {
      await DatabaseHelper.instance.deleteTransaction(txId);
      _refreshData();
    }
  }

  Future<void> _editTransaction(Map<String, dynamic> transaction) async {
    final txDataForEdit = Map<String, dynamic>.from(transaction);
    txDataForEdit['party_name'] = widget.partyName;

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddTransactionPage(transaction: txDataForEdit),
      ),
    );

    if (result == true) {
      _refreshData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 1,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.partyName, style: const TextStyle(color: Colors.black)),
        actions: [
          IconButton(icon: const Icon(Icons.filter_list, color: Colors.black54), tooltip: 'Filter', onPressed: () {}),
          IconButton(icon: const Icon(Icons.delete_outline, color: Colors.black54), tooltip: 'Delete Party', onPressed: () {}),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _partyDataFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          } else if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }

          final partyData = snapshot.data!;
          final totalDebit = partyData['total_debit'] as double;
          final totalCredit = partyData['total_credit'] as double;
          final balance = partyData['balance'] as double;
          final transactions = partyData['transactions'] as List<Map<String, dynamic>>;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSummarySection(totalDebit, totalCredit, balance),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
                child: Text('Transactions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
              if (transactions.isEmpty)
                const Expanded(child: Center(child: Text('No transactions for this party.')))
              else
                Expanded(child: _buildTransactionsList(transactions)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSummarySection(double totalDebit, double totalCredit, double balance) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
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

  Widget _buildTransactionsList(List<Map<String, dynamic>> transactions) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      itemCount: transactions.length,
      itemBuilder: (context, index) {
        final tx = transactions[transactions.length - 1 - index]; // Show latest first
        final isExpanded = tx['id'] == _expandedTxId;

        return Card(
          margin: const EdgeInsets.only(bottom: 12.0),
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() {
                _expandedTxId = isExpanded ? null : tx['id'];
              });
            },
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildCollapsedCard(tx),
                  if (isExpanded) _buildExpandedDetails(tx),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCollapsedCard(Map<String, dynamic> tx) {
    final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
    final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
    final amount = credit > 0 ? credit : debit;
    final isCredit = credit > 0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx['details'] ?? 'No Details', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 4),
            Text(tx['date'] != null ? DateFormat.yMMMd().format(DateTime.parse(tx['date'])) : 'No Date', style: const TextStyle(color: Colors.grey)),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${isCredit ? '+' : '-'} ${amount.toStringAsFixed(2)}',
              style: TextStyle(color: isCredit ? Colors.green : Colors.red, fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text('Bal: ${tx['running_balance'].toStringAsFixed(2)}', style: const TextStyle(color: Colors.grey)),
          ],
        ),
      ],
    );
  }

  Widget _buildExpandedDetails(Map<String, dynamic> tx) {
    final detailsToShow = {
      'Invoice No.': tx['invoice_no'],
      'CTNS': tx['ctns'],
      'Amount': tx['amount'],
      'Rate': tx['rate'],
      'T.Rate': tx['t_rate'],
      'CBM/KG': tx['cbm_kg'],
      'CBM Rate': tx['cbm_rate'],
      'GST': tx['gst'],
      'Other Expenses': tx['other_expenses'],
    };
    
    final validDetails = Map.fromEntries(detailsToShow.entries.where((entry) => entry.value != null && entry.value.toString().isNotEmpty && entry.value.toString() != '0.0'));
    final isCreditEntry = (tx['credit'] as num? ?? 0) > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        if (isCreditEntry)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text('This is a credit entry.', style: TextStyle(color: Colors.grey[600], fontStyle: FontStyle.italic)),
            ),
          )
        else if (validDetails.isNotEmpty)
          ...validDetails.entries.map((entry) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(entry.key, style: TextStyle(color: Colors.grey[600])),
                  Text(entry.value.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            );
          }),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => _editTransaction(tx), child: const Text('EDIT')),
            const SizedBox(width: 8),
            TextButton(onPressed: () => _deleteTransaction(tx['id']), child: const Text('DELETE', style: TextStyle(color: Colors.red))),
          ],
        ),
      ],
    );
  }
}
