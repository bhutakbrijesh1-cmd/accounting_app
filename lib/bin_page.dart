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
import 'global_refresh_notifier.dart';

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
  late Stream<List<Map<String, dynamic>>> _entriesStream;
  final ScrollController _scrollController = ScrollController();

  // Selection Mode State
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  List<int> _currentEntryIds = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _refresh();
    GlobalRefreshNotifier.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    GlobalRefreshNotifier.instance.removeListener(_refresh);
    _scrollController.dispose();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      _entriesStream = DatabaseHelper.instance.getBinEntriesStream(widget.type);
      _isSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(int id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selectedIds.containsAll(_currentEntryIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(_currentEntryIds);
        _isSelectionMode = true;
      }
    });
  }

  void _bulkRestore() async {
    if (_selectedIds.isEmpty) return;

    // Show a small progress or simple confirmation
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
      _refresh(); // Reset selection mode early for responsiveness

      if (widget.type == 'deleted_transaction') {
        // Efficient Batch Restore
        await DatabaseHelper.instance.restoreTransactionsBatch(ids);
      } else {
        // Fallback loop for other types (parties, etc.)
        for (final id in ids) {
          try {
            await DatabaseHelper.instance.restoreFromBin(id);
          } catch (e) {
            debugPrint('Error restoring $id: $e');
          }
        }
      }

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

  /// TX ka meaningful title nikalo — details ya amount
  String _getTxTitle(Map<String, dynamic> entry) {
    try {
      final rawData = entry['old_data'] as String?;
      if (rawData != null) {
        final data = jsonDecode(rawData) as Map<String, dynamic>;
        final details = data['details']?.toString().trim();
        final amount = data['amount']?.toString();
        final credit = data['credit']?.toString();
        if (details != null && details.isNotEmpty) return details;
        if (amount != null && amount != '0' && amount != 'null') {
          return '₹$amount DR';
        }
        if (credit != null && credit != '0' && credit != 'null') {
          return '₹$credit CR';
        }
      }
    } catch (_) {}
    return entry['description'] as String? ?? 'Transaction';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _isSelectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _isSelectionMode = false),
              ),
              title: Text(
                'SELECTED: ${_selectedIds.length}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: TextButton.icon(
                    onPressed: _toggleSelectAll,
                    icon: Icon(
                      _selectedIds.containsAll(_currentEntryIds)
                          ? Icons.deselect
                          : Icons.select_all,
                      color: Colors.blue.shade900,
                      size: 18,
                    ),
                    label: Text(
                      _selectedIds.containsAll(_currentEntryIds)
                          ? 'DESELECT'
                          : 'SELECT ALL',
                      style: TextStyle(
                        color: Colors.blue.shade900,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      backgroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              backgroundColor: Colors.blue.shade100,
              elevation: 2,
            )
          : null,
      floatingActionButton: (_isSelectionMode && !PermissionService.isReadOnly)
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (PermissionService.canEditTransaction)
                  FloatingActionButton.extended(
                    heroTag: 'restore_bulk',
                    onPressed: _bulkRestore,
                    label: const Text('Restore All'),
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
        child: StreamBuilder<List<Map<String, dynamic>>>(
          stream: _entriesStream,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('Error: ${snapshot.error}'));
            }

            final entries = snapshot.data ?? [];
            _currentEntryIds = entries.map((e) => e['id'] as int).toList();

            if (entries.isEmpty) {
              return const Center(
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
              );
            }

            return ListView.builder(
              controller: _scrollController,
              itemCount:
                  entries.length +
                  (_isSelectionMode ? 1 : 0), // Padding for FAB
              padding: AdaptiveLayout.getAdaptivePadding(
                context,
                portraitH: 8,
                landscapeH: 4,
                portraitV: 8,
                landscapeV: 4,
                bottomBreath: AdaptiveLayout.kBottomPadding,
              ),
              itemBuilder: (context, index) {
                if (_isSelectionMode && index == entries.length) {
                  return const SizedBox(height: 80); // Extra space for FAB
                }

                final entry = entries[index];
                final id = entry['id'] as int;
                final isSelected = _selectedIds.contains(id);
                final timestamp = DateTime.parse(entry['timestamp']);
                final formattedTime = DateFormat(
                  'dd/MM/yyyy HH:mm',
                ).format(timestamp);

                // Customize display based on type
                Color cardColor;
                IconData icon;

                switch (widget.type) {
                  case 'deleted_party':
                    cardColor = Colors.red.shade50;
                    icon = Icons.person_off;
                    break;
                  case 'deleted_transaction':
                    cardColor = Colors.orange.shade50;
                    icon = Icons.delete;
                    break;
                  case 'renamed_party':
                    cardColor = Colors.blue.shade50;
                    icon = Icons.drive_file_rename_outline;
                    break;
                  case 'edited_transaction':
                  default:
                    cardColor = Colors.yellow.shade50;
                    icon = Icons.edit;
                    break;
                }

                return Card(
                  color: isSelected ? const Color(0xFFE0F2FE) : cardColor,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(
                      color: isSelected
                          ? Colors.blueAccent
                          : Colors.transparent,
                      width: isSelected ? 1.5 : 0.5,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: isSelected ? 4 : 1,
                  margin: AdaptiveLayout.getAdaptiveMargin(
                    context,
                    portraitH: 0,
                    landscapeH: 0,
                    portraitV: 8,
                    landscapeV: 4,
                  ),
                  child: ListTile(
                    leading: _isSelectionMode
                        ? Checkbox(
                            value: isSelected,
                            onChanged: (bool? value) => _toggleSelection(id),
                          )
                        : CircleAvatar(
                            backgroundColor: Colors.white,
                            child: Icon(icon, color: Colors.black54, size: 20),
                          ),
                    title: Text(
                      _getTxTitle(entry),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (entry['party_name'] != null)
                          Text(
                            'Party: ${entry['party_name']}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        if (entry['deleted_by_name'] != null &&
                            (entry['deleted_by_name'] as String).isNotEmpty)
                          Row(
                            children: [
                              const Icon(
                                Icons.person_remove,
                                size: 11,
                                color: Colors.redAccent,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'Deleted by: ${entry['deleted_by_name']}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.redAccent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 2),
                        Text(
                          'Time: $formattedTime',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    isThreeLine: true,
                    trailing: (_isSelectionMode || PermissionService.isReadOnly)
                        ? null // No individual restore/actions in selection mode or read-only
                        : IconButton(
                            icon: const Icon(
                              Icons.restore_from_trash,
                              color: Colors.green,
                            ),
                            tooltip: 'Restore',
                            onPressed: () => _confirmRestore(entry),
                          ),
                    onTap: () {
                      if (_isSelectionMode) {
                        _toggleSelection(id);
                      } else {
                        _showDetailsDialog(context, entry);
                      }
                    },
                    onLongPress: () {
                      if (!_isSelectionMode) {
                        setState(() {
                          _isSelectionMode = true;
                          _selectedIds.add(id);
                        });
                      }
                    },
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            // Start timer if not already started? No, builder runs multiple times.
            // We need a timer that updates this state.
            // Better: Use a simple recursive delayed future or Timer in init of a custom widget,
            // but strictly sticking to minimal code:

            // Simplest way: Timer.periodic inside the builder is risky if it rebuilds.
            // Let's launch the timer ONCE from outside or use a small helper widget.
            // For simplicity in this file, I'll use a Future.delayed loop inside the generic dialog logic?
            // No, that's messy.
            // I'll create a local Timer variable in the closure if possible but `showDialog` is async.
            // Helper widget is best.
            return _DelayedDeleteDialog(count: _selectedIds.length);
          },
        );
      },
    );

    if (confirm == true) {
      final List<int> ids = _selectedIds.toList();

      if (widget.type == 'deleted_transaction') {
        // HIGH PERFORMANCE BATCH DELETE
        await DatabaseHelper.instance.bulkDeleteTransactionsPermanently(ids);
      } else {
        // Generic bulk delete for bin entries (parties, etc)
        await DatabaseHelper.instance.bulkDeleteBinEntries(ids);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Items permanently deleted')),
        );
        _refresh();
      }
    }
  }

  Future<void> _confirmRestore(Map<String, dynamic> entry) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore Item?'),
        content: const Text(
          'Do you want to restore this item to the active database?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
            child: const Text('RESTORE', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        // 🛡️ STEP 1: Cloud tombstone PEHLE delete karo
        // Isse realtime listener wapas delete signal nahi bhejega
        final oldDataStr = entry['old_data'] as String?;
        if (oldDataStr != null) {
          try {
            final oldData = Map<String, dynamic>.from(jsonDecode(oldDataStr));
            final serverId =
                oldData['app_sync_id']?.toString() ??
                oldData['server_id']?.toString() ??
                oldData['id']?.toString();
            if (serverId != null && serverId.isNotEmpty) {
              await CloudSyncService.restoreTransaction(serverId);
              debugPrint('[BIN] ✅ Cloud tombstone cleared for $serverId');
            }
          } catch (e) {
            debugPrint('[BIN] Cloud tombstone clear failed: $e');
          }
        }

        // 🔓 STEP 2: Ab local restore karo (cloud safe hai ab)
        await DatabaseHelper.instance.restoreFromBin(entry['id'] as int);

        CloudSyncService.uploadUnsynced();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Item restored successfully'),
              backgroundColor: Colors.green,
            ),
          );
          _refresh();
        }
      } catch (e) {
        if (mounted) {
          _showRestoreErrorDialog(
            context,
            e.toString().replaceAll('Exception:', '').trim(),
          );
        }
      }
    }
  }

  void _showRestoreErrorDialog(BuildContext context, String message) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        elevation: 0,
        backgroundColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.person_off_rounded,
                  size: 40,
                  color: Colors.red.shade400,
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'RESTORATION FAILED',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0A192F),
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey.shade700,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0A192F),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    'UNDERSTOOD',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetailsDialog(BuildContext context, Map<String, dynamic> entry) {
    Map<String, dynamic>? oldData;
    Map<String, dynamic>? newData;

    try {
      if (entry['old_data'] != null) {
        oldData = Map<String, dynamic>.from(jsonDecode(entry['old_data']));
      }
      if (entry['new_data'] != null) {
        newData = Map<String, dynamic>.from(jsonDecode(entry['new_data']));
      }
    } catch (e) {
      debugPrint('Error parsing bin data: $e');
    }

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Entry Details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildDetailRow('Description', entry['description']),
                _buildDetailRow('Timestamp', entry['timestamp']),
                _buildDetailRow('Party', entry['party_name']),
                constDivider(),
                const Text(
                  'Old Data:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                oldData != null
                    ? _buildFormattedDataSection(oldData)
                    : SelectableText(
                        entry['old_data'] ?? 'N/A',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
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
        );
      },
    );
  }

  Widget _buildFormattedDataSection(Map<String, dynamic> data) {
    final List<Widget> rows = [];

    // Date formatting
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

    // Amount/Credit/Debit logic
    final double credit = TypeUtils.tD(data['credit']);
    final double debit = TypeUtils.tD(data['total_debit']);
    final double amount = TypeUtils.tD(data['amount']);

    if (credit != 0) {
      rows.add(_buildDetailRow('Credit', '₹${formatAmountDisplay(credit)}'));
    }
    if (debit != 0) {
      rows.add(_buildDetailRow('Debit', '₹${formatAmountDisplay(debit)}'));
    }
    if (amount != 0 && credit == 0 && debit == 0) {
      rows.add(_buildDetailRow('Amount', '₹${formatAmountDisplay(amount)}'));
    }

    // Other fields
    if (data['details'] != null && data['details'].toString().isNotEmpty) {
      rows.add(_buildDetailRow('Details', data['details'].toString()));
    }
    if (data['invoice_no'] != null &&
        data['invoice_no'].toString().isNotEmpty) {
      rows.add(_buildDetailRow('Invoice No', data['invoice_no'].toString()));
    }
    if (data['ctns'] != null && data['ctns'].toString().isNotEmpty) {
      rows.add(_buildDetailRow('CTNS', data['ctns'].toString()));
    }
    if (data['rate'] != null && (data['rate'] as num) != 0) {
      rows.add(_buildDetailRow('Rate', formatAmountDisplay(data['rate'])));
    }
    if (data['gst'] != null && (data['gst'] as num) != 0) {
      rows.add(_buildDetailRow('GST', '₹${formatAmountDisplay(data['gst'])}'));
    }

    if (rows.isEmpty) {
      return const Text(
        'No details available',
        style: TextStyle(fontSize: 12, color: Colors.grey),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }

  Widget _buildDetailRow(String label, String? value) {
    if (value == null) return const SizedBox.shrink();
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

  Widget constDivider() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Divider(),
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
  int _countdown = 1;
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
