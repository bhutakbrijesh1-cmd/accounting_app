import 'dart:async';
import 'package:digital_accounts/utils/type_utils.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'database_helper.dart';
import 'utils/adaptive_layout.dart';
import 'number_formatting.dart';
import 'services/permission_service.dart';
import 'services/cloud_sync_service.dart';

class BinPage extends StatelessWidget {
  const BinPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Recycle Bin & History'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Del Parties', icon: Icon(Icons.person_off)),
              Tab(text: 'Del Trans', icon: Icon(Icons.delete_sweep)),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            BinList(type: 'deleted_party'),
            BinList(type: 'deleted_transaction'),
          ],
        ),
      ),
    );
  }
}

class BinList extends StatefulWidget {
  final String type;
  const BinList({super.key, required this.type});

  @override
  State<BinList> createState() => _BinListState();
}

class _BinListState extends State<BinList> {
  final ScrollController _scrollController = ScrollController();
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};

  // Stream subscription for live data
  late Stream<List<Map<String, dynamic>>> _binStream;

  // We keep a local snapshot for selection calculations
  List<Map<String, dynamic>> _currentEntries = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _binStream = DatabaseHelper.instance.getBinEntriesStream(widget.type);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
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
      final allIds = _currentEntries.map((e) => e['id'] as int).toList();
      if (_selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allIds);
        _isSelectionMode = true;
      }
    });
  }

  void _bulkRestore() async {
    if (_selectedIds.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('RESTORE SELECTED'),
        content: Text(
          'Are you sure you want to restore ${_selectedIds.length} items?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('RESTORE'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final ids = List<int>.from(_selectedIds);
      setState(() {
        _selectedIds.clear();
        _isSelectionMode = false;
      });

      if (widget.type == 'deleted_transaction') {
        await DatabaseHelper.instance.restoreTransactionsBatch(ids);
      } else {
        for (final id in ids) {
          try {
            await DatabaseHelper.instance.restoreFromBin(id);
          } catch (e) {
            debugPrint('Restore error: $e');
          }
        }
      }

      // Notify bin stream to refresh
      DatabaseHelper.instance.notifyBinChanged();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Items Restored'),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  void _confirmDelete() async {
    if (_selectedIds.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _DelayedDeleteDialog(count: _selectedIds.length),
    );

    if (confirmed == true) {
      final ids = List<int>.from(_selectedIds);
      setState(() {
        _selectedIds.clear();
        _isSelectionMode = false;
      });

      if (widget.type == 'deleted_transaction') {
        final List<String> serverIdsToDelete = [];
        for (int id in ids) {
          final entry = _currentEntries.firstWhere(
            (e) => e['id'] == id,
            orElse: () => {},
          );
          if (entry.isNotEmpty) {
            final sId = entry['server_id'] as String?;
            if (sId != null) serverIdsToDelete.add(sId);
          }
        }
        if (serverIdsToDelete.isNotEmpty) {
          await CloudSyncService.hardDeleteTransactionsBatch(serverIdsToDelete);
        }
      } else {
        for (int id in ids) {
          try {
            await DatabaseHelper.instance.deleteBinEntry(id, notify: false);
          } catch (e) {
            debugPrint('Delete error: $e');
          }
        }
      }

      // Notify bin stream to refresh
      DatabaseHelper.instance.notifyBinChanged();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Items permanently deleted'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  String _getTxTitle(Map<String, dynamic> entry) {
    try {
      final rawData = entry['old_data'] as String?;
      if (rawData != null) {
        final data = jsonDecode(rawData) as Map<String, dynamic>;
        final details = data['details']?.toString().trim();
        final amount = data['amount']?.toString();
        final credit = data['credit']?.toString();
        if (details != null && details.isNotEmpty) return details;
        if (amount != null && amount != '0' && amount != 'null')
          return '₹$amount DR';
        if (credit != null && credit != '0' && credit != 'null')
          return '₹$credit CR';
      }
    } catch (_) {}
    return entry['description'] as String? ?? 'Transaction';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _binStream,
      builder: (context, snapshot) {
        // Update local snapshot for selection calculations
        final entries = snapshot.data ?? _currentEntries;
        _currentEntries = entries;
        final allIds = entries.map((e) => e['id'] as int).toList();
        final allSelected =
            allIds.isNotEmpty && _selectedIds.containsAll(allIds);

        return Scaffold(
          appBar: _isSelectionMode
              ? AppBar(
                  backgroundColor: const Color(0xFF1E293B),
                  leadingWidth: 40,
                  leading: IconButton(
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    onPressed: () => setState(() {
                      _isSelectionMode = false;
                      _selectedIds.clear();
                    }),
                  ),
                  title: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blueAccent.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.blueAccent.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          color: Colors.blueAccent,
                          size: 14,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '${_selectedIds.length} / ${entries.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    Tooltip(
                      message: allSelected ? 'Deselect All' : 'Select All',
                      child: IconButton(
                        onPressed: _toggleSelectAll,
                        icon: Icon(
                          allSelected
                              ? Icons.deselect_rounded
                              : Icons.select_all_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
                    if (PermissionService.canEditTransaction)
                      Tooltip(
                        message: 'Restore Selected',
                        child: IconButton(
                          icon: const Icon(
                            Icons.restore_from_trash,
                            color: Colors.greenAccent,
                            size: 22,
                          ),
                          onPressed: _bulkRestore,
                        ),
                      ),
                    if (PermissionService.canDeleteData)
                      Tooltip(
                        message: 'Delete Permanently',
                        child: IconButton(
                          icon: const Icon(
                            Icons.delete_forever,
                            color: Colors.redAccent,
                            size: 22,
                          ),
                          onPressed: _confirmDelete,
                        ),
                      ),
                    const SizedBox(width: 4),
                  ],
                )
              : null,
          floatingActionButton:
              (_isSelectionMode && !PermissionService.isReadOnly)
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (PermissionService.canEditTransaction)
                      FloatingActionButton.extended(
                        heroTag: 'restore_bulk',
                        onPressed: _bulkRestore,
                        label: const Text('Restore'),
                        icon: const Icon(Icons.restore_from_trash),
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                      ),
                    const SizedBox(height: 12),
                    if (PermissionService.canDeleteData)
                      FloatingActionButton.extended(
                        heroTag: 'delete_bulk',
                        onPressed: _confirmDelete,
                        label: Text('Delete (${_selectedIds.length})'),
                        icon: const Icon(Icons.delete_forever),
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                      ),
                  ],
                )
              : null,
          body: SafeArea(
            left: false,
            right: false,
            child: entries.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.history, size: 64, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No history found (last 30 days)',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    itemCount: entries.length,
                    padding: AdaptiveLayout.getAdaptivePadding(
                      context,
                      portraitH: 8,
                      landscapeH: 4,
                      portraitV: 8,
                      landscapeV: 4,
                      bottomBreath: AdaptiveLayout.kBottomPadding,
                    ),
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final id = entry['id'] as int;
                      final isSelected = _selectedIds.contains(id);
                      final String timestampStr =
                          entry['timestamp'] ??
                          DateTime.now().toIso8601String();
                      DateTime timestamp;
                      try {
                        timestamp = DateTime.parse(timestampStr);
                      } catch (_) {
                        timestamp = DateTime.now();
                      }
                      final formattedTime = DateFormat(
                        'dd/MM/yyyy HH:mm',
                      ).format(timestamp);

                      IconData icon;
                      Color cardColor;
                      switch (widget.type) {
                        case 'deleted_party':
                          cardColor = Colors.red.shade50;
                          icon = Icons.person_off;
                          break;
                        case 'deleted_transaction':
                          cardColor = Colors.orange.shade50;
                          icon = Icons.delete;
                          break;
                        default:
                          cardColor = Colors.blue.shade50;
                          icon = Icons.history;
                      }

                      // Parse old_data for amount/credit/debit
                      Map<String, dynamic> txData = {};
                      try {
                        if (entry['old_data'] != null) {
                          txData = Map<String, dynamic>.from(
                            jsonDecode(entry['old_data'] as String),
                          );
                        }
                      } catch (_) {}

                      final double credit = TypeUtils.tD(txData['credit']);
                      final double debit = TypeUtils.tD(
                        txData['total_debit'] ?? txData['amount'],
                      );
                      final String partyName =
                          entry['party_name'] as String? ?? '';
                      final String deletedBy =
                          entry['deleted_by_name'] as String? ?? '';
                      final String details = _getTxTitle(entry);

                      String amountText = '';
                      Color amountColor = Colors.grey;
                      if (credit > 0) {
                        amountText = '+₹${formatAmountDisplay(credit)}';
                        amountColor = Colors.green.shade700;
                      } else if (debit > 0) {
                        amountText = '-₹${formatAmountDisplay(debit)}';
                        amountColor = Colors.red.shade700;
                      }

                      return Card(
                        color: isSelected ? const Color(0xFFE0F2FE) : cardColor,
                        margin: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 4,
                        ),
                        elevation: isSelected ? 3 : 1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: isSelected
                              ? const BorderSide(
                                  color: Colors.blueAccent,
                                  width: 1.5,
                                )
                              : BorderSide.none,
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => _isSelectionMode
                              ? _toggleSelection(id)
                              : _showDetailsDialog(context, entry),
                          onLongPress: () {
                            setState(() {
                              _isSelectionMode = true;
                              _selectedIds.add(id);
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // Leading: checkbox or icon
                                if (_isSelectionMode)
                                  Checkbox(
                                    value: isSelected,
                                    onChanged: (_) => _toggleSelection(id),
                                  )
                                else
                                  CircleAvatar(
                                    backgroundColor:
                                        widget.type == 'deleted_transaction'
                                        ? Colors.orange.shade100
                                        : Colors.red.shade100,
                                    child: Icon(
                                      icon,
                                      size: 18,
                                      color:
                                          widget.type == 'deleted_transaction'
                                          ? Colors.orange.shade800
                                          : Colors.red.shade800,
                                    ),
                                  ),
                                const SizedBox(width: 10),
                                // Main content
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // Row 1: Title + Amount
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              details,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (amountText.isNotEmpty)
                                            Text(
                                              amountText,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13,
                                                color: amountColor,
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      // Row 2: Party name
                                      if (partyName.isNotEmpty)
                                        Row(
                                          children: [
                                            const Icon(
                                              Icons.store_rounded,
                                              size: 11,
                                              color: Colors.blueGrey,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              partyName,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.blueGrey,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      const SizedBox(height: 2),
                                      // Row 3: Deleted by + Time
                                      Row(
                                        children: [
                                          if (deletedBy.isNotEmpty) ...[
                                            const Icon(
                                              Icons.person_remove_rounded,
                                              size: 11,
                                              color: Colors.redAccent,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              deletedBy,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.redAccent,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                          const Icon(
                                            Icons.access_time_rounded,
                                            size: 11,
                                            color: Colors.grey,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            formattedTime,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        );
      },
    );
  }

  void _showDetailsDialog(BuildContext context, Map<String, dynamic> entry) {
    Map<String, dynamic>? oldData;
    Map<String, dynamic>? newData;
    try {
      if (entry['old_data'] != null)
        oldData = Map<String, dynamic>.from(jsonDecode(entry['old_data']));
      if (entry['new_data'] != null)
        newData = Map<String, dynamic>.from(jsonDecode(entry['new_data']));
    } catch (e) {
      debugPrint('Error parsing bin data: $e');
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Entry Details'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDetailRow('Description', entry['description']),
              _buildDetailRow('Timestamp', entry['timestamp']),
              _buildDetailRow('Party', entry['party_name']),
              _buildDetailRow('Deleted By', entry['deleted_by_name']),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(),
              ),
              const Text(
                'Old Data:',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (oldData != null)
                _buildFormattedDataSection(oldData)
              else
                SelectableText(
                  entry['old_data'] ?? 'N/A',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              if (newData != null) ...[
                const SizedBox(height: 16),
                const Text(
                  'New Data:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                _buildFormattedDataSection(newData),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }

  Widget _buildFormattedDataSection(Map<String, dynamic> data) {
    final List<Widget> rows = [];
    if (data['date'] != null) {
      try {
        final date = DateTime.parse(data['date']);
        rows.add(
          _buildDetailRow('Date', DateFormat('dd/MM/yyyy').format(date)),
        );
      } catch (_) {
        rows.add(_buildDetailRow('Date', data['date'].toString()));
      }
    }
    final double credit = TypeUtils.tD(data['credit']);
    final double debit = TypeUtils.tD(data['total_debit']);
    final double amount = TypeUtils.tD(data['amount']);
    if (credit != 0)
      rows.add(_buildDetailRow('Credit', '₹${formatAmountDisplay(credit)}'));
    if (debit != 0)
      rows.add(_buildDetailRow('Debit', '₹${formatAmountDisplay(debit)}'));
    if (amount != 0 && credit == 0 && debit == 0)
      rows.add(_buildDetailRow('Amount', '₹${formatAmountDisplay(amount)}'));
    if (data['details'] != null && data['details'].toString().isNotEmpty)
      rows.add(_buildDetailRow('Details', data['details'].toString()));
    if (data['invoice_no'] != null && data['invoice_no'].toString().isNotEmpty)
      rows.add(_buildDetailRow('Invoice No', data['invoice_no'].toString()));
    if (data['ctns'] != null && data['ctns'].toString().isNotEmpty)
      rows.add(_buildDetailRow('CTNS', data['ctns'].toString()));
    if (data['rate'] != null && (data['rate'] as num) != 0)
      rows.add(_buildDetailRow('Rate', formatAmountDisplay(data['rate'])));
    if (rows.isEmpty)
      return const Text(
        'No details available',
        style: TextStyle(fontSize: 12, color: Colors.grey),
      );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }

  Widget _buildDetailRow(String label, String? value) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              '$label:',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }
}

class _DelayedDeleteDialog extends StatefulWidget {
  final int count;
  const _DelayedDeleteDialog({required this.count});

  @override
  State<_DelayedDeleteDialog> createState() => _DelayedDeleteDialogState();
}

class _DelayedDeleteDialogState extends State<_DelayedDeleteDialog> {
  int _countdown = 3;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          if (_countdown > 0) {
            _countdown--;
          } else {
            _timer.cancel();
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool canDelete = _countdown == 0;
    return AlertDialog(
      title: const Text('Confirm Deletion'),
      content: Text(
        'Are you sure you want to permanently delete ${widget.count} items? This action cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: canDelete ? () => Navigator.pop(context, true) : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.red,
            foregroundColor: Colors.white,
          ),
          child: Text(canDelete ? 'DELETE FOREVER' : 'DELETE ($_countdown)'),
        ),
      ],
    );
  }
}
