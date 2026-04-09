import 'dart:convert';
import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqflite/sqflite.dart';
import '../database_helper.dart';
import 'cloud_sync_service.dart';

class IntegritySyncService {
  static final _supabase = Supabase.instance.client;
  static final _db = DatabaseHelper.instance;

  /// THE HANDSHAKE: Quick global check for data parity.
  /// Returns [true] if data is in sync, [false] if reconciliation is needed.
  static Future<bool> performHandshake() async {
    try {
      debugPrint('🤝 [INTEGRITY] Starting Handshake...');

      // 1. Get Local Stats
      final localStats = await _db.getIntegrityStats();

      // 2. Get Cloud Stats via RPC
      final cloudRes = await _supabase.rpc('get_sync_integrity_stats');

      if (cloudRes == null) return true;

      // 3. Compare Transaction Stats (Count & Sums)
      final bool txMatch =
          localStats['tx']['cnt'] == cloudRes['tx']['cnt'] &&
          (localStats['tx']['dr'] - (cloudRes['tx']['dr'] as num)).abs() <
              0.01 &&
          (localStats['tx']['cr'] - (cloudRes['tx']['cr'] as num)).abs() < 0.01;

      // 4. Compare Party Stats (Count)
      final bool ptMatch = localStats['pt']['cnt'] == cloudRes['pt']['cnt'];

      // 5. Compare Member Stats (Count)
      final bool mbMatch = localStats['mb']['cnt'] == cloudRes['mb']['cnt'];

      if (txMatch && ptMatch && mbMatch) {
        debugPrint('✅ [INTEGRITY] Handshake Successful. System in sync.');
        return true;
      }

      debugPrint('🚨 [INTEGRITY] Handshake Failed. Mismatch detected.');
      debugPrint(
        "   TX: Local(${localStats['tx']['cnt']}) vs Cloud(${cloudRes['tx']['cnt']})",
      );
      debugPrint(
        "   PT: Local(${localStats['pt']['cnt']}) vs Cloud(${cloudRes['pt']['cnt']})",
      );
      debugPrint(
        "   MB: Local(${localStats['mb']['cnt']}) vs Cloud(${cloudRes['mb']['cnt']})",
      );

      return false;
    } catch (e) {
      debugPrint('⚠️ [INTEGRITY] Handshake Error: $e');
      return true; // Assume sync if error to avoid infinite loops, but log it
    }
  }

  /// RECONCILIATION: Detailed UUID-based parity check.
  static Future<void> reconcileAll() async {
    debugPrint('🔍 [RECONCILE] Initiating targeted parity check...');

    await reconcileTransactions();
    await reconcileParties();
    await reconcileMembers();

    debugPrint('✅ [RECONCILE] Complete.');
  }

  static Future<void> reconcileTransactions() async {
    try {
      // 1. Get Lists
      final localList = await _db.getTransactionParityList();
      final cloudRes = await _supabase.rpc('get_transaction_uuids');

      final cloudList = List<Map<String, dynamic>>.from(cloudRes);

      final Map<String, String> localMap = {
        for (var item in localList) item['u'].toString(): item['t'].toString(),
      };

      final Map<String, String> cloudMap = {
        for (var item in cloudList) item['u'].toString(): item['t'].toString(),
      };

      // 2. Identify Disparities
      final List<String> toPull = [];
      final List<String> toPush = [];

      // Find missing in local or newer in cloud
      for (var entry in cloudMap.entries) {
        final id = entry.key;
        final cloudTs = DateTime.parse(entry.value);

        if (!localMap.containsKey(id)) {
          toPull.add(id);
        } else {
          final localTs = DateTime.parse(localMap[id]!);
          if (cloudTs.isAfter(localTs)) {
            toPull.add(id);
          }
        }
      }

      // Find missing in cloud (only if NOT marked as deleted in cloud)
      for (var id in localMap.keys) {
        if (!cloudMap.containsKey(id)) {
          toPush.add(id);
        }
      }

      debugPrint(
        '📊 [RECONCILE-TX] To Pull: ${toPull.length}, To Push: ${toPush.length}',
      );

      // 3. Execute Targeted Sync
      if (toPull.isNotEmpty) {
        debugPrint(
          '📥 [RECONCILE-TX] Pulling ${toPull.length} missing/stale transactions...',
        );
        final pulled = await _supabase
            .from('transactions')
            .select()
            .inFilter('id', toPull);

        for (var txData in pulled) {
          final tx = Map<String, dynamic>.from(txData);
          final String txUuid = tx['id'].toString();

          // 🛡️ CRITICAL: Skip cloud-deleted records — do NOT pull them back!
          final bool isCloudDeleted =
              tx['is_deleted'] == true ||
              tx['is_deleted'] == 1 ||
              tx['is_deleted'] == 'true';

          if (isCloudDeleted) {
            debugPrint(
              '🛡️ [RECONCILE] Skipping soft-deleted TX $txUuid from cloud pull',
            );
            // Just ensure it's marked deleted locally too
            await _db.softDeleteTransactionByServerId(txUuid);
            continue;
          }

          // Find local party ID from party UUID
          final partySId = tx['party_id']?.toString();
          if (partySId != null) {
            final int? localPId = await _db.getLocalIdByServerId(
              'parties',
              partySId,
            );
            if (localPId != null) {
              tx['party_id'] = localPId;
              tx['app_sync_id'] = txUuid;
              tx['server_id'] = txUuid;
              tx['sync_status'] = 'SYNCED';
              tx['is_deleted'] = 0;
              tx['is_pending'] = (tx['is_pending'] == true) ? 1 : 0;

              debugPrint(
                '🔍 [INTEGRITY-DEBUG] TX $txUuid: is_deleted=${tx['is_deleted']}',
              );

              await _db.insertTransaction(tx, notify: false);
            }
          }
        }
        _db.notifyTransactionsChanged();
      }

      if (toPush.isNotEmpty) {
        debugPrint(
          '📤 [RECONCILE-TX] Detected ${toPush.length} transactions missing in cloud. Triggering upload...',
        );
        // uploadUnsynced will handle this in the next refresh cycle
        CloudSyncService.uploadUnsynced();
      }
    } catch (e) {
      debugPrint('❌ [RECONCILE-TX] Error: $e');
    }
  }

