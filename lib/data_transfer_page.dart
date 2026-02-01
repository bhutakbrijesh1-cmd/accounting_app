import 'package:flutter/material.dart';
import 'database_helper.dart';

class DataTransferPage extends StatefulWidget {
  const DataTransferPage({super.key});

  @override
  State<DataTransferPage> createState() => _DataTransferPageState();
}

class _DataTransferPageState extends State<DataTransferPage> {
  final dbHelper = DatabaseHelper.instance;
  late List<Map<String, String>> transactions;
  bool _isLoading = false;

  final columns = [
    'DATE', 'DETAILS', 'CTNS', 'AMOUNT', 'RATE', 'CBM/KG', 'CBM/KG RATE', 
    'T.RATE', 'INVOICE NO.', 'GST', 'OTHER EXPENSES', 'TOTAL DEBIT', 'CREDIT', 'SHEET NAME'
  ];

  @override
  void initState() {
    super.initState();
    // This data mirrors your Excel data transfer sheet
    transactions = [
      {'DATE': '27-11-2025', 'DETAILS': 'NET', 'OTHER EXPENSES': '24000.00', 'SHEET NAME': 'V2'},
      {'DATE': '27-11-2025', 'DETAILS': 'KOTAK RTGS', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '28-11-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '1000.00', 'SHEET NAME': 'V2'},
      {'DATE': '04-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '1000.00', 'SHEET NAME': 'V2'},
      {'DATE': '06-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '10-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '1000.00', 'SHEET NAME': 'V2'},
      {'DATE': '11-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '1500.00', 'SHEET NAME': 'V2'},
      {'DATE': '13-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '16-12-2025', 'DETAILS': 'KOTAK RTGS', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '18-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '22-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '23-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '24-12-2025', 'DETAILS': 'PAYMENT', 'CREDIT': '500.00', 'SHEET NAME': 'V2'},
      {'DATE': '25-12-2025', 'CTNS': '14', 'AMOUNT': '144.38', 'RATE': '13.15', 'CBM/KG': '1.54', 'CBM/KG RATE': '350.00', 'T.RATE': '13.15', 'INVOICE NO.': '2148', 'GST': '13.44', 'SHEET NAME': 'V2'},
    ];
  }

  Future<void> _transferData() async {
    setState(() { _isLoading = true; });

    for (final txData in transactions) {
      final partyName = txData['SHEET NAME'];
      if (partyName == null || partyName.isEmpty) continue;

      // 1. Find or create party and get ID
      final partyId = await dbHelper.findOrCreateParty(partyName);

      // 2. Prepare transaction data
      final double amount = double.tryParse(txData['AMOUNT'] ?? '0') ?? 0.0;
      final double rate = double.tryParse(txData['RATE'] ?? '0') ?? 0.0;
      final double cbmKg = double.tryParse(txData['CBM/KG'] ?? '0') ?? 0.0;
      final double cbmRate = double.tryParse(txData['CBM/KG RATE'] ?? '0') ?? 0.0;
      final double gst = double.tryParse(txData['GST'] ?? '0') ?? 0.0;
      final double otherExpenses = double.tryParse(txData['OTHER EXPENSES'] ?? '0') ?? 0.0;
      final double credit = double.tryParse(txData['CREDIT'] ?? '0') ?? 0.0;
      
      double totalDebit = double.tryParse(txData['TOTAL DEBIT'] ?? '0') ?? 0.0;

      // 3. Apply the formula if DEBIT is not pre-filled
      if (totalDebit == 0 && credit == 0) {
        totalDebit = (amount * rate) + (cbmKg * cbmRate) + gst + otherExpenses;
      }

      final dbTransaction = {
        'party_id': partyId,
        'date': txData['DATE'],
        'details': txData['DETAILS'],
        'ctns': double.tryParse(txData['CTNS'] ?? '0'),
        'amount': amount,
        'rate': rate,
        'cbm_kg': cbmKg,
        'cbm_rate': cbmRate,
        't_rate': double.tryParse(txData['T.RATE'] ?? '0'),
        'invoice_no': txData['INVOICE NO.'],
        'gst': gst,
        'other_expenses': otherExpenses,
        'total_debit': totalDebit,
        'credit': credit,
      };

      // 4. Insert into database
      await dbHelper.insertTransaction(dbTransaction);
    }

    setState(() { _isLoading = false; });
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Data transferred successfully!'), backgroundColor: Colors.green),
    );
    
    // Clear the list after transfer
    setState(() {
      transactions.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Data Transfer Sheet'),
        actions: [
          if (_isLoading)
            const Padding(padding: EdgeInsets.all(16.0), child: CircularProgressIndicator(color: Colors.white))
          else
            IconButton(
              icon: const Icon(Icons.send_and_archive),
              tooltip: 'Transfer Data to Account Sheet',
              onPressed: _transferData,
            )
        ],
      ),
      body: transactions.isEmpty
          ? const Center(child: Text('No data to transfer.'))
          : SingleChildScrollView(
              scrollDirection: Axis.vertical,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: columns.map((c) => DataColumn(label: Text(c))).toList(),
                  rows: transactions.map((tx) {
                    return DataRow(
                      cells: columns.map((colName) {
                        return DataCell(Text(tx[colName] ?? '-'));
                      }).toList(),
                    );
                  }).toList(),
                ),
              ),
            ),
    );
  }
}
