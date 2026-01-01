import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'database_helper.dart';

// --- MODELS & ENUMS ---
enum RowStatus { Valid, PartyNotFound, ValidationError }

class StagedTransaction {
  Map<String, dynamic> data;
  RowStatus status;
  String errorMessage;
  int originalIndex;

  StagedTransaction({
    required this.data,
    required this.originalIndex,
    this.status = RowStatus.Valid,
    this.errorMessage = ''
  });
}

// --- BACKGROUND PARSING FUNCTION ---
Map<String, dynamic> _parseExcelInBackground(List<int> bytes) {
  final excel = Excel.decodeBytes(bytes);
  final sheet = excel.tables[excel.tables.keys.first]!;
  final headers = sheet.rows.first.map((cell) => cell?.value.toString().trim().toUpperCase() ?? '').toList();
  final List<Map<String, dynamic>> rows = [];

  for (var i = 1; i < sheet.maxRows; i++) {
    var row = sheet.rows[i];
    if (row.every((cell) => cell == null || cell.value == null || cell.value.toString().trim().isEmpty)) {
      continue;
    }
    Map<String, dynamic> rowData = {};
    for (var j = 0; j < headers.length; j++) {
      if (j < row.length) {
        rowData[headers[j]] = row[j]?.value;
      } else {
        rowData[headers[j]] = null;
      }
    }
    rows.add(rowData);
  }
  return {'headers': headers, 'rows': rows};
}

// --- PAGE WIDGET ---
class ExcelImportPage extends StatefulWidget {
  const ExcelImportPage({super.key});

  @override
  State<ExcelImportPage> createState() => _ExcelImportPageState();
}

class _ExcelImportPageState extends State<ExcelImportPage> {
  List<StagedTransaction> _stagedTransactions = [];
  List<String> _headers = [];
  bool _isLoading = false;
  final dbHelper = DatabaseHelper.instance;

