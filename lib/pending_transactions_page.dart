import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'database_helper.dart';
import 'add_transaction_page.dart';

class PendingTransactionsPage extends StatefulWidget {
  const PendingTransactionsPage({super.key});

  @override
  State<PendingTransactionsPage> createState() => _PendingTransactionsPageState();
}

class _PendingTransactionsPageState extends State<PendingTransactionsPage> {
  final dbHelper = DatabaseHelper.instance;
  late Stream<List<Map<String, dynamic>>> _pendingStream;
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  final Set<int> _pendingDeletions = {};
  final Map<int, Timer> _deleteTimers = {};
  List<Map<String, dynamic>> _currentItems = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    _pendingStream = dbHelper.getPendingTransactionsStream();
  }

  Future<void> _resolveTransaction(int id, {bool edit = false, Map<String, dynamic>? txData}) async {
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
         await dbHelper.resolvePendingTransaction(id);
      }
    } else {
        if (txData == null) return;
        
        final String? fieldsString = txData['highlighted_fields'];
        if (fieldsString == null || fieldsString.isEmpty) {
           await dbHelper.resolvePendingTransaction(id);
           return;
        }

        final List<String> currentHighlights = fieldsString.split(',');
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
                  const Text('Select fields that are now corrected:', style: TextStyle(fontSize: 12, color: Colors.grey)),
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
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('RESOLVE SELECTED', style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),
        );

        if (confirmed == true) {
            final List<String> remaining = currentHighlights.where((f) => !fieldsToResolve.contains(f)).toList();
            await dbHelper.resolvePendingTransaction(id, remainingFields: remaining);
            if (mounted) {
               ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                 content: Text(remaining.isEmpty ? 'Transaction Resolved' : 'Selected fields resolved'), 
                 backgroundColor: Colors.green
               ));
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

    _deleteTimers[id] = Timer(const Duration(seconds: 5), () async {
      try {
        final db = await dbHelper.database;
        final List<Map<String, dynamic>> maps = await db.query('transactions', where: 'id = ?', whereArgs: [id]);
        if (maps.isNotEmpty) {
          final tx = maps.first;
          final party = await db.query('parties', columns: ['name'], where: 'id = ?', whereArgs: [tx['party_id']]);
          final partyName = party.isNotEmpty ? party.first['name'] as String : 'Unknown Party';
          
          await dbHelper.addToBin(
            itemType: 'deleted_transaction',
            description: 'Deleted pending transaction',
            partyName: partyName,
            oldData: tx,
          );
        }
      } catch (e) {
        debugPrint('Error backing up pending transaction: $e');
      }

      await dbHelper.deleteTransaction(id);
      if (mounted) {
        setState(() {
          _pendingDeletions.remove(id);
          _deleteTimers.remove(id);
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
    final label = ids.length == 1 ? 'Transaction Deleted' : '${ids.length} Transactions Deleted';
    
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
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
              const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                    const Text('You have 5 seconds to restore.', style: TextStyle(color: Colors.white70, fontSize: 11)),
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
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: const Text('UNDO', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.w900, letterSpacing: 0.5)),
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
        title: Text('SELECTED: ${_selectedIds.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 1)),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: TextButton.icon(
              onPressed: _toggleSelectAll,
              icon: Icon(
                _selectedIds.containsAll(_currentItems.map((e) => e['id'] as int)) ? Icons.deselect_rounded : Icons.select_all_rounded,
                color: Colors.white,
                size: 20,
              ),
              label: Text(
                _selectedIds.containsAll(_currentItems.map((e) => e['id'] as int)) ? 'DESELECT' : 'SELECT ALL',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
              ),
              style: TextButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
            onPressed: _deleteSelected,
          ),
          const SizedBox(width: 8),
        ],
      );
    }
    return AppBar(
      title: const Text('Pending Transactions', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
      backgroundColor: const Color(0xFF1E3A8A),
      iconTheme: const IconThemeData(color: Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _buildAppBar(),
      body: SafeArea(
        left: false,
        top: false,
        child: StreamBuilder<List<Map<String, dynamic>>>(
          stream: _pendingStream,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            final rawList = snapshot.data ?? [];
            final pendingTransactions = rawList.where((tx) => !_pendingDeletions.contains(tx['id'])).toList();
            _currentItems = pendingTransactions;
            
            if (pendingTransactions.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle_outline, size: 64, color: Colors.grey.shade400),
                    const SizedBox(height: 16),
                    Text('No pending transactions', style: TextStyle(color: Colors.grey.shade600, fontSize: 16)),
                  ],
                ),
              );
            } else {
              return ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: pendingTransactions.length,
                itemBuilder: (context, index) {
                  final tx = pendingTransactions[index];
                  final id = tx['id'] as int;
                  final isSelected = _selectedIds.contains(id);
                  final date = DateTime.tryParse(tx['date'] ?? '');
                  final isCredit = (tx['credit'] ?? 0) > 0;
                  final amt = isCredit ? tx['credit'] : tx['total_debit'];
                  final int? colorVal = tx['highlight_color'];
                  final Color cardColor = isSelected ? const Color(0xFFE0F2FE) : (colorVal != null ? Color(colorVal) : Colors.amber.shade50);
                  final Color effectiveBorderColor = isSelected ? Colors.blueAccent : HSLColor.fromColor(cardColor).withLightness((HSLColor.fromColor(cardColor).lightness - 0.1).clamp(0.0, 1.0)).toColor();

                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    elevation: isSelected ? 4 : 2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12), 
                      side: BorderSide(color: effectiveBorderColor, width: isSelected ? 1.5 : 1.0)
                    ),
                    color: cardColor,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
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
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                if (_isSelectionMode)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8.0),
                                    child: Icon(isSelected ? Icons.check_circle_rounded : Icons.circle_outlined, color: isSelected ? Colors.blueAccent : Colors.grey, size: 22),
                                  ),
                                Expanded(
                                  child: Text(
                                    tx['party_name'] ?? 'Unknown Party',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.5),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text('PENDING', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black54)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(date != null ? DateFormat('dd MMM yyyy').format(date) : 'No Date', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                            const SizedBox(height: 4),
                            Text(tx['details'] ?? '', style: const TextStyle(fontSize: 14)),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 16,
                              runSpacing: 8,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      isCredit ? 'CREDIT: ' : 'DEBIT: ',
                                      style: TextStyle(fontWeight: FontWeight.bold, color: isCredit ? Colors.green : Colors.red, fontSize: 12),
                                    ),
                                    Text(
                                      '₹${amt?.toStringAsFixed(2) ?? '0.00'}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                    ),
                                  ],
                                ),
                                if (tx['highlighted_fields'] != null && tx['highlighted_fields'].toString().isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.symmetric(horizontal: 0, vertical: 8), 
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.6),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: effectiveBorderColor.withValues(alpha: 0.5), width: 1.0),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      child: Text(
                                        'Check: ${tx['highlighted_fields']}',
                                        style: const TextStyle(fontSize: 12, color: Colors.black87, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (!_isSelectionMode) ...[
                              const Divider(height: 24),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  IconButton(
                                    onPressed: () => _deleteTransaction(tx['id']),
                                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                                    tooltip: 'Delete',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  const SizedBox(width: 16),
                                  IconButton(
                                    onPressed: () => _resolveTransaction(tx['id'], edit: true, txData: tx),
                                    icon: const Icon(Icons.edit_outlined, color: Colors.blue),
                                    tooltip: 'Edit & Fix',
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  const SizedBox(width: 16),
                                  FilledButton.icon(
                                    onPressed: () => _resolveTransaction(tx['id'], txData: tx),
                                    icon: const Icon(Icons.check, size: 16),
                                    label: const Text('RESOLVE'),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.green,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      minimumSize: const Size(0, 36),
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                ],
                              )
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            }
          },
        ),
      ),
    );
  }
}
