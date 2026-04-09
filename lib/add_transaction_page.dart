import 'package:flutter/material.dart';
import 'package:digital_accounts/utils/type_utils.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'database_helper.dart';
import 'utils/adaptive_layout.dart';
import 'global_refresh_notifier.dart';
import 'services/cloud_sync_service.dart';
import 'package:digital_accounts/services/permission_service.dart';

class AddTransactionPage extends StatefulWidget {
  final Map<String, dynamic>? transaction;
  final String? partyName;
  final String? initialFocusField; // New parameter

  const AddTransactionPage({
    super.key,
    this.transaction,
    this.partyName,
    this.initialFocusField,
  });

  @override
  State<AddTransactionPage> createState() => _AddTransactionPageState();
}

class TransactionEntry {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();

  final TextEditingController partyNameController;
  final TextEditingController detailsController;
  final TextEditingController creditAmountController;
  final TextEditingController ctnsController;
  final TextEditingController amountController;
  final TextEditingController rateController;
  final TextEditingController cbmkgController;
  final TextEditingController cbmRateController;
  final TextEditingController tRateController;
  final TextEditingController invoiceController;
  final TextEditingController gstController;
  final TextEditingController otherExpensesController;

  // Focus Nodes
  final FocusNode partyNameFocus = FocusNode();
  final FocusNode detailsFocus = FocusNode();
  final FocusNode creditAmountFocus = FocusNode();
  final FocusNode ctnsFocus = FocusNode();
  final FocusNode amountFocus = FocusNode();
  final FocusNode rateFocus = FocusNode();
  final FocusNode cbmkgFocus = FocusNode();
  final FocusNode cbmRateFocus = FocusNode();
  final FocusNode tRateFocus = FocusNode();
  final FocusNode invoiceFocus = FocusNode();
  final FocusNode gstFocus = FocusNode();
  final FocusNode otherExpensesFocus = FocusNode();

  final int? highlightColor;

  bool isDebit;
  bool isDateChanged;
  DateTime selectedDate;
  Set<String> highlightedFields; // New: Track highlighted fields
  // Map of Standard Header (e.g. "RATE") to Color Int
  final Map<String, int> cellColors;
  final Set<String> resolvedFields = {}; // Fields modified by user

  TransactionEntry({
    required this.partyNameController,
    required this.detailsController,
    required this.creditAmountController,
    required this.ctnsController,
    required this.amountController,
    required this.rateController,
    required this.cbmkgController,
    required this.cbmRateController,
    required this.tRateController,
    required this.invoiceController,
    required this.gstController,
    required this.otherExpensesController,
    this.isDebit = true,
    this.isDateChanged = false,
    DateTime? selectedDate,
    Set<String>? highlightedFields,
    this.highlightColor,
    this.cellColors = const {},
  }) : selectedDate = selectedDate ?? DateTime.now(),
       highlightedFields = highlightedFields ?? {};

  void dispose() {
    partyNameController.dispose();
    detailsController.dispose();
    creditAmountController.dispose();
    ctnsController.dispose();
    amountController.dispose();
    rateController.dispose();
    cbmkgController.dispose();
    cbmRateController.dispose();
    tRateController.dispose();
    invoiceController.dispose();
    gstController.dispose();
    otherExpensesController.dispose();

    partyNameFocus.dispose();
    detailsFocus.dispose();
    creditAmountFocus.dispose();
    ctnsFocus.dispose();
    amountFocus.dispose();
    rateFocus.dispose();
    cbmkgFocus.dispose();
    cbmRateFocus.dispose();
    tRateFocus.dispose();
    invoiceFocus.dispose();
    gstFocus.dispose();
    otherExpensesFocus.dispose();
  }
}

class _AddTransactionPageState extends State<AddTransactionPage> {
  // Global form key removed in favor of per-entry keys
  final dbHelper = DatabaseHelper.instance;
  bool _isLoading = false;
  int? _editingId;

  // List of Entries
  final List<TransactionEntry> _entries = [];
  bool _dataChanged = false;
  bool _forcePop = false;

  List<Map<String, dynamic>> _paymentModes = [];

  Future<void> _loadPaymentModes() async {
    final modes = await dbHelper.getPaymentModes();
    setState(() {
      _paymentModes = modes;
    });
  }