  // --- CORE LOGIC ---
  Future<void> _pickAndParseExcel() async {
    setState(() { _isLoading = true; _stagedTransactions = []; _headers = []; });
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'xls']);
      if (result != null) {
        final bytes = await File(result.files.single.path!).readAsBytes();
        final parsedData = await compute(_parseExcelInBackground, bytes);
        final List<String> headers = parsedData['headers'];
        final List<Map<String, dynamic>> rows = parsedData['rows'];

        if (!headers.contains('PARTY NAME')) throw Exception('Missing required column: PARTY NAME');

        List<StagedTransaction> transactions = [];
        for (int i = 0; i < rows.length; i++) {
          transactions.add(StagedTransaction(data: rows[i], originalIndex: i));
        }
        await _validateAllTransactions(transactions);

        setState(() {
          _headers = headers;
          _stagedTransactions = transactions;
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red));
    }
    setState(() { _isLoading = false; });
  }

  Future<void> _validateAllTransactions(List<StagedTransaction> transactions) async {
    for (var tx in transactions) {
      await _validateSingleTransaction(tx);
    }
  }

  Future<void> _validateSingleTransaction(StagedTransaction tx) async {
    tx.status = RowStatus.Valid;
    tx.errorMessage = '';

    final dateValue = tx.data['DATE'];
    if (dateValue == null || dateValue.toString().trim().isEmpty) {
      tx.status = RowStatus.ValidationError;
      tx.errorMessage = 'Date is missing.';
      return;
    }

    final partyName = tx.data['PARTY NAME']?.toString().trim() ?? '';
    if (partyName.isEmpty) {
      tx.status = RowStatus.ValidationError;
      tx.errorMessage = 'Party name is missing.';
      return;
    }
    final partyExists = await dbHelper.findPartyByName(partyName);
    if (partyExists == null) {
      tx.status = RowStatus.PartyNotFound;
      tx.errorMessage = 'Party not found. Tap to resolve.';
    }

    const numericFields = ['AMOUNT', 'RATE', 'CBM/KG', 'CBM RATE', 'T.RATE', 'GST', 'OTHER EXPENSES', 'TOTAL DEBIT', 'CREDIT'];
    for (var field in numericFields) {
      final value = tx.data[field]?.toString() ?? '';
      if (value.isNotEmpty && double.tryParse(value) == null) {
        tx.status = RowStatus.ValidationError;
        tx.errorMessage = 'Invalid number in $field: "$value"';
        break;
      }
    }
  }

  Future<void> _handleImport() async {
    final hasErrors = _stagedTransactions.any((tx) => tx.status != RowStatus.Valid);
    if (hasErrors) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please resolve all issues before importing.'), backgroundColor: Colors.red),
      );
      return;
    }
    
    setState(() { _isLoading = true; });

    try {
      List<Map<String, dynamic>> transactionsToInsert = [];
      final Map<String, int> updatedParties = {};

      for (final stagedTx in _stagedTransactions) {
        final partyName = stagedTx.data['PARTY NAME'].toString().trim();
        final partyId = await dbHelper.findPartyByName(partyName);
        if (partyId == null) continue;
        updatedParties[partyName] = partyId;

        final double amount = double.tryParse(stagedTx.data['AMOUNT']?.toString() ?? '0') ?? 0.0;
        final double rate = double.tryParse(stagedTx.data['RATE']?.toString() ?? '0') ?? 0.0;
        final double cbmKg = double.tryParse(stagedTx.data['CBM/KG']?.toString() ?? '0') ?? 0.0;
        final double cbmRate = double.tryParse(stagedTx.data['CBM RATE']?.toString() ?? '0') ?? 0.0;
        final double gst = double.tryParse(stagedTx.data['GST']?.toString() ?? '0') ?? 0.0;
        final double otherExpenses = double.tryParse(stagedTx.data['OTHER EXPENSES']?.toString() ?? '0') ?? 0.0;
        final double credit = double.tryParse(stagedTx.data['CREDIT']?.toString() ?? '0') ?? 0.0;
        double totalDebit = double.tryParse(stagedTx.data['TOTAL DEBIT']?.toString() ?? '0') ?? 0.0;
        
        if (totalDebit == 0 && credit == 0) {
            totalDebit = (amount * rate) + (cbmKg * cbmRate) + gst + otherExpenses;
        }

        transactionsToInsert.add({
          'party_id': partyId,
          'date': stagedTx.data['DATE']?.toString(),
          'details': stagedTx.data['DETAILS'],
          'ctns': stagedTx.data['CTNS']?.toString(),
          'amount': amount,
          'rate': rate,
          'cbm_kg': cbmKg,
          'cbm_rate': cbmRate,
          't_rate': double.tryParse(stagedTx.data['T.RATE']?.toString() ?? '0'),
          'invoice_no': stagedTx.data['INVOICE NO.'],
          'gst': gst,
          'other_expenses': otherExpenses,
          'total_debit': totalDebit,
          'credit': credit,
        });
      }

      if (transactionsToInsert.isNotEmpty) {
        await dbHelper.insertBatchTransactions(transactionsToInsert);
      }

      // Generate notifications after successful import
      for (final partyEntry in updatedParties.entries) {
        final partyName = partyEntry.key.toUpperCase();
        final partyId = partyEntry.value;

        double totalDebitForParty = 0.0;
        double totalCreditForParty = 0.0;
        final partyTransactions = transactionsToInsert.where((tx) => tx['party_id'] == partyId);

        for (final tx in partyTransactions) {
            totalDebitForParty += (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
            totalCreditForParty += (tx['credit'] as num?)?.toDouble() ?? 0.0;
        }

        final netAmount = totalDebitForParty - totalCreditForParty;
        String action = netAmount >= 0 ? 'DEBITED' : 'CREDITED';
        final amountToShow = netAmount.abs();

        final finalBalance = await dbHelper.getPartyBalance(partyId);
        final notificationMessage = '₹${amountToShow.toStringAsFixed(2)} $action from import for $partyName. New Balance: ₹${finalBalance.toStringAsFixed(2)}';
        await dbHelper.addNotification(partyName, notificationMessage);
      }

      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Data imported successfully!'), backgroundColor: Colors.green));
      Navigator.pop(context, true); 

    } catch (e) {
        setState(() { _isLoading = false; });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('An error occurred during import: $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _generatePdf() async {
    final pdf = pw.Document();

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      build: (pw.Context context) => [
        pw.Header(level: 0, text: 'Staged Transactions'),
        pw.Table.fromTextArray(
          headers: _headers,
          data: _stagedTransactions.map((tx) {
            return _headers.map((h) => tx.data[h]?.toString() ?? '-').toList();
          }).toList(),
        ),
      ],
    ));

    await Printing.layoutPdf(onLayout: (PdfPageFormat format) async => pdf.save());
  }

   Future<void> _showResolveDialog(StagedTransaction tx) async {
    if (tx.status == RowStatus.ValidationError) {
      _showEditDialog(tx, isError: true);
    } else if (tx.status == RowStatus.PartyNotFound) {
      _showPartyNotFoundDialog(tx);
    }
  }

  Future<void> _showPartyNotFoundDialog(StagedTransaction tx) async {
    final partyName = tx.data['PARTY NAME']?.toString().trim() ?? '';
    await showDialog(context: context, builder: (context) => AlertDialog(
      title: const Text('Resolve Party'),
      content: Text('Party "$partyName" not found.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          child: const Text('Create New Party'),
          onPressed: () async {
            await dbHelper.createParty(partyName);
            for (var otherTx in _stagedTransactions) {
              if (otherTx.data['PARTY NAME']?.toString().trim() == partyName) {
                await _validateSingleTransaction(otherTx);
              }
            }
            setState(() {});
            Navigator.pop(context);
          },
        ),
        TextButton(
          child: const Text('Edit'),
          onPressed: () {
            Navigator.pop(context);
            _showEditDialog(tx);
          },
        ),
      ],
    ));
  }

  Future<void> _showEditDialog(StagedTransaction tx, {bool isError = false}) async {
    Map<String, TextEditingController> controllers = {};
    _headers.forEach((header) {
      controllers[header] = TextEditingController(text: tx.data[header]?.toString() ?? '');
    });

    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isError ? 'Resolve Error' : 'Edit Row #${tx.originalIndex + 2}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _headers.map((header) {
              return TextFormField(
                controller: controllers[header],
                decoration: InputDecoration(labelText: header),
                textCapitalization: TextCapitalization.characters,
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              setState(() {
                _headers.forEach((header) {
                  tx.data[header] = controllers[header]!.text;
                });
              });
              await _validateSingleTransaction(tx);
              setState(() {});
              Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // --- UI WIDGETS ---
  @override
  Widget build(BuildContext context) {
    final bool hasErrors = _stagedTransactions.any((tx) => tx.status != RowStatus.Valid);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Excel Import Staging'),
        actions: [
          if (_stagedTransactions.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Preview as PDF',
              onPressed: _generatePdf,
            ),
          if (_stagedTransactions.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.check_circle_outline),
              tooltip: 'Import All',
              onPressed: hasErrors ? null : _handleImport,
              color: hasErrors ? Colors.grey : Colors.green,
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton.icon(
              icon: const Icon(Icons.file_upload),
              label: const Text('Select Excel File'),
              onPressed: _isLoading ? null : _pickAndParseExcel,
              style: ElevatedButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
            ),
          ),
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: _stagedTransactions.isEmpty
                ? const Center(child: Text('Please select an Excel file to begin.'))
                : ListView.builder(
                    itemCount: _stagedTransactions.length,
                    itemBuilder: (context, index) {
                      final tx = _stagedTransactions[index];
                      return Card(
                        color: _getRowColor(tx.status),
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: ExpansionTile(
                           title: Text((tx.data['PARTY NAME'] ?? 'No Party Name').toString().toUpperCase()),
                           subtitle: Text((tx.data['DETAILS'] ?? 'No details').toString().toUpperCase()),
                           trailing: tx.status == RowStatus.Valid 
                               ? const Icon(Icons.check_circle, color: Colors.green)
                               : IconButton(
                                  icon: const Icon(Icons.error, color: Colors.red),
                                  tooltip: 'Resolve Issue',
                                  onPressed: () => _showResolveDialog(tx),
                                ),
                           children: <Widget>[
                             const Divider(),
                             Padding(
                               padding: const EdgeInsets.all(16.0),
                               child: _buildExpandedDetails(tx), 
                             )
                           ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Color _getRowColor(RowStatus status) {
    switch (status) {
      case RowStatus.Valid: return Colors.white;
      case RowStatus.PartyNotFound: return Colors.yellow.shade100;
      case RowStatus.ValidationError: return Colors.red.shade100;
    }
  }

  Widget _buildExpandedDetails(StagedTransaction tx) {
    String formattedDate = '-';
    final rawDate = tx.data['DATE'];
    if (rawDate != null) {
      if (rawDate is DateTime) {
        formattedDate = DateFormat('dd-MM-yyyy').format(rawDate);
      } else {
        try {
          formattedDate = DateFormat('dd-MM-yyyy').format(DateTime.parse(rawDate.toString()));
        } catch(e) {
          formattedDate = rawDate.toString();
        }
      }
    }

    return Column(
      children: _headers.where((h) => h != 'PARTY NAME' && h != 'DETAILS').map((header) {
         return Padding(
           padding: const EdgeInsets.symmetric(vertical: 4.0),
           child: Row(
             mainAxisAlignment: MainAxisAlignment.spaceBetween,
             children: [
               Text(header, style: const TextStyle(color: Colors.grey)),
               Text(
                (header == 'DATE' ? formattedDate : (tx.data[header]?.toString() ?? '-')).toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
             ],
           ),
         );
      }).toList(),
    );
  }
}
