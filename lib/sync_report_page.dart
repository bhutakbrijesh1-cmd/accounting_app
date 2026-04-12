import 'dart:async';
import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/services/cloud_sync_service.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SyncReportPage extends StatefulWidget {
  const SyncReportPage({super.key});

  @override
  State<SyncReportPage> createState() => _SyncReportPageState();
}

class _SyncReportPageState extends State<SyncReportPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = false;
  Map<String, dynamic> _stats = {};
  List<Map<String, dynamic>> _pendingList = [];
  List<Map<String, dynamic>> _recentActivity = [];
  DateTime? _lastSyncTime;
  Timer? _autoRefreshTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadStats();
    // Auto-refresh every 15 seconds
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) _loadStats();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadStats() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);

    try {
      final db = await DatabaseHelper.instance.database;

      // --- Transaction Stats ---
      final totalTx =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT COUNT(*) FROM transactions WHERE is_deleted = 0',
            ),
          ) ??
          0;

      final pendingInsert =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM transactions WHERE sync_status = 'PENDING_INSERT' AND is_deleted = 0",
            ),
          ) ??
          0;

      final pendingUpdate =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM transactions WHERE sync_status = 'PENDING_UPDATE' AND is_deleted = 0",
            ),
          ) ??
          0;

      final pendingDelete =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM transactions WHERE sync_status IN ('PENDING_DELETE', 'PENDING_HARD_DELETE')",
            ),
          ) ??
          0;

      final syncedTx =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM transactions WHERE sync_status = 'SYNCED' AND is_deleted = 0",
            ),
          ) ??
          0;

      final deletedTx =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT COUNT(*) FROM transactions WHERE is_deleted = 1',
            ),
          ) ??
          0;

      // --- Party Stats ---
      final totalParties =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT COUNT(*) FROM parties WHERE is_deleted = 0',
            ),
          ) ??
          0;

      final pendingPartyInsert =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM parties WHERE sync_status = 'PENDING_INSERT' AND is_deleted = 0",
            ),
          ) ??
          0;

      final pendingPartyUpdate =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM parties WHERE sync_status = 'PENDING_UPDATE' AND is_deleted = 0",
            ),
          ) ??
          0;

      final syncedParties =
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM parties WHERE sync_status = 'SYNCED' AND is_deleted = 0",
            ),
          ) ??
          0;

      // --- Pending Items List (for detail view) ---
      final pendingRows = await db.rawQuery('''
        SELECT 
          t.id, t.details, t.amount, t.credit, t.total_debit,
          t.sync_status, t.updated_at, p.name as party_name
        FROM transactions t
        LEFT JOIN parties p ON t.party_id = p.id
        WHERE t.sync_status != 'SYNCED'
        ORDER BY t.updated_at DESC
        LIMIT 100
      ''');

      // --- Recent activity from bin_entries (as a proxy for recent actions) ---
      final recentRows = await db.rawQuery('''
        SELECT description, timestamp, item_type
        FROM bin_entries
        ORDER BY timestamp DESC
        LIMIT 20
      ''');

      // --- Cloud connection check ---
      bool isOnline = false;
      try {
        await Supabase.instance.client
            .from('transactions')
            .select('id')
            .limit(1)
            .timeout(const Duration(seconds: 3));
        isOnline = true;
      } catch (_) {
        isOnline = false;
      }

      final totalPending =
          pendingInsert +
          pendingUpdate +
          pendingDelete +
          pendingPartyInsert +
          pendingPartyUpdate;

      if (mounted) {
        setState(() {
          _stats = {
            'totalTx': totalTx,
            'syncedTx': syncedTx,
            'pendingInsert': pendingInsert,
            'pendingUpdate': pendingUpdate,
            'pendingDelete': pendingDelete,
            'deletedTx': deletedTx,
            'totalParties': totalParties,
            'syncedParties': syncedParties,
            'pendingPartyInsert': pendingPartyInsert,
            'pendingPartyUpdate': pendingPartyUpdate,
            'totalPending': totalPending,
            'isOnline': isOnline,
          };
          _pendingList = pendingRows
              .map((r) => Map<String, dynamic>.from(r))
              .toList();
          _recentActivity = recentRows
              .map((r) => Map<String, dynamic>.from(r))
              .toList();
          _lastSyncTime = DateTime.now();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('SyncReport error: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _triggerSync() async {
    setState(() => _isLoading = true);
    await CloudSyncService.uploadUnsynced();
    await Future.delayed(const Duration(seconds: 2));
    await _loadStats();
  }

  Future<void> _triggerForceResync() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Full Cloud Download'),
        content: const Text(
          'Ye Cloud se SAARA data dobara download karega (naya device setup ke liye).\n\nKya aap sure hain?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DOWNLOAD ALL'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _isLoading = true);
    await CloudSyncService.forceFullResync();
    await Future.delayed(const Duration(seconds: 3));
    await _loadStats();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Full cloud sync complete!'),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalPending = _stats['totalPending'] as int? ?? 0;
    final isOnline = _stats['isOnline'] as bool? ?? false;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Text(
              'SYNC REPORT',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
            if (_lastSyncTime != null)
              Text(
                'Updated: ${DateFormat('HH:mm:ss').format(_lastSyncTime!)}',
                style: const TextStyle(fontSize: 10, color: Colors.white60),
              ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isOnline ? Colors.green.shade700 : Colors.red.shade700,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOnline ? Icons.cloud_done : Icons.cloud_off,
                  size: 12,
                  color: Colors.white,
                ),
                const SizedBox(width: 4),
                Text(
                  isOnline ? 'ONLINE' : 'OFFLINE',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: _isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : const Icon(Icons.refresh),
            onPressed: _isLoading ? null : _loadStats,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: [
            const Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.dashboard_outlined, size: 16),
                  SizedBox(width: 4),
                  Text('Overview', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.pending_actions, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    'Pending ($totalPending)',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            const Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, size: 16),
                  SizedBox(width: 4),
                  Text('Activity', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
            const Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud, size: 16),
                  SizedBox(width: 4),
                  Text('Cloud', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildOverviewTab(),
          _buildPendingTab(),
          _buildActivityTab(),
          _buildCloudTruthTab(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isLoading ? null : _triggerSync,
        icon: const Icon(Icons.sync),
        label: const Text('SYNC NOW'),
        backgroundColor: const Color(0xFF1A237E),
        foregroundColor: Colors.white,
      ),
    );
  }

  Widget _buildOverviewTab() {
    if (_stats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final totalTx = _stats['totalTx'] as int? ?? 0;
    final syncedTx = _stats['syncedTx'] as int? ?? 0;
    final pendingInsert = _stats['pendingInsert'] as int? ?? 0;
    final pendingUpdate = _stats['pendingUpdate'] as int? ?? 0;
    final pendingDelete = _stats['pendingDelete'] as int? ?? 0;
    final deletedTx = _stats['deletedTx'] as int? ?? 0;
    final totalParties = _stats['totalParties'] as int? ?? 0;
    final syncedParties = _stats['syncedParties'] as int? ?? 0;
    final pendingPartyInsert = _stats['pendingPartyInsert'] as int? ?? 0;
    final pendingPartyUpdate = _stats['pendingPartyUpdate'] as int? ?? 0;
    final totalPending = _stats['totalPending'] as int? ?? 0;

    final txSyncPercent = totalTx > 0 ? (syncedTx / totalTx) : 1.0;
    final partySyncPercent = totalParties > 0
        ? (syncedParties / totalParties)
        : 1.0;

    return RefreshIndicator(
      onRefresh: _loadStats,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 💡 Status Chip
          _buildStatusBanner(totalPending),
          const SizedBox(height: 16),

          // Transactions Section
          _buildSectionHeader('📦 Transactions', Icons.receipt_long),
          const SizedBox(height: 8),
          _buildProgressCard(
            label: 'Synced to Cloud',
            count: syncedTx,
            total: totalTx,
            progress: txSyncPercent,
            color: Colors.green,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildMiniStatCard(
                  'New (Upload)',
                  pendingInsert,
                  Icons.cloud_upload,
                  Colors.blue,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMiniStatCard(
                  'Edit (Update)',
                  pendingUpdate,
                  Icons.edit_note,
                  Colors.orange,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMiniStatCard(
                  'Delete Pending',
                  pendingDelete,
                  Icons.delete_outline,
                  Colors.red,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildMiniInfoRow('In Recycle Bin', '$deletedTx', Colors.grey),
          const SizedBox(height: 20),

          // 🔄 Fresh Device Section
          _buildSectionHeader(
            '🆕 Fresh Device Setup',
            Icons.download_for_offline_rounded,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.teal.shade200),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Colors.teal, size: 22),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Naye device pe data nahi aya?\nForce Full Download chalao.',
                    style: TextStyle(fontSize: 12, color: Colors.teal),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _isLoading ? null : _triggerForceResync,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_download, size: 16),
                  label: const Text(
                    'FULL\nDOWNLOAD',
                    style: TextStyle(fontSize: 10, height: 1.2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Parties Section
          _buildSectionHeader('👤 Parties', Icons.people_outline),
          const SizedBox(height: 8),
          _buildProgressCard(
            label: 'Synced to Cloud',
            count: syncedParties,
            total: totalParties,
            progress: partySyncPercent,
            color: Colors.indigo,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildMiniStatCard(
                  'New (Upload)',
                  pendingPartyInsert,
                  Icons.cloud_upload,
                  Colors.blue,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildMiniStatCard(
                  'Edit (Update)',
                  pendingPartyUpdate,
                  Icons.edit_note,
                  Colors.orange,
                ),
              ),
            ],
          ),
          const SizedBox(height: 80), // FAB space
        ],
      ),
    );
  }

  Widget _buildStatusBanner(int totalPending) {
    if (totalPending == 0) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.green.shade200),
        ),
        child: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.green, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '✅ All data is synced!',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.green,
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    'Nothing is waiting to be uploaded to cloud.',
                    style: TextStyle(
                      color: Colors.green.shade700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.amber.shade700,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '⚠️ $totalPending items pending sync',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.amber.shade900,
                    fontSize: 15,
                  ),
                ),
                Text(
                  'Tap "SYNC NOW" to upload these to cloud.',
                  style: TextStyle(color: Colors.amber.shade800, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: const Color(0xFF1A237E)),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
            color: Color(0xFF1A237E),
          ),
        ),
      ],
    );
  }

  Widget _buildProgressCard({
    required String label,
    required int count,
    required int total,
    required double progress,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              Text(
                '$count / $total',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: color,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              backgroundColor: Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 8,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${(progress * 100).toStringAsFixed(1)}% synced',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStatCard(
    String label,
    int count,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: count > 0 ? color.withOpacity(0.3) : Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: count > 0 ? color : Colors.grey),
          const SizedBox(height: 6),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: count > 0 ? color : Colors.grey,
            ),
          ),
          Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildMiniInfoRow(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: color, fontSize: 13)),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingTab() {
    if (_pendingList.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_circle_outline, size: 64, color: Colors.green),
            SizedBox(height: 16),
            Text(
              'No pending items!',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.green,
              ),
            ),
            Text(
              'All data is synced with cloud.',
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      );
    }

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final item in _pendingList) {
      final status = item['sync_status'] as String? ?? 'UNKNOWN';
      grouped.putIfAbsent(status, () => []).add(item);
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: grouped.entries.map((entry) {
        final status = entry.key;
        final items = entry.value;

        Color statusColor;
        IconData statusIcon;
        String statusLabel;

        switch (status) {
          case 'PENDING_INSERT':
            statusColor = Colors.blue;
            statusIcon = Icons.cloud_upload;
            statusLabel = 'New — Waiting to Upload';
            break;
          case 'PENDING_UPDATE':
            statusColor = Colors.orange;
            statusIcon = Icons.edit_note;
            statusLabel = 'Edited — Waiting to Update';
            break;
          case 'PENDING_DELETE':
            statusColor = Colors.red;
            statusIcon = Icons.delete_outline;
            statusLabel = 'Deleted — Waiting to Remove';
            break;
          case 'PENDING_HARD_DELETE':
            statusColor = Colors.red.shade900;
            statusIcon = Icons.delete_forever;
            statusLabel = 'Hard Delete Pending';
            break;
          default:
            statusColor = Colors.grey;
            statusIcon = Icons.help_outline;
            statusLabel = status;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: statusColor.withOpacity(0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(statusIcon, size: 14, color: statusColor),
                        const SizedBox(width: 6),
                        Text(
                          '$statusLabel (${items.length})',
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ...items.take(50).map((item) {
              final partyName = item['party_name'] as String? ?? 'Unknown';
              final details = item['details'] as String? ?? '';
              final amount = item['amount']?.toString() ?? '';
              final credit = item['credit']?.toString() ?? '';
              final updatedAt = item['updated_at'] as String? ?? '';

              String displayAmount = '';
              if (amount.isNotEmpty && amount != '0' && amount != '0.0') {
                displayAmount = '₹$amount DR';
              } else if (credit.isNotEmpty &&
                  credit != '0' &&
                  credit != '0.0') {
                displayAmount = '₹$credit CR';
              }

              String timeStr = '';
              try {
                if (updatedAt.isNotEmpty) {
                  timeStr = DateFormat(
                    'dd MMM, HH:mm',
                  ).format(DateTime.parse(updatedAt).toLocal());
                }
              } catch (_) {}

              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: statusColor.withOpacity(0.2)),
                ),
                color: statusColor.withOpacity(0.03),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: statusColor.withOpacity(0.1),
                    child: Icon(statusIcon, size: 16, color: statusColor),
                  ),
                  title: Text(
                    partyName,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  subtitle: Text(
                    details.isEmpty ? 'No details' : details,
                    style: const TextStyle(fontSize: 11),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (displayAmount.isNotEmpty)
                        Text(
                          displayAmount,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: displayAmount.contains('CR')
                                ? Colors.green
                                : Colors.red,
                          ),
                        ),
                      if (timeStr.isNotEmpty)
                        Text(
                          timeStr,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.grey,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }),
            if (items.length > 50)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '  ...and ${items.length - 50} more items',
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildActivityTab() {
    if (_recentActivity.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.history_toggle_off, size: 64, color: Colors.grey),
            SizedBox(height: 16),
            Text('No recent activity', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _recentActivity.length,
      itemBuilder: (context, index) {
        final item = _recentActivity[index];
        final desc = item['description'] as String? ?? 'Activity';
        final timestamp = item['timestamp'] as String? ?? '';
        final type = item['item_type'] as String? ?? '';

        IconData icon;
        Color color;
        if (type == 'deleted_transaction') {
          icon = Icons.delete_sweep;
          color = Colors.orange;
        } else if (type == 'deleted_party') {
          icon = Icons.person_off;
          color = Colors.red;
        } else {
          icon = Icons.history;
          color = Colors.blue;
        }

        String timeStr = '';
        try {
          if (timestamp.isNotEmpty) {
            final dt = DateTime.parse(timestamp).toLocal();
            timeStr = DateFormat('dd MMM yyyy, HH:mm').format(dt);
          }
        } catch (_) {}

        return ListTile(
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: color.withOpacity(0.1),
            child: Icon(icon, size: 16, color: color),
          ),
          title: Text(desc, style: const TextStyle(fontSize: 13)),
          subtitle: Text(
            timeStr,
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
          dense: true,
        );
      },
    );
  }

  Widget _buildCloudTruthTab() {
    return FutureBuilder<Map<String, int>>(
      future: _fetchCloudTruth(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }
        final data = snapshot.data ?? {};
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'LIVE CLOUD DATABASE (Supabase)',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.blueGrey,
                fontSize: 16,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            _buildSectionHeader('Cloud Parties', Icons.people),
            _buildMiniInfoRow(
              'Total Parties',
              '${data['total_parties'] ?? 0}',
              Colors.indigo,
            ),
            _buildMiniInfoRow(
              'Active Parties',
              '${data['active_parties'] ?? 0}',
              Colors.green,
            ),
            _buildMiniInfoRow(
              'Deleted Parties (Recycle Bin)',
              '${data['deleted_parties'] ?? 0}',
              Colors.red,
            ),
            const SizedBox(height: 20),
            _buildSectionHeader('Cloud Transactions', Icons.receipt_long),
            _buildMiniInfoRow(
              'Total Transactions',
              '${data['total_tx'] ?? 0}',
              Colors.indigo,
            ),
            _buildMiniInfoRow(
              'Active TXs',
              '${data['active_tx'] ?? 0}',
              Colors.green,
            ),
            _buildMiniInfoRow(
              'Deleted TXs (Recycle Bin)',
              '${data['deleted_tx'] ?? 0}',
              Colors.red,
            ),
            const SizedBox(height: 40),
            const Text(
              'Note: Yeh data directly cloud server se fetch kiya gaya hai (bina local db mix kiye). '
              'App vs Cloud ka difference check karne ke liye kaam ayega.',
              style: TextStyle(
                fontStyle: FontStyle.italic,
                fontSize: 12,
                color: Colors.grey,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh Cloud Report'),
            ),
          ],
        );
      },
    );
  }

  Future<Map<String, int>> _fetchCloudTruth() async {
    final client = Supabase.instance.client;

    // Parties
    int activeP = 0, delP = 0;
    try {
      activeP = await client
          .from('parties')
          .count(CountOption.exact)
          .or('is_deleted.eq.false,is_deleted.is.null');
      delP = await client
          .from('parties')
          .count(CountOption.exact)
          .eq('is_deleted', true);
    } catch (_) {}

    // Transactions
    int activeT = 0, delT = 0;
    try {
      activeT = await client
          .from('transactions')
          .count(CountOption.exact)
          .or('is_deleted.eq.false,is_deleted.is.null');
      delT = await client
          .from('transactions')
          .count(CountOption.exact)
          .eq('is_deleted', true);
    } catch (_) {}

    return {
      'total_parties': activeP + delP,
      'active_parties': activeP,
      'deleted_parties': delP,
      'total_tx': activeT + delT,
      'active_tx': activeT,
      'deleted_tx': delT,
    };
  }
} // Class ends
