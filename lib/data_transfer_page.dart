import 'package:flutter/material.dart';
import 'database_helper.dart';
import 'package:flutter/foundation.dart';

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
    'DATE',
    'DETAILS',
    'CTNS',
    'AMOUNT',
    'RATE',
    'CBM/KG',
    'CBM/KG RATE',
    'T.RATE',
    'INVOICE NO.',
    'GST',
    'OTHER EXPENSES',
    'TOTAL DEBIT',
    'CREDIT',
    'SHEET NAME',
  ];

  @override
  void initState() {
    super.initState();
    // Simplified for demo - In production this comes from Excel file
    transactions = [
      {
        'DATE': '27-11-2025',
        'DETAILS': 'NET',
        'OTHER EXPENSES': '24000.00',
        'SHEET NAME': 'V2',
      },
      {
        'DATE': '25-12-2025',
        'CTNS': '14',
        'AMOUNT': '144.38',
        'RATE': '13.15',
        'CBM/KG': '1.54',
        'SHEET NAME': 'V2',
      },
    ];
  }

  /// HEAVY COMPUTATION ISOLATE
  static List<Map<String, dynamic>> prepareBatch(
    List<Map<String, String>> rawData,
    Map<String, int> partyMap,
  ) {
    final List<Map<String, dynamic>> results = [];
    for (final txData in rawData) {
      final partyName = txData['SHEET NAME'];
      if (partyName == null || partyName.isEmpty) continue;

      final int? partyId = partyMap[partyName];
      if (partyId == null) continue;

      final double amount = double.tryParse(txData['AMOUNT'] ?? '0') ?? 0.0;
      final double rate = double.tryParse(txData['RATE'] ?? '0') ?? 0.0;
      final double cbmKg = double.tryParse(txData['CBM/KG'] ?? '0') ?? 0.0;
      final double cbmRate =
          double.tryParse(txData['CBM/KG RATE'] ?? '0') ?? 0.0;
      final double gst = double.tryParse(txData['GST'] ?? '0') ?? 0.0;
      final double otherExpenses =
          double.tryParse(txData['OTHER EXPENSES'] ?? '0') ?? 0.0;
      final double credit = double.tryParse(txData['CREDIT'] ?? '0') ?? 0.0;

      double totalDebit = double.tryParse(txData['TOTAL DEBIT'] ?? '0') ?? 0.0;
      if (totalDebit == 0 && credit == 0) {
        totalDebit = (amount * rate) + (cbmKg * cbmRate) + gst + otherExpenses;
      }

      results.add({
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
      });
    }
    return results;
  }

  Future<void> _transferData() async {
    setState(() {
      _isLoading = true;
    });

    try {
      // 1. Fetch parties on Main Thread (Small DB call)
      final allParties = await dbHelper.getParties();
      final Map<String, int> partyIdMap = {
        for (var p in allParties)
          p['name'].toString().toUpperCase(): p['id'] as int,
      };

      // 2. RUN ISOLATE: Heavy parsing and map building
      final List<Map<String, dynamic>> toInsert = await compute(
        (data) => prepareBatch(
          data['raw'] as List<Map<String, String>>,
          data['map'] as Map<String, int>,
        ),
        {'raw': transactions, 'map': partyIdMap},
      );

      // 3. BULK DB INSERT: Handled by Optimized DatabaseHelper
      if (toInsert.isNotEmpty) {
        await dbHelper.bulkInsertTransactions(toInsert);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Data transferred successfully!'),
            backgroundColor: Colors.green,
          ),
        );
        setState(() {
          transactions.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Data Transfer Sheet'),
        actions: [
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: CircularProgressIndicator(color: Colors.white),
            )
          else
            IconButton(
              icon: const Icon(Icons.send_and_archive),
              tooltip: 'Transfer Data to Account Sheet',
              onPressed: _transferData,
            ),
        ],
      ),
      body: transactions.isEmpty
          ? const Center(child: Text('No data to transfer.'))
          : SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 80),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: columns
                      .map((c) => DataColumn(label: Text(c)))
                      .toList(),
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