  @override
  void initState() {
    super.initState();
    // Security Guard: Prevent restricted roles from editing
    if (widget.transaction != null && !PermissionService.canEditTransaction) {
      Future.delayed(Duration.zero, () => Navigator.pop(context));
      return;
    }
    // Security Guard: Prevent Observer from adding
    if (widget.transaction == null && PermissionService.isReadOnly) {
      Future.delayed(Duration.zero, () => Navigator.pop(context));
      return;
    }

    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _loadPaymentModes();

    if (widget.transaction != null) {
      _editingId = widget.transaction!['id'];

      final bool isPending =
          TypeUtils.tI(widget.transaction!['is_pending']) == 1;

      Set<String> highlightedFields = {};
      if (isPending &&
          widget.transaction!['highlighted_fields'] != null &&
          widget.transaction!['highlighted_fields'].toString().isNotEmpty) {
        highlightedFields = widget.transaction!['highlighted_fields']
            .toString()
            .split(',')
            .toSet();
      }
      final int? highlightColor = isPending
          ? TypeUtils.tI(widget.transaction!['highlight_color'])
          : null;

      final Map<String, int> cellColors = {};
      if (isPending && widget.transaction!['cell_colors'] != null) {
        try {
          final raw = widget.transaction!['cell_colors'];
          if (raw is String && raw.isNotEmpty) {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              decoded.forEach((k, v) {
                if (v is int) cellColors[k.toString()] = v;
              });
            }
          }
          debugPrint('DB_LOAD: Loaded cellColors=${cellColors.keys.toList()}');
        } catch (e) {
          debugPrint('Error parsing cell_colors: $e');
        }
      }

      _entries.add(
        TransactionEntry(
          partyNameController: TextEditingController(
            text: widget.transaction!['party_name'] ?? widget.partyName ?? '',
          ),
          detailsController: TextEditingController(),
          creditAmountController: TextEditingController(),
          ctnsController: TextEditingController(),
          amountController: TextEditingController(),
          rateController: TextEditingController(),
          cbmkgController: TextEditingController(),
          cbmRateController: TextEditingController(),
          tRateController: TextEditingController(),
          invoiceController: TextEditingController(),
          gstController: TextEditingController(),
          otherExpensesController: TextEditingController(),
          highlightedFields: highlightedFields,
          highlightColor: highlightColor,
          cellColors: cellColors,
        ),
      );

      _populateEntry(_entries[0], widget.transaction!);

      // Handle Initial Focus
      if (widget.initialFocusField != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _focusField(_entries[0], widget.initialFocusField!);
        });
      }
    } else {
      _addEntry();
      if (widget.partyName != null) {
        _entries[0].partyNameController.text = widget.partyName!;
      }
    }
  }

  void _focusField(TransactionEntry entry, String fieldName) {
    FocusNode? targetNode;
    switch (fieldName.toUpperCase()) {
      case 'DETAILS':
        targetNode = entry.detailsFocus;
        break;
      case 'CTNS':
        targetNode = entry.ctnsFocus;
        break;
      case 'AMOUNT':
        targetNode = entry.amountFocus;
        break;
      case 'RATE':
        targetNode = entry.rateFocus;
        break;
      case 'CBM/KG':
        targetNode = entry.cbmkgFocus;
        break;
      case 'CBM/KG RATE':
      case 'CBM RATE':
        targetNode = entry.cbmRateFocus;
        break;
      case 'T.RATE':
        targetNode = entry.tRateFocus;
        break;
      case 'INVOICE NO.':
      case 'INVOICE NO':
        targetNode = entry.invoiceFocus;
        break;
      case 'GST':
        targetNode = entry.gstFocus;
        break;
      case 'OTHER EXP.':
      case 'OTHER EXP':
      case 'OTHER EXPENSES':
        targetNode = entry.otherExpensesFocus;
        break;
      case 'CREDIT AMOUNT':
      case 'CREDIT':
        targetNode = entry.creditAmountFocus;
        break;
    }
    if (targetNode != null) {
      targetNode.requestFocus();
    }
  }

  void _addEntry() {
    setState(() {
      DateTime lastDate = DateTime.now();
      bool lastDateChanged = false;

      if (_entries.isNotEmpty) {
        lastDate = _entries.last.selectedDate;
        lastDateChanged = _entries.last.isDateChanged;
      }

      _entries.add(
        TransactionEntry(
          partyNameController: TextEditingController(),
          detailsController: TextEditingController(),
          creditAmountController: TextEditingController(),
          ctnsController: TextEditingController(),
          amountController: TextEditingController(),
          rateController: TextEditingController(),
          cbmkgController: TextEditingController(),
          cbmRateController: TextEditingController(),
          tRateController: TextEditingController(),
          invoiceController: TextEditingController(),
          gstController: TextEditingController(),
          otherExpensesController: TextEditingController(),
          selectedDate: lastDate,
          isDateChanged: lastDateChanged,
          cellColors: {},
        ),
      );
    });
  }

  void _removeEntry(int index) {
    if (_entries.length > 1) {
      setState(() {
        final entry = _entries.removeAt(index);
        entry.dispose();
      });
    } else {
      // If it's the last one, just clear it
      _clearEntry(_entries[0]);
    }
  }

  void _clearEntry(TransactionEntry entry) {
    final currentParty = entry.partyNameController.text;
    entry.detailsController.clear();
    entry.creditAmountController.clear();
    entry.ctnsController.clear();
    entry.amountController.clear();
    entry.rateController.clear();
    entry.cbmkgController.clear();
    entry.cbmRateController.clear();
    entry.tRateController.clear();
    entry.invoiceController.clear();
    entry.gstController.clear();
    entry.otherExpensesController.clear();
    entry.partyNameController.text = currentParty; // Keep party name
    setState(() {
      entry.selectedDate = DateTime.now();
      entry.isDateChanged = false;
      entry.isDebit = true;
      entry.highlightedFields.clear();
    });
  }

  void _populateEntry(TransactionEntry entry, Map<String, dynamic> data) {
    entry.detailsController.text = data['details'] ?? '';
    entry.ctnsController.text = data['ctns']?.toString() ?? '';
    entry.amountController.text = data['amount']?.toString() ?? '';

    // Use Dynamic Formatting for Rates/CBM
    entry.rateController.text = TypeUtils.fDR(data['rate'] ?? 0.0);
    entry.cbmkgController.text = TypeUtils.fDR(data['cbm_kg'] ?? 0.0);
    entry.cbmRateController.text = TypeUtils.fDR(data['cbm_rate'] ?? 0.0);
    entry.tRateController.text = TypeUtils.fDR(data['t_rate'] ?? 0.0);

    entry.invoiceController.text = data['invoice_no'] ?? '';
    entry.gstController.text = data['gst']?.toString() ?? '';
    entry.otherExpensesController.text =
        data['other_expenses']?.toString() ?? '';

    final credit = TypeUtils.tD(data['credit']);
    if (credit > 0) {
      entry.isDebit = false;
      entry.creditAmountController.text = credit.toString();
    } else {
      entry.isDebit = true;
    }

    if (data['date'] != null) {
      entry.selectedDate = DateTime.parse(data['date']);
      entry.isDateChanged = true; // Treat existing data as valid/confirmed
    }

    // Load highlighted fields
    if (data['highlighted_fields'] != null) {
      final fields = (data['highlighted_fields'] as String)
          .split(',')
          .map((e) => e.trim());
      entry.highlightedFields.addAll(fields.where((f) => f.isNotEmpty));
    }
  }

  Future<void> _saveEntry(int index) async {
    final entry = _entries[index];
    if (!entry.formKey.currentState!.validate()) return;

    if (!entry.isDateChanged) {
      final bool? confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm Date'),
          content: const Text(
            'Date has not been changed (Today). Continue saving?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCEL', style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('CONTINUE'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final success = await _processAndSaveEntry(entry);
      if (!success) return; // User cancelled

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transaction saved successfully!')),
      );

      // Remove saved entry or clear if it's the last one
      if (_entries.length > 1) {
        _removeEntry(index);
      } else {
        _clearEntry(_entries[0]);
        // If we were editing a single existing transaction, pop page
        if (_editingId != null) {
          _dataChanged = true;
          _exitWithData();
        }
      }

      // Mark data as changed since we saved successfully
      _dataChanged = true;
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error saving: $e')));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveAllTransactions() async {
    // Validate ALL forms first to prevent partial saves
    bool allValid = true;
    for (var entry in _entries) {
      if (!entry.formKey.currentState!.validate()) {
        allValid = false;
      }
    }
    if (!allValid) return;

    // Check if any entry has unchanged date
    final bool anyDateUnchanged = _entries.any((e) => !e.isDateChanged);
    if (anyDateUnchanged) {
      final bool? confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm Date'),
          content: const Text(
            'One or more entries have not had their date changed (Today). Continue saving all?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCEL', style: TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('CONTINUE'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      int savedCount = 0;
      for (var entry in List.from(_entries)) {
        // Copy list to avoid concurrent mod issues if we were removing
        final success = await _processAndSaveEntry(entry);
        if (success) savedCount++;
      }

      if (!mounted) return;

      if (savedCount > 0) {
        _dataChanged = true;
        CloudSyncService.uploadUnsynced();
        _exitWithData();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error saving all: $e')));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<bool> _processAndSaveEntry(TransactionEntry entry) async {
    // Role-based Access Control (RBAC) Check
    if (_editingId == null && !PermissionService.canAddTransaction) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Permission Denied: You cannot add new transactions.'),
        ),
      );
      return false;
    }
    if (_editingId != null && !PermissionService.canEditTransaction) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Permission Denied: You cannot edit existing transactions.',
          ),
        ),
      );
      return false;
    }

    final partyName = entry.partyNameController.text.trim();
    int? partyId = await dbHelper.findPartyByName(partyName);

    if (partyId == null) {
      if (!mounted) return false;

      // Check if it exists in Bin
      final deletedParty = await dbHelper.findDeletedPartyByName(partyName);
      if (!mounted) return false;

      if (deletedParty != null) {
        final bool? action = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text(
              'RECENTLY DELETED',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
            content: Text(
              "A party with the name '$partyName' was recently deleted. Would you like to restore its history and use it?",
            ),
            actions: [
              TextButton(
                child: const Text(
                  'CANCEL',
                  style: TextStyle(color: Colors.grey),
                ),
                onPressed: () => Navigator.pop(ctx, null),
              ),
              TextButton(
                child: const Text(
                  'RESTORE',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.green,
                  ),
                ),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        );

        if (action != true) return false;

        // Restore
        partyId = await dbHelper.restoreFromBin(deletedParty['id']);
        if (!mounted) return false;
      } else {
        final bool? confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('New Party'),
            content: Text(
              "Party '$partyName' does not exist. Create new sheet?",
            ),
            actions: [
              TextButton(
                child: const Text(
                  'CANCEL',
                  style: TextStyle(color: Colors.red),
                ),
                onPressed: () => Navigator.pop(ctx, false),
              ),
              TextButton(
                child: const Text(
                  'CREATE',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        );

        if (confirm == true) {
          partyId = await dbHelper.createParty(partyName);
          CloudSyncService.logMemberActivity(
            'ADD_PARTY',
            'Created new party sheet for: $partyName',
          );
        } else {
          return false; // Aborted
        }
      }
    }

    double totalDebit = 0;
    double credit = 0;

    if (entry.isDebit) {
      final double amount = double.tryParse(entry.amountController.text) ?? 0.0;
      final double rate = double.tryParse(entry.rateController.text) ?? 0.0;
      final double cbmKg = double.tryParse(entry.cbmkgController.text) ?? 0.0;
      final double cbmRate =
          double.tryParse(entry.cbmRateController.text) ?? 0.0;
      final double gst = double.tryParse(entry.gstController.text) ?? 0.0;
      final double otherExpenses =
          double.tryParse(entry.otherExpensesController.text) ?? 0.0;
      totalDebit = (amount * rate) + (cbmKg * cbmRate) + gst + otherExpenses;
    } else {
      credit = double.tryParse(entry.creditAmountController.text) ?? 0.0;
    }

    // --- PARTIAL RESOLUTION LOGIC ---
    // Filter out resolved fields from cellColors and highlightedFields
    final Map<String, int> remainingColors = Map.from(entry.cellColors);
    final Set<String> remainingHighlights = Set.from(entry.highlightedFields);

    for (final resolvedKey in entry.resolvedFields) {
      final standardKey = _mapToStandardKey(resolvedKey);

      final targetKey = resolvedKey.trim().toLowerCase();
      final targetStandardKey = standardKey.toLowerCase();

      // Remove from Cell Colors: aggressive strategy using key iteration
      final keysToRemove = remainingColors.keys.where((k) {
        final currentKey = k.toString().trim().toLowerCase();
        return currentKey == targetKey || currentKey == targetStandardKey;
      }).toList();

      for (var k in keysToRemove) {
        remainingColors.remove(k);
      }

      // Remove from Highlights logic (Set removal needs robust matching too)
      // Use removeWhere to catch case variations
      remainingHighlights.removeWhere((h) {
        final currentH = h.trim().toLowerCase();
        return currentH == targetKey || currentH == targetStandardKey;
      });
    }

    // Determine if still pending
    final int isPending =
        (remainingColors.isNotEmpty || remainingHighlights.isNotEmpty) ? 1 : 0;

    debugPrint(
      'DB_SAVE: remainingColors=$remainingColors isPending=$isPending',
    );

    final transactionData = {
      'party_id': partyId,
      'date': entry.selectedDate.toIso8601String(),
      'details': entry.detailsController.text,
      'ctns': entry.isDebit ? entry.ctnsController.text : null,
      'amount': entry.isDebit
          ? double.tryParse(entry.amountController.text)
          : null,
      'rate': entry.isDebit ? double.tryParse(entry.rateController.text) : null,
      'cbm_kg': entry.isDebit
          ? double.tryParse(entry.cbmkgController.text)
          : null,
      'cbm_rate': entry.isDebit
          ? double.tryParse(entry.cbmRateController.text)
          : null,
      't_rate': entry.isDebit
          ? double.tryParse(entry.tRateController.text)
          : null,
      'invoice_no': entry.isDebit ? entry.invoiceController.text : null,
      'gst': entry.isDebit ? double.tryParse(entry.gstController.text) : null,
      'other_expenses': entry.isDebit
          ? double.tryParse(entry.otherExpensesController.text)
          : null,
      'total_debit': entry.isDebit ? totalDebit : 0,
      'credit': entry.isDebit ? 0 : credit,
      'highlighted_fields': isPending == 1 && remainingHighlights.isNotEmpty
          ? remainingHighlights.join(',')
          : null,
      // Only keep row highlight if NO fields were resolved/touched by user.
      // If the user touched anything (resolvedFields > 0), clear the generic row color to give visual feedback.
      'highlight_color': isPending == 1 ? entry.highlightColor : null,
      'cell_colors': isPending == 1 && remainingColors.isNotEmpty
          ? jsonEncode(remainingColors)
          : null,
      'is_pending': isPending,
    };

    if (_editingId != null && _entries.length == 1) {
      await dbHelper.updateTransaction(_editingId!, transactionData);
      CloudSyncService.logMemberActivity(
        'UPDATE_TRANSACTION',
        'Updated transaction in $partyName (Amount: ${transactionData['amount'] ?? transactionData['credit'] ?? transactionData['total_debit']}, Details: ${transactionData['details']})',
      );
    } else {
      await dbHelper.insertTransaction(transactionData);
      CloudSyncService.logMemberActivity(
        'INSERT_TRANSACTION',
        'Added new transaction for $partyName (Amount: ${transactionData['amount'] ?? transactionData['credit'] ?? transactionData['total_debit']}, Details: ${transactionData['details']})',
      );
    }

    // Trigger global refresh for instant UI updates
    GlobalRefreshNotifier.instance.notifyRefresh();

    return true;
  }

  String? _numericValidator(String? value) {
    if (value == null || value.isEmpty) return null;
    if (double.tryParse(value) == null) return 'Invalid number';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _forcePop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _exitWithData();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          title: Text(
            _editingId != null ? 'Edit Transaction' : 'Add Transactions',
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.playlist_add),
              tooltip: 'Add Another Entry',
              onPressed: _addEntry,
            ),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(16.0),
                child: CircularProgressIndicator(color: Colors.white),
              )
            else
              IconButton(
                icon: const Icon(Icons.save_alt),
                onPressed: _saveAllTransactions,
                tooltip: 'Save All',
              ),
          ],
        ),
        body: SafeArea(
          left: false,
          right: false,
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: AdaptiveLayout.getAdaptivePadding(
              context,
              portraitH: 16.0,
              landscapeH: 8.0,
              portraitV: 16.0,
              landscapeV: 8.0,
              bottomBreath: AdaptiveLayout.kBottomPadding,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _entries.length,
                  separatorBuilder: (ctx, index) => const Divider(
                    thickness: 2,
                    height: 40,
                    color: Colors.grey,
                  ),
                  itemBuilder: (context, index) {
                    return _buildEntryForm(index);
                  },
                ),
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _exitWithData() {
    setState(() => _forcePop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, _dataChanged);
    });
  }

  Widget _buildEntryForm(int index) {
    final entry = _entries[index];

    return Form(
      key: entry.formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Entry #${index + 1}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: Colors.blueGrey,
                ),
              ),
              Row(
                children: [
                  TextButton(
                    onPressed: _isLoading ? null : () => _saveEntry(index),
                    child: const Text(
                      'SAVE',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  if (_entries.length > 1)
                    IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () => _removeEntry(index),
                      tooltip: 'Remove Entry',
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Autocomplete<String>(
            optionsBuilder: (TextEditingValue textEditingValue) {
              return dbHelper.searchParties(textEditingValue.text);
            },
            onSelected: (String selection) {
              entry.partyNameController.text = selection;
            },
            fieldViewBuilder:
                (
                  BuildContext context,
                  TextEditingController fieldController,
                  FocusNode fieldFocusNode,
                  VoidCallback onFieldSubmitted,
                ) {
                  if (fieldController.text != entry.partyNameController.text) {
                    fieldController.text = entry.partyNameController.text;
                  }
                  return TextFormField(
                    controller: fieldController,
                    focusNode: fieldFocusNode,
                    decoration: const InputDecoration(
                      labelText: 'Party Name',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.person),
                    ),
                    textCapitalization: TextCapitalization.characters,
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? 'Please enter a party name'
                        : null,
                    onChanged: (value) =>
                        entry.partyNameController.text = value,
                  );
                },
          ),
          const SizedBox(height: 16),
          _buildDebitCreditToggle(entry),
          const SizedBox(height: 16),
          _buildDatePicker(entry),
          const SizedBox(height: 16),
          if (entry.isDebit)
            _buildDebitFields(entry)
          else ...[
            _buildTextField(
              entry.detailsController,
              'DETAILS',
              TextInputType.text,
              null,
              fillColor: null,
              focusNode: entry.detailsFocus,
              suffixIcon: IconButton(
                icon: const Icon(
                  Icons.arrow_drop_down_circle_outlined,
                  color: Colors.blueAccent,
                ),
                onPressed: () => _showPaymentModeMenu(entry),
                tooltip: 'Select Payment Mode',
              ),
            ),
            const SizedBox(height: 8),
            _buildCreditFields(entry),
          ],
        ],
      ),
    );
  }

  Color? _getFieldColor(TransactionEntry entry, String fieldKey) {
    final keyUpper = fieldKey.trim().toUpperCase();
    final isResolved = entry.resolvedFields.any(
      (r) => r.trim().toUpperCase() == keyUpper,
    );

    // Debug when we have cell colors
    if (entry.cellColors.isNotEmpty &&
        (fieldKey == 'CTNS' || fieldKey == 'Amount' || fieldKey == 'Rate')) {
      debugPrint(
        'COLOR_CHECK: field="$fieldKey" resolved=$isResolved cellColors.keys=${entry.cellColors.keys.toList()}',
      );
    }

    if (isResolved) return null;

    final standardKey = _mapToStandardKey(fieldKey);
    if (entry.cellColors.containsKey(standardKey)) {
      final colorInt = entry.cellColors[standardKey];
      if (colorInt != null) return Color(colorInt);
    }

    final targetKey = fieldKey.trim();
    final targetStandardKey = standardKey;

    final isHighlighted = entry.highlightedFields.any((h) {
      final currentH = h.trim();
      return currentH.toLowerCase() == targetKey.toLowerCase() ||
          currentH.toLowerCase() == targetStandardKey.toLowerCase() ||
          currentH.toUpperCase() == targetStandardKey;
    });

    if (isHighlighted) {
      final baseColor = entry.highlightColor != null
          ? Color(entry.highlightColor!)
          : Colors.amber.shade100;

      if (baseColor.computeLuminance() > 0.85) {
        return baseColor;
      } else {
        try {
          return baseColor.withValues(alpha: 0.3);
        } catch (e) {
          return baseColor.withValues(alpha: 0.3);
        }
      }
    }

    return null;
  }

  String _mapToStandardKey(String uiLabel) {
    final up = uiLabel.toUpperCase();
    if (up == 'RATE') return 'RATE';
    if (up == 'AMOUNT') return 'AMOUNT';
    if (up == 'CTNS') return 'CTNS';
    if (up == 'DETAILS') return 'DETAILS';
    if (up == 'CBM/KG') return 'CBM/KG';
    if (up == 'CBM RATE' || up == 'CBM/KG RATE') return 'CBM/KG RATE';
    if (up == 'T.RATE') return 'T.RATE';
    if (up == 'CBM RATE') return 'CBM RATE';
    if (up == 'OTHER EXP.' || up == 'OTHER EXP' || up == 'OTHER EXPENSES') {
      return 'OTHER EXPENSES';
    }
    if (up == 'INVOICE NO.' || up == 'INVOICE NO') return 'INVOICE NO.';
    if (up == 'GST') return 'GST';
    if (up == 'CREDIT AMOUNT' || up == 'CREDIT') return 'CREDIT';
    if (up == 'PARTY NAME') return 'PARTY NAME';
    if (up == 'DATE') return 'DATE';
    if (up == 'TOTAL DEBIT') return 'TOTAL DEBIT';
    if (up == 'TOTAL AMOUNT') return 'AMOUNT';
    return up;
  }

  Widget _buildDebitFields(TransactionEntry entry) {
    const numericKeyboard = TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: _buildTextField(
                entry.detailsController,
                'DETAILS',
                TextInputType.text,
                null,
                fillColor: _getFieldColor(entry, 'Details'),
                focusNode: entry.detailsFocus,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 1,
              child: _buildTextField(
                entry.ctnsController,
                'CTNS',
                numericKeyboard,
                null,
                fillColor: _getFieldColor(entry, 'CTNS'),
                focusNode: entry.ctnsFocus,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                entry.amountController,
                'AMOUNT',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'Amount'),
                focusNode: entry.amountFocus,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTextField(
                entry.rateController,
                'RATE',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'Rate'),
                focusNode: entry.rateFocus,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                entry.cbmkgController,
                'CBM/KG',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'CBM/KG'),
                focusNode: entry.cbmkgFocus,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTextField(
                entry.cbmRateController,
                'CBM/KG RATE',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'CBM Rate'),
                focusNode: entry.cbmRateFocus,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                entry.invoiceController,
                'INVOICE NO.',
                TextInputType.text,
                null,
                fillColor: _getFieldColor(entry, 'Invoice No.'),
                focusNode: entry.invoiceFocus,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTextField(
                entry.gstController,
                'GST',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'GST'),
                focusNode: entry.gstFocus,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                entry.tRateController,
                'T.RATE',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'T.Rate'),
                focusNode: entry.tRateFocus,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildTextField(
                entry.otherExpensesController,
                'OTHER EXP.',
                numericKeyboard,
                _numericValidator,
                fillColor: _getFieldColor(entry, 'Other Expenses'),
                focusNode: entry.otherExpensesFocus,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCreditFields(TransactionEntry entry) {
    if (entry.isDebit) return const SizedBox.shrink();

    return TextFormField(
      controller: entry.creditAmountController,
      focusNode: entry.creditAmountFocus,
      decoration: const InputDecoration(
        labelText: 'Credit Amount',
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      inputFormatters: [NumericInputFormatter()],
      textCapitalization: TextCapitalization.characters,
      validator: (val) {
        if (entry.isDebit) return null;
        if (val == null || val.isEmpty) return 'Please enter a credit amount';
        if (double.tryParse(val) == null) return 'Please enter a valid number.';
        return null;
      },
    );
  }

  Widget _buildTextField(
    TextEditingController controller,
    String label,
    TextInputType keyboardType,
    String? Function(String?)? validator, {
    Color? fillColor,
    FocusNode? focusNode,
    Widget? suffixIcon,
  }) {
    List<TextInputFormatter>? inputFormatters;
    // Check for numeric keyboard more robustly
    final bool isNumeric =
        keyboardType == TextInputType.number ||
        keyboardType.toString().contains('number');

    if (isNumeric) {
      inputFormatters = [NumericInputFormatter()];
    }

    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        filled: fillColor != null,
        fillColor: fillColor,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        suffixIcon: suffixIcon,
      ),
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      validator: validator,
      textCapitalization: TextCapitalization.characters,
      onChanged: (value) {
        // Mark as resolved when user edits
        // We need to find the entry index to rebuild or just use a ValueNotifier (optimization),
        // but for now setState is fine for this scale.
        final index = _entries.indexWhere(
          (e) =>
              e.partyNameController == controller ||
              e.detailsController == controller ||
              e.amountController == controller ||
              e.rateController == controller ||
              e.ctnsController == controller ||
              e.cbmkgController == controller ||
              e.cbmRateController == controller ||
              e.tRateController == controller ||
              e.invoiceController == controller ||
              e.gstController == controller ||
              e.otherExpensesController == controller ||
              e.creditAmountController == controller,
        );

        if (index != -1) {
          final entry = _entries[index];
          final fieldKey = label.trim().toUpperCase();

          if (!entry.resolvedFields.any(
            (r) => r.trim().toUpperCase() == fieldKey,
          )) {
            debugPrint('RESOLVE: Adding "$fieldKey" to resolvedFields');
            setState(() {
              entry.resolvedFields.add(fieldKey);
            });
          }
        }
      },
    );
  }

  Widget _buildDebitCreditToggle(TransactionEntry entry) {
    return Center(
      child: ToggleButtons(
        isSelected: [entry.isDebit, !entry.isDebit],
        onPressed: (index) async {
          if (entry.isDebit == (index == 0)) return;

          bool hasData = false;
          if (entry.isDebit) {
            if (entry.detailsController.text.isNotEmpty ||
                entry.ctnsController.text.isNotEmpty ||
                entry.amountController.text.isNotEmpty ||
                entry.rateController.text.isNotEmpty ||
                entry.cbmkgController.text.isNotEmpty ||
                entry.cbmRateController.text.isNotEmpty ||
                entry.tRateController.text.isNotEmpty ||
                entry.invoiceController.text.isNotEmpty ||
                entry.gstController.text.isNotEmpty ||
                entry.otherExpensesController.text.isNotEmpty) {
              hasData = true;
            }
          } else {
            if (entry.creditAmountController.text.isNotEmpty) {
              hasData = true;
            }
          }

          if (hasData) {
            final bool? shouldSwitch = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Clear Data?'),
                content: const Text(
                  'Switching type will clear current fields. Continue?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text(
                      'CANCEL',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text(
                      'CLEAR & SWITCH',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            );

            if (shouldSwitch != true) return;

            // Clear all fields
            entry.detailsController.clear();
            entry.ctnsController.clear();
            entry.amountController.clear();
            entry.rateController.clear();
            entry.cbmkgController.clear();
            entry.cbmRateController.clear();
            entry.tRateController.clear();
            entry.invoiceController.clear();
            entry.gstController.clear();
            entry.otherExpensesController.clear();
            entry.creditAmountController.clear();
            entry.selectedDate = DateTime.now();
          }

          setState(() {
            entry.isDebit = index == 0;
          });
        },
        borderRadius: BorderRadius.circular(8),
        selectedColor: Colors.white,
        fillColor: entry.isDebit
            ? Colors.purple.shade300
            : Colors.blue.shade300,
        children: const [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 40),
            child: Text('Debit'),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 40),
            child: Text('Credit'),
          ),
        ],
      ),
    );
  }

  Widget _buildDatePicker(TransactionEntry entry) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Select Date',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: Colors.blueGrey,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            // Day
            Expanded(
              child: InkWell(
                onTap: () => _showDaySelector(entry),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.grey.shade50,
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Day',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                      Text(
                        entry.selectedDate.day.toString(),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Month
            Expanded(
              flex: 2,
              child: InkWell(
                onTap: () => _showMonthSelector(entry),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.grey.shade50,
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Month',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                      Text(
                        [
                          'Jan',
                          'Feb',
                          'Mar',
                          'Apr',
                          'May',
                          'Jun',
                          'Jul',
                          'Aug',
                          'Sep',
                          'Oct',
                          'Nov',
                          'Dec',
                        ][entry.selectedDate.month - 1],
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Year
            Expanded(
              child: InkWell(
                onTap: () => _showYearSelector(entry),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.grey.shade50,
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Year',
                        style: TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                      Text(
                        entry.selectedDate.year.toString(),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showDaySelector(TransactionEntry entry) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Day'),
        content: SizedBox(
          width: double.maxFinite,
          child: GridView.builder(
            shrinkWrap: true,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: 31,
            itemBuilder: (context, index) {
              final int day = index + 1;
              final bool isSelected = entry.selectedDate.day == day;
              return InkWell(
                onTap: () {
                  setState(() {
                    entry.selectedDate = DateTime(
                      entry.selectedDate.year,
                      entry.selectedDate.month,
                      day,
                    );
                    entry.isDateChanged = true;
                  });
                  Navigator.pop(context);
                },
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected ? Colors.blue : Colors.transparent,
                    border: Border.all(
                      color: isSelected ? Colors.blue : Colors.grey.shade300,
                    ),
                  ),
                  child: Text(
                    day.toString(),
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.black,
                      fontWeight: isSelected
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _showMonthSelector(TransactionEntry entry) {
    final months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Month'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: 12,
            itemBuilder: (context, index) {
              final int month = index + 1;
              final bool isSelected = entry.selectedDate.month == month;
              return ListTile(
                title: Text(months[index]),
                trailing: isSelected
                    ? const Icon(Icons.check, color: Colors.blue)
                    : null,
                selected: isSelected,
                onTap: () {
                  setState(() {
                    // Be careful with days like 31st when switching to Feb
                    final int maxDays = DateTime(
                      entry.selectedDate.year,
                      month + 1,
                      0,
                    ).day;
                    final int day = entry.selectedDate.day > maxDays
                        ? maxDays
                        : entry.selectedDate.day;
                    entry.selectedDate = DateTime(
                      entry.selectedDate.year,
                      month,
                      day,
                    );
                    entry.isDateChanged = true;
                  });
                  Navigator.pop(context);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showYearSelector(TransactionEntry entry) {
    final int currentYear = DateTime.now().year;
    final List<int> years = List.generate(
      10,
      (index) => currentYear - 5 + index,
    );
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Year'),
        content: SizedBox(
          width: double.maxFinite,
          child: GridView.builder(
            shrinkWrap: true,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2,
            ),
            itemCount: years.length,
            itemBuilder: (context, index) {
              final int year = years[index];
              final bool isSelected = entry.selectedDate.year == year;
              return InkWell(
                onTap: () {
                  setState(() {
                    // Handle leap year if day is Feb 29
                    final int maxDays = DateTime(
                      year,
                      entry.selectedDate.month + 1,
                      0,
                    ).day;
                    final int day = entry.selectedDate.day > maxDays
                        ? maxDays
                        : entry.selectedDate.day;
                    entry.selectedDate = DateTime(
                      year,
                      entry.selectedDate.month,
                      day,
                    );
                    entry.isDateChanged = true;
                  });
                  Navigator.pop(context);
                },
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: isSelected ? Colors.blue : Colors.transparent,
                    border: Border.all(
                      color: isSelected ? Colors.blue : Colors.grey.shade300,
                    ),
                  ),
                  child: Text(
                    year.toString(),
                    style: TextStyle(
                      color: isSelected ? Colors.white : Colors.black,
                      fontWeight: isSelected
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _getLogoWidget(Map<String, dynamic> mode, {double size = 24}) {
    final String? logoPath = mode['logo_path'];
    if (logoPath != null && logoPath.isNotEmpty) {
      if (logoPath.startsWith('assets/')) {
        return Image.asset(
          logoPath,
          width: size,
          height: size,
          fit: BoxFit.cover,
        );
      } else if (File(logoPath).existsSync()) {
        return Image.file(
          File(logoPath),
          width: size,
          height: size,
          fit: BoxFit.cover,
        );
      } else {
        // Assume it's an emoji if it's not a path
        return SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Text(logoPath, style: TextStyle(fontSize: size * 0.8)),
          ),
        );
      }
    }

    final name = mode['name'].toString().toUpperCase();
    if (name == 'RTGS') {
      return Icon(Icons.account_balance, color: Colors.blue, size: size);
    }
    if (name == 'GPAY') {
      return Icon(Icons.payment, color: Colors.purple, size: size);
    }

    return Icon(Icons.payment, color: Colors.blueAccent, size: size);
  }

  void _showPaymentModeMenu(TransactionEntry entry) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Text(
                      'Select Payment Mode',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const Divider(),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        ..._paymentModes.map(
                          (mode) => ListTile(
                            leading: _getLogoWidget(mode),
                            title: Text(mode['name']),
                            onTap: () {
                              entry.detailsController.text = mode['name'];
                              Navigator.pop(context);
                            },
                            onLongPress: () {
                              _showModeOptions(mode, entry);
                            },
                          ),
                        ),
                        ListTile(
                          leading: const Icon(
                            Icons.add_circle_outline,
                            color: Colors.green,
                          ),
                          title: const Text('Create New'),
                          onTap: () {
                            Navigator.pop(context);
                            _showCustomPaymentModeDialog(entry);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showModeOptions(Map<String, dynamic> mode, TransactionEntry entry) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Manage: ${mode['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, color: Colors.orange),
              title: const Text('Edit'),
              onTap: () {
                Navigator.pop(context); // Close info
                Navigator.pop(this.context); // Close bottom sheet
                _showEditPaymentModeDialog(mode);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Delete'),
              onTap: () {
                Navigator.pop(context); // Close info
                Navigator.pop(this.context); // Close bottom sheet
                _confirmDeletePaymentMode(mode);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showEditPaymentModeDialog(Map<String, dynamic> mode) {
    final TextEditingController editController = TextEditingController(
      text: mode['name'],
    );
    String? pickedLogoPath = mode['logo_path'];

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit Payment Mode'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: editController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.characters,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  pickedLogoPath != null
                      ? (pickedLogoPath!.startsWith('assets/')
                            ? Image.asset(
                                pickedLogoPath!,
                                width: 40,
                                height: 40,
                                fit: BoxFit.cover,
                              )
                            : (File(pickedLogoPath!).existsSync()
                                  ? Image.file(
                                      File(pickedLogoPath!),
                                      width: 40,
                                      height: 40,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Center(
                                        child: Text(
                                          pickedLogoPath!,
                                          style: const TextStyle(fontSize: 24),
                                        ),
                                      ),
                                    )))
                      : Container(
                          width: 40,
                          height: 40,
                          color: Colors.grey.shade200,
                          child: const Icon(Icons.image),
                        ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () async {
                            final FilePickerResult? result = await FilePicker
                                .platform
                                .pickFiles(type: FileType.image);
                            if (result != null) {
                              setDialogState(
                                () => pickedLogoPath = result.files.single.path,
                              );
                            }
                          },
                          icon: const Icon(Icons.image, size: 16),
                          label: const Text(
                            'IMAGE',
                            style: TextStyle(fontSize: 10),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: () async {
                            final emoji = await _showEmojiPickerDialog();
                            if (emoji != null) {
                              setDialogState(() => pickedLogoPath = emoji);
                            }
                          },
                          icon: const Icon(Icons.emoji_emotions, size: 16),
                          label: const Text(
                            'EMOJI',
                            style: TextStyle(fontSize: 10),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (editController.text.trim().isNotEmpty) {
                  await dbHelper.updatePaymentMode(
                    mode['id'],
                    editController.text.trim(),
                    logoPath: pickedLogoPath,
                  );
                  _loadPaymentModes();
                }
                if (!context.mounted) return;
                Navigator.pop(context);
              },
              child: const Text('UPDATE'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeletePaymentMode(Map<String, dynamic> mode) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Mode'),
        content: Text('Are you sure you want to delete "${mode['name']}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () async {
              await dbHelper.deletePaymentMode(mode['id']);
              _loadPaymentModes();
              if (!context.mounted) return;
              Navigator.pop(context);
            },
            child: const Text('DELETE', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _showCustomPaymentModeDialog(TransactionEntry entry) {
    final TextEditingController customController = TextEditingController();
    String? pickedLogoPath;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('New Payment Mode'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: customController,
                decoration: const InputDecoration(
                  hintText: 'Enter payment mode name',
                  border: OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.characters,
                autofocus: true,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  pickedLogoPath != null
                      ? (pickedLogoPath!.startsWith('assets/')
                            ? Image.asset(
                                pickedLogoPath!,
                                width: 40,
                                height: 40,
                                fit: BoxFit.cover,
                              )
                            : (File(pickedLogoPath!).existsSync()
                                  ? Image.file(
                                      File(pickedLogoPath!),
                                      width: 40,
                                      height: 40,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Center(
                                        child: Text(
                                          pickedLogoPath!,
                                          style: const TextStyle(fontSize: 24),
                                        ),
                                      ),
                                    )))
                      : Container(
                          width: 40,
                          height: 40,
                          color: Colors.grey.shade200,
                          child: const Icon(Icons.image),
                        ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () async {
                            final FilePickerResult? result = await FilePicker
                                .platform
                                .pickFiles(type: FileType.image);
                            if (result != null) {
                              setDialogState(
                                () => pickedLogoPath = result.files.single.path,
                              );
                            }
                          },
                          icon: const Icon(Icons.image, size: 16),
                          label: const Text(
                            'IMAGE',
                            style: TextStyle(fontSize: 10),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: () async {
                            final emoji = await _showEmojiPickerDialog();
                            if (emoji != null) {
                              setDialogState(() => pickedLogoPath = emoji);
                            }
                          },
                          icon: const Icon(Icons.emoji_emotions, size: 16),
                          label: const Text(
                            'EMOJI',
                            style: TextStyle(fontSize: 10),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              onPressed: () async {
                if (customController.text.trim().isNotEmpty) {
                  final name = customController.text.trim().toUpperCase();
                  await dbHelper.insertPaymentMode(
                    name,
                    logoPath: pickedLogoPath,
                  );
                  await _loadPaymentModes();
                  entry.detailsController.text = name;
                }
                if (!context.mounted) return;
                Navigator.pop(context);
              },
              child: const Text('ADD'),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _showEmojiPickerDialog() async {
    final TextEditingController emojiController = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter Emoji'),
        content: TextField(
          controller: emojiController,
          decoration: const InputDecoration(
            hintText: 'Type or paste an emoji here',
            border: OutlineInputBorder(),
          ),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 32),
          autofocus: true,
          maxLength: 2, // Allow for multi-character emojis
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(context, emojiController.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (var entry in _entries) {
      entry.dispose();
    }
    super.dispose();
  }
}

class NumericInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;

    // Convert comma to minus immediately (Samsung keyboard workaround)
    final String newText = newValue.text.replaceAll(',', '-');

    // Strict Regex for valid number with optional leading minus and single dot
    if (RegExp(r'^-?\d*\.?\d*$').hasMatch(newText)) {
      return newValue.copyWith(
        text: newText,
        selection: TextSelection.collapsed(
          offset: newText.length,
        ), // Adjust selection if needed, but simple append works best here
      );
    }
    return oldValue;
  }
}
