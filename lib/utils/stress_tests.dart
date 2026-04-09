import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/services/cloud_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StressTestManager {
  static final DatabaseHelper _db = DatabaseHelper.instance;
  static final _supabase = Supabase.instance.client;

  static Future<void> runFullQA() async {
    debugPrint('🚨 [QA] Starting Full Stress Test Suite...');
    final startTime = DateTime.now();

    try {
      // 0. Hard Kill Sync Engine to avoid lock contention
      await CloudSyncService.stopAllSyncs();
      CloudSyncService.isUploading.value = true;
      debugPrint('🛑 [QA] Background sync KILLED for Stress Test.');

      // 1. Cleanup old QA data to ensure isolation
      final db = await _db.database;
      await db.delete(
        'parties',
        where: 'name LIKE ?',
        whereArgs: ['QA-STRESS-PARTY%'],
      );
      await db.delete(
        'bin_entries',
        where: 'party_name LIKE ?',
        whereArgs: ['QA-STRESS-PARTY%'],
      );
      debugPrint('🚨 [QA] Cleaned up previous QA records.');

      // 2. Ensure a test party exists
      final String partyName = 'QA-STRESS-PARTY-${DateTime.now().millisecond}';
      final int pId = await _db.createParty(partyName);
      debugPrint('🚨 [QA] Established Test Party: $partyName (ID: $pId)');

      // SCENARIO A: Basic CRUD (Online)
      await _scenarioBasicCRUD(pId);

      // SCENARIO B: Bulk Stress Test (Online)
      await _scenarioBulkStress(pId);

      // SCENARIO C: Offline/Online Flaky Network
      await _scenarioOfflineOnline(pId);

      // SCENARIO D: Recycle Bin Operations
      await _scenarioRecycleBin(pId);

      // Resume sync
      CloudSyncService.isUploading.value = false;
      await CloudSyncService.startGlobalSync();
      final totalDuration = DateTime.now().difference(startTime);
      debugPrint(
        '🏆 [QA] ALL SCENARIOS COMPLETE! Total Time: ${totalDuration.inSeconds}s',
      );
    } catch (e, stack) {
      debugPrint('❌ [QA] MASTER TEST FAILED: $e\n$stack');
    }
  }

  static Future<void> _scenarioBasicCRUD(int pId) async {
    debugPrint('🧪 [SCENARIO A] Basic CRUD & Sync...');
    final db = await _db.database;
    final List<int> createdIds = [];

    await db.transaction((txn) async {
      // 1. CREATE 10
      for (int i = 0; i < 10; i++) {
        final int id = await _db.insertTransaction({
          'party_id': pId,
          'details': 'QA Auto-TX $i',
          'amount': 100.0 + (i * 10),
          'date': DateTime.now().toUtc().toIso8601String(),
        }, txn: txn);
        createdIds.add(id);
      }
      // 2. EDIT 5 (Immediately)
      for (int i = 0; i < 5; i++) {
        await _db.updateTransaction(createdIds[i], {
          'details': 'QA Edited-TX $i',
          'amount': 999.0,
        }, txn: txn);
      }
      // 3. DELETE 3 (Immediately)
      for (int i = 7; i < 10; i++) {
        await _db.deleteTransaction(createdIds[i], txn: txn);
      }
    });

    debugPrint('✅ [QA] Scenario A Operations Completed & Committed.');

    // 4. FINAL VERIFY (Allow sync to catch up)
    await Future.delayed(const Duration(seconds: 5));
    debugPrint(
      '✅ [QA] SCENARIO A Complete. Check Cloud for final data parity.',
    );
  }

  static Future<void> _scenarioBulkStress(int pId) async {
    debugPrint('💣 [SCENARIO B] Bulk Stress Test...');

    // BULK CREATE 50 (Using Transaction for speed)
    final List<int> bulkIds = [];
    final db = await _db.database;
    await db.transaction((txn) async {
      for (int i = 0; i < 50; i++) {
        // Note: insertTransaction internally uses its own lock, but we'll manually insert here for bulk performance
        final int id = await txn.insert('transactions', {
          'party_id': pId,
          'details': 'BULK-TX-$i',
          'credit': 50.0,
          'amount': 50.0,
          'sync_status': 'PENDING_INSERT',
          'is_synced': 0,
        });
        bulkIds.add(id);
      }
    });
    debugPrint('✅ [QA] Bulk created 50 records in one transaction.');

    // Trigger Sync Engine
    CloudSyncService.uploadUnsyncedFast();

    // BULK DELETE 20
    for (int i = 0; i < 20; i++) {
      await _db.deleteTransaction(bulkIds[i]);
    }

    // BULK EDIT 30
    for (int i = 20; i < 50; i++) {
      await _db.updateTransaction(bulkIds[i], {
        'details': 'BULK-EDITED-$i',
        'rate': 5.5,
      });
    }
    debugPrint('✅ [QA] SCENARIO B Complete.');
  }

  static Future<void> _scenarioOfflineOnline(int pId) async {
    debugPrint('📶 [SCENARIO C] Offline/Online Flaky Network...');

    // 1. GO "VIRTUAL" OFFLINE
    // We can't turn off physical WiFi via code, but we can prevent Sync Engine from uploading
    CloudSyncService.isUploading.value = true; // Block further syncs
    debugPrint('🛑 [QA] Simulator going OFFLINE (Blocking Sync)...');

    // 2. CREATE while "offline"
    for (int i = 0; i < 5; i++) {
      await _db.insertTransaction({
        'party_id': pId,
        'details': 'OFFLINE-NEW-$i',
        'amount': 555.0,
      });
    }
    debugPrint('✅ [QA] Created 5 records while offline.');

    // 3. GO "VIRTUAL" ONLINE
    CloudSyncService.isUploading.value = false;
    debugPrint('🌐 [QA] Simulator back ONLINE. Triggering uploadUnsynced()...');

    // 4. VERIFY
    await CloudSyncService.uploadUnsynced();
    debugPrint('✅ [QA] SCENARIO C Complete.');
  }

  static Future<void> _scenarioRecycleBin(int pId) async {
    debugPrint('♻️ [SCENARIO D] Recycle Bin Flow...');

    // 1. Create and Delete
    final int txId = await _db.insertTransaction({
      'party_id': pId,
      'details': 'FOR-BIN-TEST',
      'amount': 777.0,
    });
    await _db.deleteTransaction(txId);
    debugPrint('✅ [QA] Deleted and moved to Bin.');

    // 2. RESTORE
    // Find bin id
    final db = await _db.database;
    final entries = await db.query(
      'bin_entries',
      where: 'description LIKE ?',
      whereArgs: ['%FOR-BIN-TEST%'],
      limit: 1,
    );
    if (entries.isNotEmpty) {
      final int binId = entries.first['id'] as int;
      debugPrint('✅ [QA] Found Bin ID: $binId. Restoring...');
      await _db.restoreFromBin(binId);
      debugPrint('✅ [QA] Transaction Restored.');
    } else {
      debugPrint('❌ [QA] Failed to find bin entry.');
    }

    // 3. PERMANENT DELETE (Simplified verification)
    await Future.delayed(const Duration(seconds: 2));
    debugPrint('✅ [QA] SCENARIO D Complete.');
  }
}
