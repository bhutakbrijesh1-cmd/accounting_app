import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'dart:convert';
import 'database_helper.dart';
import 'add_transaction_page.dart';
import 'party_details_page.dart';
import 'utils/adaptive_layout.dart';
import 'number_formatting.dart';
import 'global_refresh_notifier.dart';

class PendingTransactionsPage extends StatefulWidget {
  const PendingTransactionsPage({super.key});

  @override
  State<PendingTransactionsPage> createState() =>
      _PendingTransactionsPageState();
}

class _PendingTransactionsPageState extends State<PendingTransactionsPage> {
  final dbHelper = DatabaseHelper.instance;
  late Stream<List<Map<String, dynamic>>> _pendingStream;
  bool _isSelectionMode = false;
  bool _isGroupedByParty = false; // New toggle state
  final Set<int> _selectedIds = {};
  final Set<int> _pendingDeletions = {};
  final Map<int, Timer> _deleteTimers = {};
  List<Map<String, dynamic>> _currentItems = [];
  bool _hasChanges = false; // Track if any transactions were resolved/modified

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _pendingStream = dbHelper.getPendingTransactionsStream();
    GlobalRefreshNotifier.instance.addListener(_refreshPending);
  }

  @override
  void dispose() {
    GlobalRefreshNotifier.instance.removeListener(_refreshPending);
    for (var timer in _deleteTimers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  // Helper to map UI labels to standard keys (matching AddTransactionPage)
  String _mapToStandardKey(String uiLabel) {
    final up = uiLabel.toUpperCase().trim();
    if (up == 'RATE') return 'RATE';
    if (up == 'AMOUNT') return 'AMOUNT';
    if (up == 'CTNS') return 'CTNS';
    if (up == 'DETAILS') return 'DETAILS';
    if (up == 'CBM/KG') return 'CBM/KG';
    if (up == 'CBM RATE' || up == 'CBM/KG RATE') return 'CBM/KG RATE';
    if (up == 'T.RATE') return 'T.RATE';
    if (up == 'INVOICE NO.' || up == 'INVOICE NO') return 'INVOICE NO.';
    if (up == 'GST') return 'GST';
    if (up == 'OTHER EXP.' || up == 'OTHER EXP' || up == 'OTHER EXPENSES') {
      return 'OTHER EXPENSES';
    }
    if (up == 'CREDIT AMOUNT' || up == 'CREDIT') return 'CREDIT';
    if (up == 'PARTY NAME') return 'PARTY NAME';
    if (up == 'DATE') return 'DATE';
    if (up == 'TOTAL DEBIT') return 'TOTAL DEBIT';
    return up;
  }

  Future<void> _resolveTransaction(
    int id, {
    bool edit = false,
    Map<String, dynamic>? txData,
  }) async {
    if (edit && txData != null) {
      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => AddTransactionPage(
            partyName: txData['party_name'],
            transaction: txData,
          ),
        ),
      );

      if (result == true) {
        // Database is already updated by AddTransactionPage.
        // Do NOT force resolve here.
        setState(() {
          _hasChanges = true; // Mark that changes were made via edit
        });
      }
    } else {
      if (txData == null) return;

      final String? fieldsString = txData['highlighted_fields'];
      if (fieldsString == null || fieldsString.isEmpty) {
        await dbHelper.resolvePendingTransaction(id);
        return;
      }

      // Standardize keys by trimming
      final List<String> currentHighlights = fieldsString
          .split(',')
          .map((e) => e.trim())
          .toList();
      final Set<String> fieldsToResolve = {};

      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: const Text('Resolve Highlighted Fields'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select fields that are now corrected:',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: currentHighlights.map((field) {
                    final isChecked = fieldsToResolve.contains(field);
                    return FilterChip(
                      label: Text(field),
                      selected: isChecked,
                      onSelected: (val) {
                        setState(() {
                          if (val) {
                            fieldsToResolve.add(field);
                          } else {
                            fieldsToResolve.remove(field);
                          }
                        });
                      },
                      selectedColor: Colors.green.shade100,
                      checkmarkColor: Colors.green,
                    );
                  }).toList(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('CANCEL'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text(
                  'RESOLVE SELECTED',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );

      if (confirmed == true) {
        final List<String> remaining = currentHighlights
            .where((f) => !fieldsToResolve.contains(f))
            .toList();

        // Clean up cell_colors (JSON)
        Map<String, dynamic> newColors = {};
        if (txData['cell_colors'] != null) {
          try {
            final decoded = jsonDecode(txData['cell_colors']);
            if (decoded is Map) {
              newColors = Map<String, dynamic>.from(decoded);
            }
          } catch (e) {
            debugPrint('Error parsing colors: $e');
          }
        }

        // Remove resolved fields from color map
        // Robust Case-Insensitive Removal: Iterate keys to find matches
        for (var f in fieldsToResolve) {
          final targetKey = f.trim().toLowerCase();
          final standardKey = _mapToStandardKey(f).toLowerCase();

          final keysToRemove = newColors.keys.where((k) {
            final currentKey = k.toString().trim().toLowerCase();
            return currentKey == targetKey ||
                currentKey == standardKey ||
                currentKey == f.replaceAll('.', '').toLowerCase();
          }).toList();

          for (var k in keysToRemove) {
            newColors.remove(k);
          }
        }

        final isFullyResolved = remaining.isEmpty;

        await dbHelper.updateTransaction(id, {
          'highlighted_fields': isFullyResolved ? null : remaining.join(','),
          'is_pending': isFullyResolved ? 0 : 1,
          'highlight_color': isFullyResolved
              ? null
              : txData['highlight_color'], // Keep existing color if partial
          'cell_colors': isFullyResolved || newColors.isEmpty
              ? null
              : jsonEncode(newColors),
        });

        if (mounted) {
          setState(() {
            _hasChanges = true; // Mark that changes were made
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isFullyResolved
                    ? 'Transaction Resolved'
                    : 'Selected fields resolved',
              ),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    }
  }

  void _deleteTransaction(int id, {bool showSnackBar = true}) {
    setState(() {
      _pendingDeletions.add(id);
    });

    if (showSnackBar) {
      _showUndoSnackBar({id});
    }

    _deleteTimers[id] = Timer(const Duration(seconds: 1), () async {
      await dbHelper.deleteTransaction(id);
      if (mounted) {
        setState(() {
          _pendingDeletions.remove(id);
          _deleteTimers.remove(id);
          _hasChanges = true; // Mark that changes were made via delete
        });
      }
    });
  }

  void _deleteMultipleTransactions(Set<int> ids) {
    if (ids.isEmpty) return;
    setState(() {
      _pendingDeletions.addAll(ids);
    });
    for (final id in ids) {
      _deleteTransaction(id, showSnackBar: false);
    }
    _showUndoSnackBar(ids);
  }

  void _showUndoSnackBar(Set<int> ids) {
    if (ids.isEmpty) return;
    final label = ids.length == 1
        ? 'Transaction Deleted'
        : '${ids.length} Transactions Deleted';

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        backgroundColor: Colors.transparent,
        elevation: 0,
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0A192F), Color(0xFF1E3A8A)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.7),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.delete_sweep_rounded,
                color: Colors.redAccent,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const Text(
                      'Tap UNDO to restore.',
                      style: TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () {
                  for (final id in ids) {
                    if (_deleteTimers.containsKey(id)) {
                      _deleteTimers[id]?.cancel();
                      _deleteTimers.remove(id);
                      setState(() {
                        _pendingDeletions.remove(id);
                      });
                    }
                  }
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                },
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'UNDO',
                  style: TextStyle(
                    color: Colors.amber,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _enterSelectionMode(int id) {
    setState(() {
      _isSelectionMode = true;
      _selectedIds.clear();
      _selectedIds.add(id);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(int id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) _isSelectionMode = false;
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      final allIds = _currentItems.map((tx) => tx['id'] as int).toSet();
      if (_selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allIds);
        _isSelectionMode = true;
      }
    });
  }

  void _deleteSelected() {
    final ids = Set<int>.from(_selectedIds);
    _exitSelectionMode();
    _deleteMultipleTransactions(ids);
  }

  PreferredSizeWidget _buildAppBar() {
    if (_isSelectionMode) {
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          onPressed: _exitSelectionMode,
        ),
        title: Text(
          'SELECTED: ${_selectedIds.length}',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            letterSpacing: 1,
          ),
        ),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: TextButton.icon(
              onPressed: _toggleSelectAll,
              icon: Icon(
                _selectedIds.containsAll(
                      _currentItems.map((e) => e['id'] as int),
                    )
                    ? Icons.deselect_rounded
                    : Icons.select_all_rounded,
                color: Colors.white,
                size: 20,
              ),
              label: Text(
                _selectedIds.containsAll(
                      _currentItems.map((e) => e['id'] as int),
                    )
                    ? 'DESELECT'
                    : 'SELECT ALL',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(
              Icons.delete_sweep_rounded,
              color: Colors.redAccent,
            ),
            onPressed: _deleteSelected,
          ),
          const SizedBox(width: 8),
        ],
      );
    }
    return AppBar(
      title: const Text(
        'Pending Transactions',
        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
      ),
      backgroundColor: const Color(0xFF1E3A8A),
      iconTheme: const IconThemeData(color: Colors.white),
      actions: [
        TextButton.icon(
          onPressed: () {
            setState(() {
              _isGroupedByParty = !_isGroupedByParty;
            });
          },
          icon: Icon(
            _isGroupedByParty ? Icons.list_rounded : Icons.grid_view_rounded,
            color: Colors.white,
            size: 18,
          ),
          label: Text(
            _isGroupedByParty ? 'SHOW ALL' : 'PARTY WISE',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          style: TextButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.1),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && _hasChanges) {
          // Pass result to indicate changes were made
          Future.microtask(() => Navigator.of(context).pop(true));
        }
      },
      child: Scaffold(
        appBar: _buildAppBar(),
        body: SafeArea(
          left: false,
          right: false,
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _pendingStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final rawList = snapshot.data ?? [];
              final pendingTransactions =
                  rawList; // Show all, including pending deletions for 5s visual
              _currentItems = pendingTransactions;

              if (pendingTransactions.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 64,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No pending transactions',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                );
              } else if (_isGroupedByParty) {
                return _buildGroupedList(pendingTransactions);
              } else {
                return ListView.builder(
                  padding: AdaptiveLayout.getAdaptivePadding(
                    context,
                    portraitH: 16,
                    landscapeH: 8,
                    portraitV: 16,
                    landscapeV: 8,
                    bottomBreath: AdaptiveLayout.kBottomPadding,
                  ),
                  itemCount: pendingTransactions.length,
                  itemBuilder: (context, index) {
                    final tx = pendingTransactions[index];
                    final id = tx['id'] as int;

                    return PendingTransactionCard(
                      key: ValueKey(id),
                      tx: tx,
                      isSelected: _selectedIds.contains(id),
                      isSelectionMode: _isSelectionMode,
                      onTap: () {
                        if (_isSelectionMode) {
                          _toggleSelection(id);
                        } else {
                          _resolveTransaction(id, txData: tx);
                        }
                      },
                      onLongPress: () {
                        if (!_isSelectionMode) _enterSelectionMode(id);
                      },
                      onDelete: () => _deleteTransaction(id),
                      onEdit: () =>
                          _resolveTransaction(id, edit: true, txData: tx),
                      onResolve: () => _resolveTransaction(id, txData: tx),
                      onView: () => _viewPartyTransactions(tx),
                      isDeleting: _pendingDeletions.contains(
                        id,
                      ), // Pass marking
                    );
                  },
                );
              }
            },
          ),
        ),
      ),
    );
  }

  Widget _buildGroupedList(List<Map<String, dynamic>> transactions) {
    // Group by party_name
    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (var tx in transactions) {
      final name = tx['party_name'] ?? 'Unknown';
      if (!grouped.containsKey(name)) grouped[name] = [];
      grouped[name]!.add(tx);
    }

    final sortedKeys = grouped.keys.toList()..sort();

    return ListView.builder(
      padding: AdaptiveLayout.getAdaptivePadding(
        context,
        portraitH: 16,
        landscapeH: 8,
        portraitV: 16,
        landscapeV: 8,
        bottomBreath: AdaptiveLayout.kBottomPadding,
      ),
      itemCount: sortedKeys.length,
      itemBuilder: (context, index) {
        final partyName = sortedKeys[index];
        final partyTx = grouped[partyName]!;

        return Card(
          margin: AdaptiveLayout.getAdaptiveMargin(
            context,
            portraitH: 16,
            landscapeH: 4,
            portraitV: 12,
            landscapeV: 4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
          ),
          elevation: 2,
          color: Colors.white,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              initiallyExpanded: true,
              tilePadding: AdaptiveLayout.getAdaptivePadding(
                context,
                portraitH: 16,
                landscapeH: 8,
                portraitV: 8,
                landscapeV: 4,
              ),
              title: Text(
                partyName,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  color: Color(0xFF1E3A8A),
                ),
              ),
              subtitle: Text(
                '${partyTx.length} PENDING',
                style: TextStyle(
                  color: Colors.red.shade700,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
              backgroundColor: Colors.transparent,
              collapsedBackgroundColor: Colors.transparent,
              childrenPadding: AdaptiveLayout.isLandscape(context)
                  ? const EdgeInsets.fromLTRB(4, 0, 4, 8)
                  : const EdgeInsets.fromLTRB(12, 0, 12, 12),
              children: partyTx.map((tx) {
                final id = tx['id'] as int;
                return PendingTransactionCard(
                  key: ValueKey(id),
                  tx: tx,
                  isSelected: _selectedIds.contains(id),
                  isSelectionMode: _isSelectionMode,
                  onTap: () {
                    if (_isSelectionMode) {
                      _toggleSelection(id);
                    } else {
                      _resolveTransaction(id, txData: tx);
                    }
                  },
                  onLongPress: () => _enterSelectionMode(id),
                  onDelete: () => _deleteTransaction(id),
                  onEdit: () => _resolveTransaction(id, edit: true, txData: tx),
                  onResolve: () => _resolveTransaction(id, txData: tx),
                  onView: () => _viewPartyTransactions(tx),
                  isDeleting: _pendingDeletions.contains(id),
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  Future<void> _viewPartyTransactions(Map<String, dynamic> tx) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PartyDetailsPage(
          partyName: tx['party_name'] ?? 'Unknown Party',
          highlightTxId: tx['id'],
        ),
      ),
    );
    _refreshPending();
  }

  void _refreshPending() {
    setState(() {
      _pendingStream = dbHelper.getPendingTransactionsStream();
    });
  }
}

class PendingTransactionCard extends StatelessWidget {
  final Map<String, dynamic> tx;
  final bool isSelected;
  final bool isSelectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onResolve;
  final VoidCallback onView;
  final bool isDeleting; // New Param

  const PendingTransactionCard({
    required Key key, // Mandatory Key
    required this.tx,
    required this.isSelected,
    required this.isSelectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.onDelete,
    required this.onEdit,
    required this.onResolve,
    required this.onView,
    this.isDeleting = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(tx['date'] ?? '');
    final isCredit = (tx['credit'] ?? 0) > 0; // Derived from data
    final amt = isCredit
        ? tx['credit']
        : tx['total_debit']; // Derived from data
    final int? colorVal = tx['highlight_color']; // Derived from data

    // Color logic derived strictly from data + isSelected state
    final Color cardColor = isDeleting
        ? Colors.red.shade50
        : (isSelected
              ? const Color(0xFFE0F2FE)
              : (colorVal != null ? Color(colorVal) : Colors.amber.shade50));
    final Color effectiveBorderColor = isDeleting
        ? Colors.redAccent.withValues(alpha: 0.5)
        : (isSelected
              ? Colors.blueAccent
              : HSLColor.fromColor(cardColor)
                    .withLightness(
                      (HSLColor.fromColor(cardColor).lightness - 0.1).clamp(
                        0.0,
                        1.0,
                      ),
                    )
                    .toColor());

    return Card(
      margin: AdaptiveLayout.getAdaptiveMargin(
        context,
        portraitH: 0,
        landscapeH: 0,
        portraitV: 8,
        landscapeV: 4,
      ),
      elevation: isSelected ? 4 : 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: effectiveBorderColor,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      color: cardColor,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: isDeleting ? null : onTap, // Disable interaction if deleting
        onLongPress: isDeleting ? null : onLongPress,
        child: Padding(
          padding: AdaptiveLayout.getAdaptivePadding(
            context,
            portraitH: 10,
            landscapeH: 8,
            portraitV: 8,
            landscapeV: 6,
          ),
          child: Opacity(
            // Dim content if deleting
            opacity: isDeleting ? 0.5 : 1.0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (isSelectionMode)
                      Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: Icon(
                          isSelected
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          color: isSelected ? Colors.blueAccent : Colors.grey,
                          size: 22,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tx['party_name'] ?? 'Unknown Party',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            date != null
                                ? DateFormat('dd MMM yyyy').format(date)
                                : 'No Date',
                            style: TextStyle(
                              color: Colors.grey.shade700,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 24,
                      child: ElevatedButton(
                        onPressed: onView,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF1E3A8A),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          elevation: 0,
                          side: BorderSide(color: Colors.grey.shade400),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: const Text(
                          'VIEW',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  tx['details'] ?? '',
                  style: const TextStyle(fontSize: 13),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isCredit ? 'CREDIT: ' : 'DEBIT: ',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isCredit ? Colors.green : Colors.red,
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          formatAmountDisplay(amt ?? 0),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                    // Highlight check box derived from data
                    if (tx['highlighted_fields'] != null &&
                        tx['highlighted_fields'].toString().isNotEmpty)
                      Container(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 0,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: effectiveBorderColor.withValues(alpha: 0.5),
                            width: 1.0,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            'Check: ${tx['highlighted_fields']}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black87,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (!isSelectionMode) ...[
                  const Divider(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: onDelete,
                        icon: const Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: Colors.red,
                        ),
                        tooltip: 'Delete',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        onPressed: onEdit,
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: 20,
                          color: Colors.blue,
                        ),
                        tooltip: 'Edit & Fix',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        height: 30,
                        child: FilledButton.icon(
                          onPressed: onResolve,
                          icon: const Icon(Icons.check, size: 14),
                          label: const Text(
                            'RESOLVE',
                            style: TextStyle(fontSize: 11),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 0,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
