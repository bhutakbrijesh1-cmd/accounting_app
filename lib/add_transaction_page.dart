import 'package:flutter/material.dart';
import 'database_helper.dart';

class AddTransactionPage extends StatefulWidget {
  final Map<String, dynamic>? transaction;

  const AddTransactionPage({super.key, this.transaction});

  @override
  State<AddTransactionPage> createState() => _AddTransactionPageState();
}

class _AddTransactionPageState extends State<AddTransactionPage> {
  final _formKey = GlobalKey<FormState>();
  final dbHelper = DatabaseHelper.instance;
  bool _isLoading = false;
  int? _editingId;

  final _partyNameController = TextEditingController();
  final _detailsController = TextEditingController();
  final _creditAmountController = TextEditingController();
  final _ctnsController = TextEditingController();
  final _amountController = TextEditingController();
  final _rateController = TextEditingController();
  final _cbmkgController = TextEditingController();
  final _cbmRateController = TextEditingController();
  final _tRateController = TextEditingController();
  final _invoiceController = TextEditingController();
  final _gstController = TextEditingController();
  final _otherExpensesController = TextEditingController();

  bool _isDebit = true;
  DateTime _selectedDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.transaction != null) {
      _editingId = widget.transaction!['id'];
      _partyNameController.text = widget.transaction!['party_name'] ?? '';
      _detailsController.text = widget.transaction!['details'] ?? '';
      _ctnsController.text = widget.transaction!['ctns']?.toString() ?? '';
      _amountController.text = widget.transaction!['amount']?.toString() ?? '';
      _rateController.text = widget.transaction!['rate']?.toString() ?? '';
      _cbmkgController.text = widget.transaction!['cbm_kg']?.toString() ?? '';
      _cbmRateController.text = widget.transaction!['cbm_rate']?.toString() ?? '';
      _tRateController.text = widget.transaction!['t_rate']?.toString() ?? '';
      _invoiceController.text = widget.transaction!['invoice_no'] ?? '';
      _gstController.text = widget.transaction!['gst']?.toString() ?? '';
      _otherExpensesController.text = widget.transaction!['other_expenses']?.toString() ?? '';
      
      final credit = (widget.transaction!['credit'] as num?)?.toDouble() ?? 0.0;
      if (credit > 0) {
        _isDebit = false;
        _creditAmountController.text = credit.toString();
      }

      if (widget.transaction!['date'] != null) {
        _selectedDate = DateTime.parse(widget.transaction!['date']);
      }
    }
  }

  Future<void> _saveTransaction() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() { _isLoading = true; });

    try {
      final partyName = _partyNameController.text.trim();
      int? partyId;
      
      if (_editingId != null) {
          partyId = widget.transaction!['party_id'];
      } else {
          partyId = await dbHelper.findPartyByName(partyName);
          if (partyId == null) {
            bool? createNew = await showDialog<bool>(
              context: context,
              builder: (BuildContext context) => AlertDialog(
                title: const Text('Confirm Party'),
                content: Text('Party "$partyName" not found. Create a new party?'),
                actions: <Widget>[
                  TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create')),
                ],
              ),
            );
            if (createNew == true) {
              partyId = await dbHelper.createParty(partyName);
            } else {
              return; // User cancelled party creation
            }
          }
      }

      double totalDebit = 0;
      double credit = 0;

      if (_isDebit) {
        final double amount = double.tryParse(_amountController.text) ?? 0.0;
        final double rate = double.tryParse(_rateController.text) ?? 0.0;
        final double cbmKg = double.tryParse(_cbmkgController.text) ?? 0.0;
        final double cbmRate = double.tryParse(_cbmRateController.text) ?? 0.0;
        final double gst = double.tryParse(_gstController.text) ?? 0.0;
        final double otherExpenses = double.tryParse(_otherExpensesController.text) ?? 0.0;
        totalDebit = (amount * rate) + (cbmKg * cbmRate) + gst + otherExpenses;
      } else {
        credit = double.tryParse(_creditAmountController.text) ?? 0.0;
      }

      final transactionData = {
        'party_id': partyId,
        'date': _selectedDate.toIso8601String(),
        'details': _detailsController.text,
        'ctns': _ctnsController.text,
        'amount': double.tryParse(_amountController.text),
        'rate': double.tryParse(_rateController.text),
        'cbm_kg': double.tryParse(_cbmkgController.text),
        'cbm_rate': double.tryParse(_cbmRateController.text),
        't_rate': double.tryParse(_tRateController.text),
        'invoice_no': _invoiceController.text,
        'gst': double.tryParse(_gstController.text),
        'other_expenses': double.tryParse(_otherExpensesController.text),
        'total_debit': totalDebit,
        'credit': credit,
      };

      if (_editingId != null) {
        await dbHelper.updateTransaction(_editingId!, transactionData);
      } else {
        await dbHelper.insertTransaction(transactionData);
      }

      // Generate notification with final balance
      final finalBalance = await dbHelper.getPartyBalance(partyId!);
      final upperCasePartyName = partyName.toUpperCase();
      String notificationMessage;
      if (_editingId != null) {
        notificationMessage = 'Transaction for $upperCasePartyName updated. New Balance: ₹${finalBalance.toStringAsFixed(2)}';
      } else {
        if (credit > 0) {
          notificationMessage = '₹${credit.toStringAsFixed(2)} credited to $upperCasePartyName. Final Balance: ₹${finalBalance.toStringAsFixed(2)}';
        } else {
          notificationMessage = '₹${totalDebit.toStringAsFixed(2)} debited from $upperCasePartyName. Final Balance: ₹${finalBalance.toStringAsFixed(2)}';
        }
      }
      await dbHelper.addNotification(upperCasePartyName, notificationMessage);
      
      if (mounted) {
        Navigator.pop(context, true); 
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() { _isLoading = false; });
      }
    }
  }

  String? _numericValidator(String? value) {
    if (value == null || value.isEmpty) return null;
    if (double.tryParse(value) == null) return 'Please enter a valid number.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editingId != null ? 'Edit Transaction' : 'Add New Transaction'),
        actions: [
          if (_isLoading)
            const Padding(padding: EdgeInsets.all(16.0), child: CircularProgressIndicator(color: Colors.white))
          else
            IconButton(icon: const Icon(Icons.save_alt), onPressed: _saveTransaction),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _partyNameController,
                decoration: const InputDecoration(labelText: 'Party Name'),
                textCapitalization: TextCapitalization.characters,
                readOnly: _editingId != null,
                validator: (value) => (value == null || value.trim().isEmpty) ? 'Please enter a party name' : null,
              ),
              const SizedBox(height: 24),
              _buildDebitCreditToggle(),
              const SizedBox(height: 24),
              _buildDatePicker(),
              const SizedBox(height: 16),
              _buildTextField(_detailsController, 'Details', TextInputType.text, null),
              const SizedBox(height: 16),
              if (_isDebit) _buildDebitFields() else _buildCreditFields(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDebitFields() {
    const numericKeyboard = TextInputType.numberWithOptions(decimal: true);
    return Column(
      children: [
        _buildTextField(_ctnsController, 'CTNS', TextInputType.text, null),
        _buildTextField(_amountController, 'AMOUNT', numericKeyboard, _numericValidator),
        _buildTextField(_rateController, 'RATE', numericKeyboard, _numericValidator),
        _buildTextField(_cbmkgController, 'CBM/KG', numericKeyboard, _numericValidator),
        _buildTextField(_cbmRateController, 'CBM RATE', numericKeyboard, _numericValidator),
        _buildTextField(_tRateController, 'T.RATE', numericKeyboard, _numericValidator),
        _buildTextField(_invoiceController, 'INVOICE NO.', TextInputType.text, null),
        _buildTextField(_gstController, 'GST', numericKeyboard, _numericValidator),
        _buildTextField(_otherExpensesController, 'OTHER EXPENSES', numericKeyboard, _numericValidator),
      ],
    );
  }

  Widget _buildCreditFields() {
    return TextFormField(
      controller: _creditAmountController,
      decoration: const InputDecoration(labelText: 'Credit Amount'),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textCapitalization: TextCapitalization.characters,
      validator: (value) {
        if (_isDebit) return null;
        if (value == null || value.isEmpty) return 'Please enter a credit amount';
        if (double.tryParse(value) == null) return 'Please enter a valid number.';
        return null;
      },
    );
  }

  Widget _buildTextField(TextEditingController controller, String label, TextInputType keyboardType, String? Function(String?)? validator) {
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label),
      keyboardType: keyboardType,
      validator: validator,
      textCapitalization: TextCapitalization.characters,
    );
  }

  Widget _buildDebitCreditToggle() {
    return Center(
      child: ToggleButtons(
        isSelected: [_isDebit, !_isDebit],
        onPressed: (index) => setState(() => _isDebit = index == 0),
        borderRadius: BorderRadius.circular(8),
        selectedColor: Colors.white,
        fillColor: _isDebit ? Colors.purple.shade300 : Colors.blue.shade300,
        children: const [
          Padding(padding: EdgeInsets.symmetric(horizontal: 40), child: Row(children: [Icon(Icons.check, size: 16), SizedBox(width: 4), Text('Debit')])),
          Padding(padding: EdgeInsets.symmetric(horizontal: 40), child: Text('Credit')),
        ],
      ),
    );
  }

  Widget _buildDatePicker() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          'Date: ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        IconButton(
          icon: Stack(
            alignment: Alignment.center,
            children: [
              const Icon(
                Icons.calendar_today,
                size: 38,
                color: Colors.black54,
              ),
              Container(
                margin: const EdgeInsets.only(top: 8),
                child: Text(
                  _selectedDate.day.toString(),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          tooltip: 'Choose Date',
          onPressed: () async {
            final DateTime? picked = await showDatePicker(
                context: context,
                initialDate: _selectedDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2101));
            if (picked != null && picked != _selectedDate) {
              setState(() {
                _selectedDate = picked;
              });
            }
          },
        ),
      ],
    );
  }

  @override
  void dispose() {
    _partyNameController.dispose();
    _detailsController.dispose();
    _creditAmountController.dispose();
    _ctnsController.dispose();
    _amountController.dispose();
    _rateController.dispose();
    _cbmkgController.dispose();
    _cbmRateController.dispose();
    _tRateController.dispose();
    _invoiceController.dispose();
    _gstController.dispose();
    _otherExpensesController.dispose();
    super.dispose();
  }
}