  static Future<void> reconcileParties() async {
    try {
      final localList = await _db.getPartyParityList();
      final cloudRes = await _supabase.rpc('get_party_parity_list');
      final cloudList = List<Map<String, dynamic>>.from(cloudRes);

      final Map<String, Map<String, dynamic>> localMap = {
        for (var item in localList) item['u'].toString(): item,
      };

      for (var cloudItem in cloudList) {
        final id = cloudItem['u'].toString();
        final cloudHash = cloudItem['h'].toString();

        if (!localMap.containsKey(id)) {
          // Party missing locally - handled by startGlobalSync catch-up
          continue;
        }

        final localHash = localMap[id]!['h'].toString();
        if (cloudHash != localHash) {
          debugPrint(
            '🔄 [RECONCILE-PT] Hash mismatch for party $id. Local: $localHash, Cloud: $cloudHash',
          );
          // Pull fresh data for this party
          final fresh = await _supabase
              .from('parties')
              .select()
              .eq('id', id)
              .single();

          final int localId = await _db.findOrCreateParty(fresh['name']);
          await _db.updatePartyLocally(localId, {
            'mobile': fresh['mobile'],
            'email': fresh['email'],
            'password': fresh['password'],
            'updated_at': fresh['updated_at'],
            'is_active': (fresh['is_active'] == true) ? 1 : 0,
            'is_deleted': (fresh['is_deleted'] == true) ? 1 : 0,
            'server_id': id,
            'sync_status': 'SYNCED',
          }, notify: false);

          debugPrint("✅ [RECONCILE-PT] Updated Party: ${fresh['name']}");
        }
      }
      _db.notifyPartiesChanged();
    } catch (e) {
      debugPrint('❌ [RECONCILE-PT] Error: $e');
    }
  }

  static Future<void> reconcileMembers() async {
    try {
      final localList = await _db.getMemberParityList();
      final cloudRes = await _supabase.rpc('get_member_parity_list');
      final cloudList = List<Map<String, dynamic>>.from(cloudRes);

      final Map<String, Map<String, dynamic>> localMap = {
        for (var item in localList) item['u'].toString(): item,
      };

      for (var cloudItem in cloudList) {
        final id = cloudItem['u'].toString();
        final cloudHash = cloudItem['h'].toString();

        if (!localMap.containsKey(id)) {
          // New member added in cloud
          final fresh = await _supabase
              .from('admin_members')
              .select()
              .eq('id', id)
              .single();
          await _db.database.then(
            (db) => db.insert('admin_members', {
              'id': id,
              'name': fresh['name'],
              'mobile': fresh['mobile'],
              'email': fresh['email'],
              'role': fresh['role'],
              'password': fresh['password'],
              'is_active': (fresh['is_active'] == true) ? 1 : 0,
              'updated_at': fresh['updated_at'],
            }, conflictAlgorithm: ConflictAlgorithm.replace),
          );
          continue;
        }

        final localHash = localMap[id]!['h'].toString();
        if (cloudHash != localHash) {
          debugPrint('🔄 [RECONCILE-MB] Hash mismatch for member $id.');
          final fresh = await _supabase
              .from('admin_members')
              .select()
              .eq('id', id)
              .single();
          await _db.database.then(
            (db) => db.update(
              'admin_members',
              {
                'name': fresh['name'],
                'mobile': fresh['mobile'],
                'email': fresh['email'],
                'role': fresh['role'],
                'password': fresh['password'],
                'is_active': (fresh['is_active'] == true) ? 1 : 0,
                'updated_at': fresh['updated_at'],
              },
              where: 'id = ?',
              whereArgs: [id],
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('❌ [RECONCILE-MB] Error: $e');
    }
  }

  /// PERFORMANCE: Predict KB usage
  static void logPredictedUsage(int txCount) {
    // Avg TX size compressed is ~0.3 KB
    final double kb = txCount * 0.32;
    debugPrint(
      '💡 [PERF] Predicted KB for $txCount transactions: ${kb.toStringAsFixed(2)} KB (Gzipped)',
    );
  }
}

class GzipHelper {
  static String compress(String json) {
    final List<int> bytes = utf8.encode(json);
    final List<int>? compressed = GZipEncoder().encode(bytes);
    return base64.encode(compressed ?? []);
  }

  static String decompress(String base64String) {
    final List<int> bytes = base64.decode(base64String);
    final List<int> decompressed = GZipDecoder().decodeBytes(bytes);
    return utf8.decode(decompressed);
  }
}
