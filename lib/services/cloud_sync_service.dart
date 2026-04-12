import 'dart:io';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database_helper.dart';
import '../global_refresh_notifier.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'integrity_sync_service.dart';

class CloudSyncService {
  static final _supabase = Supabase.instance.client;
  static Timer? _globalSyncTimer;
  static final Set<String> _syncingParties = {};
  static final ValueNotifier<bool> isUploading = ValueNotifier(false);
  static final ValueNotifier<bool> isDownloading = ValueNotifier(false);
  static final ValueNotifier<Set<int>> activeSyncParties = ValueNotifier({});
  static final ValueNotifier<Map<int, String>> partySyncLabels = ValueNotifier(
    {},
  );
  static final Map<String, int> _serverIdToLocalId = {};
  static final Map<String, List<StreamSubscription>> _partySubscriptions = {};

  /// Helper to log actions of logged-in staff members to Supabase member_logs table.
  /// This provides an audit trail of who did what (login/logout/add/edit/delete).
  static Future<void> logMemberActivity(String action, String details) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // We only log if it's a staff member (not the master admin using master credentials)
      final bool isAdminLoggedIn = prefs.getBool('is_admin_logged_in') ?? false;
      final String? loggedInUser = prefs.getString('logged_in_user');
      final String? userRole = prefs.getString(
        'user_role',
      ); // Role can distinguish master from staff

      if (!isAdminLoggedIn || loggedInUser == null || loggedInUser == 'ADMIN') {
        return; // Skip logging for master admin or non-logged-in states
      }

      // 1. Fetch member ID from name (since we didn't store ID in prefs earlier)
      final memberData = await _supabase
          .from('admin_members')
          .select('id')
          .eq('name', loggedInUser)
          .maybeSingle();

      if (memberData != null) {
        final memberId = memberData['id'].toString();

        // 2. Insert the log
        await _supabase.from('member_logs').insert({
          'member_id': memberId,
          'member_name': loggedInUser,
          'action': action.toUpperCase(),
          'details': details,
        });
        debugPrint('[LOG] Logged action: $action for $loggedInUser');
      }
    } catch (e) {
      debugPrint('[LOG] Failed to log activity: $e');
    }
  }

  static Future<bool> hasInternet() async {
    // Highly efficient check using Supabase's already established session/socket
    if (_supabase.realtime.isConnected) return true;

    // Fallback lookup with short timeout to avoid blocking the sync loop
    try {
      final result = await InternetAddress.lookup(
        'google.com',
      ).timeout(const Duration(seconds: 2));
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Live UI utility to show text status next to the sync icon
  static void updatePartyLabel(int? partyId, String label) {
    if (partyId == null) return;

    // 1. Update Labels Map
    final currentLabels = Map<int, String>.from(partySyncLabels.value);
    if (label.isEmpty) {
      currentLabels.remove(partyId);
    } else {
      currentLabels[partyId] = label;
    }
    partySyncLabels.value = currentLabels;

    // 2. Sync with blinking icon set
    final active = Set<int>.from(activeSyncParties.value);
    if (label.isEmpty) {
      active.remove(partyId);
    } else {
      active.add(partyId);
    }
    activeSyncParties.value = active;
  }

  static bool _globalStreamsStarted = false;
  static bool _realtimeListenersSet = false;
  static RealtimeChannel? _globalChannel;

  static Future<void> stopAllSyncs() async {
    _globalSyncTimer?.cancel();
    _globalSyncTimer = null;
    _syncingParties.clear();
    isUploading.value = false;
    isDownloading.value = false;

    // ⚡ Reset channel and listener flags so next login gets a clean slate
    if (_globalChannel != null) {
      try {
        await _supabase.removeChannel(_globalChannel!);
      } catch (_) {}
      _globalChannel = null;
    }
    _globalStreamsStarted = false;
    _realtimeListenersSet = false;
    _serverIdToLocalId.clear();
    debugPrint('🛑 [SYNC] All sync state fully cleared (channels + flags + cache).');
  }

  static Future<void> startGlobalSync() async {
    if (isDownloading.value) return;
    isDownloading.value = true;

    // 🛡️ [BULLETPROOF] PULSE CHECK HANDSHAKE
    try {
      final bool isHealthy = await IntegritySyncService.performHandshake();
      if (!isHealthy) {
        debugPrint(
          '🚨 [INTEGRITY] Health Check Failed. Running Full Reconciliation...',
        );
        await IntegritySyncService.reconcileAll();
      }
    } catch (e) {
      debugPrint('⚠️ [INTEGRITY] Pulse check skipped due to error: $e');
    }

    // Auth Shift: Ensure we are anonymously authenticated in Supabase
    if (_supabase.auth.currentUser == null) {
      try {
        await _supabase.auth.signInAnonymously();
      } catch (e) {
        // Only log if it's not a known "disabled" error to keep logs clean
        if (!e.toString().contains('anonymous_provider_disabled')) {
          debugPrint('Supabase Anonymous sign-in failed: $e');
        }
      }
    }

    // CONNECTIVITY LISTENER: Immediately sync when Supabase reconnects
    // ⚡ BUG FIX: Register ONCE to prevent duplicate listeners from multiple startGlobalSync calls
    if (!_realtimeListenersSet) {
      _realtimeListenersSet = true;
      _supabase.realtime.onOpen(() {
        debugPrint(
          '📡 Supabase Realtime Connected. Starting immediate upload of unsynced data...',
        );
        uploadUnsynced();
      });
      _supabase.realtime.onClose((_) {
        debugPrint('🔌 [REALTIME] Connection closed. Will reconnect automatically.');
      });
      _supabase.realtime.onError((err) {
        debugPrint('❌ [REALTIME] Connection error: $err');
      });
    }

    // BACKUP TIMER: Periodic check every 15 seconds for pending data (Increased from 5s to reduce overhead)
    _globalSyncTimer?.cancel();
    _globalSyncTimer = Timer.periodic(const Duration(seconds: 30), (
      timer,
    ) async {
      if (await hasInternet()) {
        // 🛡️ [INTEGRITY] Pulse check before upload to catch missed realtime events
        final healthy = await IntegritySyncService.performHandshake();
        if (!healthy) {
          debugPrint(
            '🚨 [SYNC-TIMER] Pulse Check Failed. Forcing Reconciliation...',
          );
          await IntegritySyncService.reconcileAll();
        }
        uploadUnsynced();
      }
    });

    try {
      final dbHelper = DatabaseHelper.instance;

      // 1. CATCH UP PARTIES: Pull any profiles updated on other devices
      final prefs = await SharedPreferences.getInstance();
      final lastPartySync =
          prefs.getString('last_party_catchup') ?? '1970-01-01T00:00:00Z';

      bool hasMoreParties = true;
      int partyOffset = 0;
      String latestPartyTime = lastPartySync;

      while (hasMoreParties) {
        final partiesData = await _supabase
            .from('parties')
            .select()
            .gt('updated_at', lastPartySync)
            .order('updated_at', ascending: true)
            .range(partyOffset, partyOffset + 999);

        if (partiesData.isEmpty) {
          hasMoreParties = false;
          break;
        }

        for (var data in partiesData) {
          if (data['updated_at'] != null &&
              data['updated_at'].toString().compareTo(latestPartyTime) > 0) {
            latestPartyTime = data['updated_at'].toString();
          }
          final serverId = data['id'].toString();
          final name = data['name']?.toString() ?? 'Unnamed Party';
          final password = data['password']?.toString() ?? '1234';

          // Check if party exists locally
          final existingParties = await dbHelper.getParties();
          final existing = existingParties.where(
            (p) => p['server_id'] == serverId || p['name'] == name,
          );

          int partyId;
          if (existing.isEmpty) {
            // findOrCreateParty: agar naam se pehle se exist kare toh wahi ID wapas karo
            partyId = await dbHelper.findOrCreateParty(name);
            await dbHelper.updatePartyServerId(partyId, serverId);
          } else {
            partyId = existing.first['id'] as int;
            if (existing.first['server_id'] == null) {
              await dbHelper.updatePartyServerId(partyId, serverId);
            }
          }

          // Sync Profile Details
          await dbHelper.updatePartyInCloudLocally(partyId, data);
          _serverIdToLocalId[serverId] = partyId;
        }

        partyOffset += partiesData.length;
        if (partiesData.length < 1000) {
          hasMoreParties = false;
        }
      }
      if (latestPartyTime != lastPartySync) {
        await prefs.setString('last_party_catchup', latestPartyTime);
      }

      // 1.1 ORPHAN PARTY CLEANUP: Remove local parties that don't exist in cloud
      final List<Map<String, dynamic>> allLocalParties = await dbHelper
          .getParties();
      final List<String> localServerIds = allLocalParties
          .where((p) => p['server_id'] != null)
          .map((p) => p['server_id'].toString())
          .toList();

      if (localServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [CLEANUP] Verifying ${localServerIds.length} local parties against Cloud...',
        );
        final Set<String> cloudIds = {};
        for (int i = 0; i < localServerIds.length; i += 500) {
          final chunk = localServerIds.sublist(
            i,
            i + 500 > localServerIds.length ? localServerIds.length : i + 500,
          );
          final cloudPartiesChunk = await _supabase
              .from('parties')
              .select('id')
              .inFilter('id', chunk);
          cloudIds.addAll(
            (cloudPartiesChunk as List).map((p) => p['id'].toString()),
          );
        }

        for (var p in allLocalParties) {
          final sId = p['server_id']?.toString();
          if (sId != null && !cloudIds.contains(sId)) {
            debugPrint(
              '🚨 [CLEANUP] Orphan found! Deleting $sId from local phone...',
            );
            await dbHelper.hardDeleteByServerId('parties', sId);
            GlobalRefreshNotifier.instance.notifyRefresh();
          }
        }
      }

      // 2. Refresh Cache
      _serverIdToLocalId.clear();
      final List<Map<String, dynamic>> updatedParties = await dbHelper
          .getParties();
      for (var p in updatedParties) {
        if (p['server_id'] != null) {
          _serverIdToLocalId[p['server_id'].toString()] = p['id'] as int;
        }
      }

      // 2. Push all local unsynced data
      await uploadUnsynced();

      // 4. CATCH UP TRANSACTIONS: Pull missed records from other devices
      final lastTxSync =
          prefs.getString('last_tx_catchup') ?? '1970-01-01T00:00:00Z';
      bool hasMoreTxs = true;
      int txOffset = 0;
      String latestTxTime = lastTxSync;

      while (hasMoreTxs) {
        final cloudTxs = await _supabase
            .from('transactions')
            .select()
            .gt('updated_at', lastTxSync)
            .order('updated_at', ascending: true)
            .range(txOffset, txOffset + 999);

        if (cloudTxs.isEmpty) {
          hasMoreTxs = false;
          break;
        }

        for (var tx in cloudTxs) {
          if (tx['updated_at'] != null &&
              tx['updated_at'].toString().compareTo(latestTxTime) > 0) {
            latestTxTime = tx['updated_at'].toString();
          }
          final pSId = tx['party_id']?.toString();
          int? localPId = _serverIdToLocalId[pSId];
          // Guard: 0 is invalid (SQLite AUTOINCREMENT starts at 1)
          if (localPId != null && localPId <= 0) localPId = null;
          if (localPId == null && pSId != null) {
            localPId = await dbHelper.getPartyIdByServerId(pSId);
            if (localPId != null && localPId > 0) {
              _serverIdToLocalId[pSId] = localPId;
            }
          }
          if (localPId != null && localPId > 0) {
            final txServerId = tx['id'].toString();

            final bool isCloudDeleted =
                tx['is_deleted'] == true ||
                tx['is_deleted'] == 1 ||
                tx['is_deleted'] == 'true';

            debugPrint(
              '🔍 [SYNC-DEBUG] TX $txServerId: is_deleted=$isCloudDeleted',
            );

            // 🔓 UN-SHIELD: Remove any local tombstones
            await (await dbHelper.database).delete(
              'sync_tombstones',
              where: 'deleted_record_id = ?',
              whereArgs: [txServerId],
            );

            final Map<String, dynamic> txData = Map<String, dynamic>.from(tx);
            txData['app_sync_id'] = txServerId;
            txData['party_id'] = localPId;
            txData['cloud_id'] = txServerId;
            txData['server_id'] = txServerId;
            txData['sync_status'] = 'SYNCED';
            txData['is_deleted'] = isCloudDeleted ? 1 : 0;
            txData['is_pending'] = txData['is_pending'] == true ? 1 : 0;

            await dbHelper.insertTransaction(txData, notify: false);
          } else {
            debugPrint(
              '⚠️ [CATCHUP] Skipping TX ${tx['id']} — party $pSId not found',
            );
          }
        }
        txOffset += cloudTxs.length;
        if (cloudTxs.length < 1000) {
          hasMoreTxs = false;
        }
      }
      if (latestTxTime != lastTxSync) {
        await prefs.setString('last_tx_catchup', latestTxTime);
      }

      // 4.1 ORPHAN + DUPLICATE + DELETED TRANSACTION CLEANUP
      final allLocalTX = await dbHelper.getAllTransactions();
      final db = await dbHelper.database;

      // Step A: Dedup — same app_sync_id ke multiple rows → sirf highest id rakho
      final dedupResult = await db.rawDelete('''
        DELETE FROM transactions
        WHERE id NOT IN (
          SELECT MAX(id) FROM transactions
          WHERE app_sync_id IS NOT NULL
          GROUP BY app_sync_id
        ) AND app_sync_id IS NOT NULL
      ''');
      if (dedupResult > 0) {
        debugPrint(
          '🧹 [TX-CLEANUP] Deduped $dedupResult duplicate transaction rows',
        );
        GlobalRefreshNotifier.instance.notifyRefresh();
      }

      // Step C: Orphan check — cloud pe exist nahi karta toh delete
      final freshLocalTX = await dbHelper.getAllTransactions();
      final txServerIds = freshLocalTX
          .where((tx) => tx['app_sync_id'] != null)
          .map((tx) => tx['app_sync_id'].toString())
          .toList();

      if (txServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [TX-CLEANUP] Verifying ${txServerIds.length} local transactions against Cloud...',
        );
        final Set<String> cloudIds = {};
        for (int i = 0; i < txServerIds.length; i += 500) {
          final chunk = txServerIds.sublist(
            i,
            i + 500 > txServerIds.length ? txServerIds.length : i + 500,
          );
          final cloudTXsChunk = await _supabase
              .from('transactions')
              .select('id')
              .inFilter('id', chunk);
          cloudIds.addAll(
            (cloudTXsChunk as List).map((p) => p['id'].toString()),
          );
        }

        int txPurged = 0;
        for (var tx in freshLocalTX) {
          final sId = tx['app_sync_id']?.toString();
          if (sId != null && !cloudIds.contains(sId)) {
            await dbHelper.hardDeleteByServerId('transactions', sId);
            txPurged++;
          }
        }
        if (txPurged > 0) {
          debugPrint(
            '🚨 [TX-CLEANUP] Purged $txPurged orphan transactions from local device!',
          );
          GlobalRefreshNotifier.instance.notifyRefresh();
        }
      }

      // 5. Start Global Realtime Channels (ONCE)
      _setupGlobalStreams();
    } catch (e) {
      debugPrint('Global Sync Error: $e');
    } finally {
      isDownloading.value = false;
    }
  }

  static void _setupGlobalStreams() {
    if (_globalStreamsStarted) return;
    _globalStreamsStarted = true;

    debugPrint('📡 Initiating Resilient Global Sync Monitor...');

    // ⚡ BUG FIX: Remove the old/broken channel BEFORE creating a new one.
    // Without this, _supabase.channel() returns the cached stale channel and we
    // pile duplicate event handlers on it, causing missed or duplicate events.
    if (_globalChannel != null) {
      try {
        _supabase.removeChannel(_globalChannel!);
        debugPrint('🧹 [REALTIME] Removed stale global channel before retry.');
      } catch (e) {
        debugPrint('⚠️ [REALTIME] Could not remove old channel: $e');
      }
      _globalChannel = null;
    }

    final db = DatabaseHelper.instance;
    final channel = _supabase.channel('public:global_sync');
    _globalChannel = channel;

    // 1. Unified Transaction Sync (Main & Bin)
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'transactions',
      callback: (payload) async {
        // Echoes are handled by the database uniqueness guards
        debugPrint('🚨 [REALTIME] Transaction Event: ${payload.eventType}');
        final newRecord = payload.newRecord;
        final oldRecord = payload.oldRecord;

        // A. HARD DELETE (Postgres Delete)
        if (payload.eventType == PostgresChangeEvent.delete) {
          final sId = oldRecord['id']?.toString();
          if (sId != null) {
            await db.deleteTransactionByServerId(
              sId,
              notify: true,
              moveToBin: false,
            );
            // 🗑️ Also clean from Recycle Bin if present (permanent delete signal)
            await db.removeSyncedDeleted(sId, notify: true);
            GlobalRefreshNotifier.instance.notifyRefresh();
          }
          return;
        }

        // B. UPDATE/INSERT
        if (newRecord.isNotEmpty) {
          final sId = newRecord['id']?.toString();
          if (sId == null) return;

          // RULE: Handle Soft Deletes and Restores
          final isDel = newRecord['is_deleted'];
          final bool isCloudDeleted =
              isDel == true || isDel == 1 || isDel == 'true';

          if (isCloudDeleted) {
            // 🔴 SOFT DELETE SIGNAL from cloud — mark locally as deleted, do NOT restore
            debugPrint('🗑️ [REALTIME] Soft-delete signal for TX $sId');
            await db.softDeleteTransactionByServerId(sId);
            await db.removeSyncedDeleted(sId, notify: false);
            GlobalRefreshNotifier.instance.notifyRefresh();
            return; // ← STOP HERE, do not upsert below
          }

          // 🔓 RESTORE SIGNAL: came back alive, unblock tombstone
          await (await db.database).delete(
            'sync_tombstones',
            where: 'deleted_record_id = ?',
            whereArgs: [sId],
          );

          // Standard Upsert (only for ALIVE records)
          final partyIdS = newRecord['party_id']?.toString();
          int? localPartyId = _serverIdToLocalId[partyIdS];
          // Guard: 0 is invalid (SQLite AUTOINCREMENT starts at 1)
          if (localPartyId != null && localPartyId <= 0) localPartyId = null;
          if (localPartyId == null && partyIdS != null) {
            // Resilience - check if party exists in DB if cache missed
            localPartyId = await db.getPartyIdByServerId(partyIdS);
            if (localPartyId != null && localPartyId > 0) {
              _serverIdToLocalId[partyIdS] = localPartyId;
            } else {
              localPartyId = null;
              // Party may still be syncing — wait briefly and retry once
              debugPrint(
                '⏳ [REALTIME] Party $partyIdS not cached. Retrying in 2s...',
              );
              await Future.delayed(const Duration(seconds: 2));
              localPartyId = await db.getPartyIdByServerId(partyIdS);
              if (localPartyId != null && localPartyId > 0) {
                _serverIdToLocalId[partyIdS] = localPartyId;
              } else {
                localPartyId = null;
              }
            }
          }

          if (localPartyId != null && localPartyId > 0) {
            final txData = Map<String, dynamic>.from(newRecord);
            txData['app_sync_id'] = sId;
            txData['party_id'] = localPartyId;
            txData['cloud_id'] = sId;
            txData['server_id'] = sId;
            txData['sync_status'] = 'SYNCED';
            txData['is_deleted'] = 0; // safe — only alive records reach here
            txData['is_pending'] = (txData['is_pending'] == true) ? 1 : 0;

            await db.insertTransaction(txData, notify: true);
            GlobalRefreshNotifier.instance.notifyRefresh();
            debugPrint(
              '✅ [REALTIME] Transaction $sId saved for party $localPartyId',
            );
          } else {
            debugPrint(
              '⚠️ [REALTIME] Skipping TX $sId — party $partyIdS not found locally',
            );
          }
        }
      },
    );

    // 2. Message Sync
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'messages',
      callback: (payload) async {
        // Echoes are handled by unique server_id constraint in messages table
        final newRecord = payload.newRecord;
        if (payload.eventType != PostgresChangeEvent.delete &&
            newRecord.isNotEmpty) {
          final sId = newRecord['party_id']?.toString();
          final localPartyId = _serverIdToLocalId[sId];
          if (localPartyId != null) {
            await db.insertDownloadedMessage(
              partyId: localPartyId,
              senderType: newRecord['sender_type'],
              message: newRecord['message'],
              messageType: newRecord['message_type'] ?? 'text',
              timestamp: newRecord['timestamp'],
              localFilePath: newRecord['local_file_path'],
              cloudFileUrl: newRecord['cloud_file_url'],
              fileName: newRecord['file_name'],
              serverId: newRecord['id'].toString(),
              status: newRecord['status'] ?? 1,
              deliveredAt: newRecord['delivered_at'],
              readAt: newRecord['read_at'],
              isDeleted: newRecord['is_deleted'] == true ? 1 : 0,
              replyToId: newRecord['reply_to_id']?.toString(),
              replyToMsg: newRecord['reply_to_message'],
              notify: true,
            );
          }
        }
      },
    );

    // 4. Hard-Delete Signal Monitor (Sync Tombstones Trigger)
    channel.onPostgresChanges(
      event: PostgresChangeEvent.insert,
      schema: 'public',
      table: 'sync_tombstones',
      callback: (payload) async {
        // 🔔 KEY FIX: Use deleted_record_id from sync_tombstones, not its primary key 'id'
        final id = payload.newRecord['deleted_record_id']?.toString();
        final tableName =
            payload.newRecord['table_name']?.toString() ?? 'transactions';

        if (id == null) return;

        debugPrint(
          '💀 [TOMBSTONE] Instant hard-delete signal for $tableName: $id',
        );
        final dbHelper = DatabaseHelper.instance;
        final db = await dbHelper.database;

        if (tableName == 'transactions') {
          // 1. Purge from synced bin (Ghost view)
          await db.delete(
            'deleted_transactions_sync',
            where: 'id = ?',
            whereArgs: [id],
          );

          // 2. 🚨 CRITICAL: Use the helper that also inserts a LOCAL tombstone
          await dbHelper.deleteTransactionByServerId(id, notify: true);

          // 3. Final safety: remove from main table if trigger missed it
          await dbHelper.deleteTransactionByServerId(
            id,
            notify: true,
            moveToBin: false,
          );
        } else if (tableName == 'parties') {
          await dbHelper.hardDeletePartyByServerId(id);
        }

        GlobalRefreshNotifier.instance.notifyRefresh();
      },
    );

    // 5. Party Update Monitor
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'parties',
      callback: (payload) async {
        final newRecord = payload.newRecord;
        final oldRecord = payload.oldRecord;

        // A. HARD DELETE (Cloud-side Delete)
        if (payload.eventType == PostgresChangeEvent.delete) {
          final sId = oldRecord['id']?.toString();
          if (sId != null) {
            debugPrint('🚨 [REALTIME] Party Hard-Deleted on Cloud: $sId');
            await db.hardDeleteByServerId('parties', sId);
            GlobalRefreshNotifier.instance.notifyRefresh();
            return;
          }
        }

        if (newRecord.isNotEmpty) {
          final sId = newRecord['id']?.toString();
          if (sId == null) return;

          // Resolve Local ID (Cache -> DB lookup)
          int? lId = _serverIdToLocalId[sId];
          if (lId == null) {
            lId = await db.getPartyIdByServerId(sId);
            if (lId != null) _serverIdToLocalId[sId] = lId;
          }

          if (lId != null) {
            // 🔄 EXISTING PARTY - Standard Update (handles name changes, is_deleted, is_active)
            await db.updatePartyInCloudLocally(lId, newRecord);
            GlobalRefreshNotifier.instance.notifyRefresh();
          } else if (payload.eventType == PostgresChangeEvent.insert) {
            // ✨ NEW PARTY - Sync caught a record created on another device
            final String name = newRecord['name']?.toString() ?? 'Sync Party';

            // Handle potential Name → ServerID collision
            final existingByNameId = await db.findPartyByName(name);
            if (existingByNameId != null) {
              await db.updatePartyServerId(existingByNameId, sId);
              await db.updatePartyInCloudLocally(existingByNameId, newRecord);
              _serverIdToLocalId[sId] = existingByNameId;
            } else {
              final newLocalId = await db.createParty(name);
              await db.updatePartyServerId(newLocalId, sId);
              await db.updatePartyInCloudLocally(newLocalId, newRecord);
              _serverIdToLocalId[sId] = newLocalId;
            }
            debugPrint('✨ [REALTIME] Synced new party: $name');
            GlobalRefreshNotifier.instance.notifyRefresh();
          }
        }
      },
    );

    // Initial Subscription with RE-TRY logic
    channel.subscribe((status, [error]) {
      if (status == RealtimeSubscribeStatus.subscribed) {
        debugPrint('✅ RESILIENT SYNC CONNECTED — Channel is live and receiving events.');
      } else if (status == RealtimeSubscribeStatus.timedOut) {
        debugPrint('⚠️ SYNC TIMEOUT. Resetting and retrying in 3s...');
        // ⚡ BUG FIX: Set false FIRST so _setupGlobalStreams can actually re-run.
        // _globalChannel is cleared inside _setupGlobalStreams before reconnecting.
        _globalStreamsStarted = false;
        Future.delayed(const Duration(seconds: 3), () => _setupGlobalStreams());
      } else if (status == RealtimeSubscribeStatus.channelError) {
        debugPrint('❌ SYNC ERROR: $error. Resetting and retrying in 5s...');
        _globalStreamsStarted = false;
        Future.delayed(const Duration(seconds: 5), () => _setupGlobalStreams());
      } else {
        debugPrint('📡 [REALTIME] Channel status: $status');
      }
    });
  }

  static void startSyncingParty(
    int partyId,
    String serverId, {
    bool isMaster = false,
  }) async {
    if (_syncingParties.contains(serverId)) return;
    _syncingParties.add(serverId);

    final deviceId = await getDeviceId();
    final dbHelper = DatabaseHelper.instance;
    final parties = await dbHelper.getParties();
    final partyMap = parties.firstWhere(
      (p) => p['id'] == partyId,
      orElse: () => {},
    );

    // Sync Messages using Supabase Realtime
    final msgSub = _supabase
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('party_id', serverId)
        .listen((data) async {
          final db = DatabaseHelper.instance;
          final myType = isMaster ? 'admin' : 'party';

          if (data.isNotEmpty) {
            for (var msg in data) {
              try {
                await db.insertDownloadedMessage(
                  partyId: partyId,
                  senderType: msg['sender_type'],
                  message: msg['message'],
                  messageType: msg['message_type'] ?? 'text',
                  timestamp: msg['timestamp'],
                  localFilePath: msg['local_file_path'],
                  cloudFileUrl: msg['cloud_file_url'],
                  fileName: msg['file_name'],
                  serverId: msg['id'].toString(),
                  status: msg['status'] ?? 1,
                  deliveredAt: msg['delivered_at'],
                  readAt: msg['read_at'],
                  isDeleted: msg['is_deleted'] == true ? 1 : 0,
                  replyToId: msg['reply_to_id']?.toString(),
                  replyToMsg: msg['reply_to_message'],
                  notify: false, // SILENT
                );

                // Send "Delivered" Status (Status = 2) if sender is not me
                if (msg['sender_type'] != myType && (msg['status'] ?? 0) < 2) {
                  _supabase
                      .from('messages')
                      .update({
                        'status': 2,
                        'delivered_at': DateTime.now().toIso8601String(),
                      })
                      .eq('id', msg['id'])
                      .then((_) => null);
                }
              } catch (e) {
                debugPrint('Stream Message Sync Error: $e');
              }
            }
            db.notifyMessagesChanged(); // REFRESH UI ONCE
          }
        });

    // Sync Transactions using Supabase Realtime (Handles INSERT, UPDATE, DELETE)
    final txSub = _supabase
        .from('transactions')
        .stream(primaryKey: ['id'])
        .eq('party_id', serverId)
        .listen((data) async {
          debugPrint(
            '🚨 [REALTIME DEBUG STREAM] Payload Received with ${data.length} records',
          );
          final db = DatabaseHelper.instance;
          bool hasUpdates = false;
          updatePartyLabel(partyId, 'SYNCING TX...');

          // 1. Reconciliation for DELETES: Find local records that were deleted in Supabase
          final localSIds = await db.getStoredServerIdsForParty(partyId);
          final Set<String> incomingSIds = data
              .map((d) => d['id'].toString())
              .toSet();

          for (var sid in localSIds) {
            if (!incomingSIds.contains(sid)) {
              // It's in local but not in cloud list -> must be deleted in Supabase
              await db.deleteTransactionByServerId(
                sid,
                notify: false,
                moveToBin: false,
              );
              hasUpdates = true;
            }
          }

          // 2. Reconciliation for INSERTS/UPDATES
          for (var tx in data) {
            final String txServerId = tx['id'].toString();

            final isDel = tx['is_deleted'];
            final bool isCloudDeleted =
                isDel == true || isDel == 1 || isDel == 'true';

            final txData = Map<String, dynamic>.from(tx);
            txData['app_sync_id'] = txData['id']?.toString();
            txData['party_id'] = partyId;
            txData['cloud_id'] = txServerId;
            txData['server_id'] = txServerId;
            txData['sync_status'] = 'SYNCED';
            txData['is_deleted'] = isCloudDeleted ? 1 : 0;

            await db.insertTransaction(txData, notify: false);
            hasUpdates = true;
          }

          if (hasUpdates) {
            db.notifyTransactionsChanged();
            GlobalRefreshNotifier.instance.notifyRefresh();
          }
          updatePartyLabel(partyId, '');
        });

    _partySubscriptions[serverId] = [msgSub, txSub];

    // Party Profile Listener (Now runs for everyone to ensure Admin/Party lists stay updated)
    if (partyMap.isNotEmpty) {
      final profileSub = _supabase
          .from('parties')
          .stream(primaryKey: ['id'])
          .eq('id', serverId)
          .listen((data) async {
            final db = DatabaseHelper.instance;
            if (data.isNotEmpty) {
              final partyData = data.first;

              final Map<String, dynamic> localUpdate = {};
              bool hasProfileUpdates = false;

              // Timestamp Check: If cloud updated_at is older or equal to local, ignore entire profile update
              // This prevents "flicker" and ensures local newer edits (offline) aren't overwritten by old cloud state
              if (partyData['updated_at'] != null &&
                  partyMap['updated_at'] != null) {
                try {
                  final cloudTs = DateTime.parse(
                    partyData['updated_at'].toString(),
                  );
                  final localTs = DateTime.parse(
                    partyMap['updated_at'].toString(),
                  );
                  if (!cloudTs.isAfter(localTs)) {
                    // Cloud data is not newer, skip manual comparison
                    return;
                  }
                } catch (_) {}
              }

              localUpdate['updated_at'] = partyData['updated_at'];

              // 1. Sync Name
              final newName = partyData['name']?.toString();
              if (newName != null &&
                  newName.toUpperCase() !=
                      (partyMap['name'] as String).toUpperCase()) {
                localUpdate['name'] = newName.toUpperCase();
                hasProfileUpdates = true;
              }

              // 2. Sync Password / PIN
              if (partyData['password'] != null &&
                  partyData['password'].toString() !=
                      partyMap['password']?.toString()) {
                localUpdate['password'] = partyData['password'].toString();
                hasProfileUpdates = true;
              }

              // 3. Sync Mobile & Email
              if (partyData['mobile'] != null &&
                  partyData['mobile'].toString() !=
                      partyMap['mobile']?.toString()) {
                localUpdate['mobile'] = partyData['mobile'].toString();
                hasProfileUpdates = true;
              }
              if (partyData['email'] != null &&
                  partyData['email'].toString() !=
                      partyMap['email']?.toString()) {
                localUpdate['email'] = partyData['email'].toString();
                hasProfileUpdates = true;
              }

              if (localUpdate.length > 1) {
                // More than just updated_at
                await db.updatePartyLocally(
                  partyId,
                  localUpdate,
                  notify: false,
                );

                // If we are logged in as this party, update prefs
                final prefs = await SharedPreferences.getInstance();
                if (prefs.getInt('logged_in_party_id') == partyId) {
                  if (localUpdate['name'] != null) {
                    await prefs.setString(
                      'logged_in_party_name',
                      localUpdate['name'],
                    );
                  }

                  // Handle Force Logout
                  if (partyData['is_active'] == false ||
                      partyData['force_logout'] == true) {
                    await prefs.clear();
                    stopSyncingParty(serverId);
                    GlobalRefreshNotifier.instance.notifyLogout();
                    return;
                  }
                }

                db.notifyPartiesChanged(); // UI REFRESH ONCE
                GlobalRefreshNotifier.instance.notifyRefresh();
              }
            } else {
              // 2. Reconciliation for DELETE: If list is empty, party was DELETED in cloud
              await db.deletePartyLocally(partyId);
              stopSyncingParty(serverId);
              GlobalRefreshNotifier.instance.notifyRefresh();
            }
          });
      _partySubscriptions[serverId]!.add(profileSub);
    }
  }

  static void stopSyncingParty(String serverId) {
    _syncingParties.remove(serverId);
    final subs = _partySubscriptions.remove(serverId);
    if (subs != null) {
      for (var s in subs) {
        try {
          s.cancel();
        } catch (_) {}
      }
    }
  }

  // Legacy uploadUnsynced removed in favor of enterprise 5-step engine below.

  static Future<void> markMessagesAsRead(
    String serverId,
    int partyId,
    bool isAdmin,
  ) async {
    try {
      final db = DatabaseHelper.instance;
      final otherType = isAdmin ? 'party' : 'admin';
      final now = DateTime.now().toIso8601String();

      await _supabase
          .from('messages')
          .update({'status': 3, 'read_at': now})
          .eq('party_id', serverId)
          .eq('sender_type', otherType)
          .lt('status', 3);

      // Update local DB status as well
      const String query =
          'SELECT * FROM transactions WHERE party_id = ? AND (is_deleted = 0 OR is_deleted IS NULL) AND status < 3';
      final localMsgs = await (await db.database).rawQuery(query, [
        partyId,
        otherType,
      ]);
      for (var msg in localMsgs) {
        await db.markMessageAsStatus(msg['id'] as int, 3, time: now);
      }
      db.notifyTransactionsChanged();
    } catch (e) {
      debugPrint('Error marking messages as read: $e');
    }
  }

  static Future<String?> ensurePartyInCloud(
    int localId,
    String name,
    String password, {
    String? mobile,
    String? email,
  }) async {
    final connected = await hasInternet();
    if (!connected) return null;

    try {
      final db = DatabaseHelper.instance;

      // We use 'name' as a conflict target to match existing cloud records with local names.
      // This is vital for consistency across devices when parties are renamed or added differently.
      final response = await _supabase
          .from('parties')
          .upsert({
            'name': name.trim().toUpperCase(),
            'password': password,
            'updated_at': DateTime.now().toIso8601String(),
            if (mobile != null && mobile.isNotEmpty) 'mobile': mobile,
            if (email != null && email.isNotEmpty) 'email': email,
          }, onConflict: 'name')
          .select()
          .single();

      final serverId = response['id'].toString();
      await db.updatePartyServerId(localId, serverId);

      // Mark as synced to prevent re-uploading
      await (await db.database).update(
        'parties',
        {'sync_status': 1},
        where: 'id = ?',
        whereArgs: [localId],
      );
      db.notifyPartiesChanged();

      return serverId;
    } catch (e) {
      debugPrint('Error ensuring party in cloud: $e');
      return null;
    }
  }

  static Future<bool> updatePartyInCloud(
    int localId, {
    String? name,
    String? password,
    String? mobile,
    String? email,
  }) async {
    final connected = await hasInternet();
    if (!connected) return false;

    try {
      final db = DatabaseHelper.instance;
      String? serverId = await db.getPartyServerId(localId);

      if (serverId == null || !isValidUuid(serverId)) {
        final partyMap = (await db.getParties()).firstWhere(
          (p) => p['id'] == localId,
          orElse: () => {},
        );
        if (partyMap.isEmpty) return false;
        serverId = await ensurePartyInCloud(
          localId,
          name ?? partyMap['name'],
          password ?? partyMap['password']?.toString() ?? '1234',
          mobile: mobile ?? partyMap['mobile'],
          email: email ?? partyMap['email'],
        );
        if (serverId == null) return false;
      }

      final updateData = {
        if (name != null) 'name': name.trim().toUpperCase(),
        if (password != null) 'password': password,
        if (mobile != null) 'mobile': mobile,
        if (email != null) 'email': email,
        'updated_at': DateTime.now().toIso8601String(),
      };

      await _supabase.from('parties').update(updateData).eq('id', serverId);

      // Successfully synced local update
      await (await db.database).update(
        'parties',
        {'sync_status': 1},
        where: 'id = ?',
        whereArgs: [localId],
      );
      return true;
    } catch (e) {
      debugPrint('Error updating party in cloud: $e');
      return false;
    }
  }

  static Future<Map<String, dynamic>?> authenticatePartyFromCloud(
    String name,
    String password,
  ) async {
    try {
      final nameTrim = name.trim();

      // 1. Authenticate with Supabase Auth (Implicit Email) to get an auth.uid() for RLS Security without SMS costs
      final implicitEmail = '$nameTrim@client.digitalaccounts.app';
      try {
        await _supabase.auth.signInWithPassword(
          email: implicitEmail,
          password: password,
        );
      } catch (e) {
        if (e.toString().contains('Invalid login credentials')) {
          return null; // Bad local password comparison handled by Supabase
        }
        // If user doesn't exist yet in Auth but they are in parties table, sign them up
        try {
          await _supabase.auth.signUp(email: implicitEmail, password: password);
        } catch (authErr) {
          debugPrint('[SYNC AUTH] Implicit Auth Issue: $authErr');
          // Proceed anyway to fallback direct query if sign_up is restricted
        }
      }

      // 2. Fetch the party details
      final data = await _supabase
          .from('parties')
          .select()
          .eq('password', password)
          .or('email.ilike.$nameTrim,mobile.eq.$nameTrim')
          .maybeSingle();

      if (data != null) {
        if (data['is_active'] == false) {
          return {
            'auth_status': 'error',
            'error': 'Account deactivated by admin.',
          };
        }

        // 3. Link the new Auth UID to the Party ID via hack-proof Postgres RPC
        if (_supabase.auth.currentUser != null) {
          try {
            await _supabase.rpc(
              'link_client_auth',
              params: {'p_party_id': data['app_sync_id']},
            );
          } catch (rpcErr) {
            debugPrint('[SYNC AUTH] RPC Link failed (Missing SQL?): $rpcErr');
          }
        }

        final serverId = data['id'].toString();
        final db = DatabaseHelper.instance;
        final existingId = await db.findPartyByName(data['name']);
        int localId;
        if (existingId != null) {
          localId = existingId;
        } else {
          localId = -1;
        }
        data['id'] = localId;
        data['server_id'] = serverId;
        data['auth_status'] = 'success';
        return data;
      } else {
        return {'auth_status': 'invalid'};
      }
    } catch (e) {
      debugPrint('[SUPABASE] Auth Error: $e');
      return {'auth_status': 'error', 'error': e.toString()};
    }
  }

  static Future<bool> deleteTransactionFromCloud(
    num partyId,
    String serverId,
  ) async {
    try {
      debugPrint('🗑️ [DELETE-TX] Deleting from Cloud: $serverId');
      // 1. Physical Removal from transactions table
      await _supabase.from('transactions').delete().eq('id', serverId);

      // 2. Log to sync_tombstones
      final prefs = await SharedPreferences.getInstance();
      final adminId = prefs.getString('admin_id');

      final Map<String, dynamic> tombstoneData = {
        'deleted_record_id': serverId,
        'table_name': 'transactions',
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
      };

      // 🛡️ SECURITY: Only add deleted_by if it's a valid UUID to avoid Supabase format crash
      if (adminId != null && isValidUuid(adminId)) {
        tombstoneData['deleted_by'] = adminId;
      }

      await _supabase.from('sync_tombstones').insert(tombstoneData);
      debugPrint('🏁 [DELETE-TX] Tombstone created for: $serverId');
      return true;
    } catch (e) {
      debugPrint(
        '❌ [DELETE-TX] Failed to completely remove transaction from cloud: $e',
      );
      return false;
    }
  }

  static Future<bool> deletePartyFromCloud(String serverId) async {
    try {
      stopSyncingParty(serverId);
      await _supabase.from('parties').delete().eq('id', serverId);

      final prefs = await SharedPreferences.getInstance();
      final adminId = prefs.getString('admin_id');
      await _supabase.from('sync_tombstones').insert({
        'deleted_record_id': serverId,
        'table_name': 'parties',
        'deleted_by': adminId,
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('❌ Error deleting party from cloud: $e');
      return false;
    }
  }

  /// FAST-PATH: Skip tombstone pull, go straight to pushing pending data.
  /// Called immediately after user actions (insert/update) for instant cloud push.
  static Future<void> uploadUnsyncedFast() async {
    // 🚀 FULL RELIABILITY: Direct call to full engine
    // This ensures PENDING_DELETE and Tombstones are also pushed immediately!
    await uploadUnsynced();
  }

  /// ARCHITECTURE RULE: THE 5-STEP OFFLINE SYNC ENGINE (RELIABLE VERSION)
  static Future<void> uploadUnsynced() async {
    if (isUploading.value) return;
    if (!await hasInternet()) return;

    final sw = Stopwatch()..start();
    isUploading.value = true;
    final db = DatabaseHelper.instance;
    final prefs = await SharedPreferences.getInstance();
    int syncedCount = 0;
    int errorCount = 0;

    try {
      // ═══════════════════════════════════════════════════════
      // STEP A: PULL CLOUD TOMBSTONES (Permanent Deletes)
      // ═══════════════════════════════════════════════════════
      try {
        final lastSyncStr =
            prefs.getString('last_tombstone_sync') ?? '1970-01-01T00:00:00Z';
        final tombstones = await _supabase
            .from('sync_tombstones')
            .select('deleted_record_id, table_name, deleted_at')
            .gt('deleted_at', lastSyncStr);

        if (tombstones.isNotEmpty) {
          await db.processTombstones(
            List<Map<String, dynamic>>.from(tombstones),
          );
          final newest = tombstones
              .map((t) => t['deleted_at'].toString())
              .reduce((a, b) => a.compareTo(b) > 0 ? a : b);
          await prefs.setString('last_tombstone_sync', newest);
          debugPrint('[SYNC-A] Processed ${tombstones.length} tombstones');
        }
      } catch (e) {
        debugPrint('[SYNC-A] Tombstone pull failed: $e');
      }

      // ═══════════════════════════════════════════════════════
      // STEP B: PUSH PENDING PARTY INSERTS
      // ═══════════════════════════════════════════════════════
      final pendingParties = await db.getItemsBySyncStatus(
        'parties',
        'PENDING_INSERT',
      );
      for (var p in pendingParties) {
        final localId = p['id'] as int;
        try {
          updatePartyLabel(localId, 'INITIALIZING...');
          final cloudRes = await _supabase
              .from('parties')
              .upsert({
                'name': p['name'],
                'mobile': p['mobile'],
                'email': p['email'],
                'password': p['password'],
                'is_active': p['is_active'] == 1,
                'is_deleted': p['is_deleted'] == 1,
                'updated_at': p['updated_at'],
              }, onConflict: 'name')
              .select()
              .single();

          final cloudId = cloudRes['id'].toString();
          await db.updatePartyServerId(localId, cloudId);
          await db.markSyncedByLocalId(
            'parties',
            localId,
            expectedStatus: 'PENDING_INSERT',
          ); // ✅ local ID use karo
          syncedCount++;
          debugPrint('[SYNC-B] Party synced: ${p['name']} → $cloudId');
        } catch (e) {
          errorCount++;
          debugPrint('[SYNC-B] Party insert failed (${p['name']}): $e');
        } finally {
          updatePartyLabel(localId, '');
        }
      }

      // ═══════════════════════════════════════════════════════
      // STEP C: PUSH PENDING TRANSACTION INSERTS & UPDATES (BATCHED)
      // ═══════════════════════════════════════════════════════
      final pendingTXs = await db.getItemsBySyncStatus(
        'transactions',
        'PENDING_INSERT',
      );
      final updateTXs = await db.getItemsBySyncStatus(
        'transactions',
        'PENDING_UPDATE',
      );
      final deleteTXs = await db.getItemsBySyncStatus(
        'transactions',
        'PENDING_DELETE',
      );
      final List<Map<String, dynamic>> allPendingTx = [
        ...pendingTXs,
        ...updateTXs,
        ...deleteTXs,
      ];

      if (allPendingTx.isNotEmpty) {
        final List<Map<String, dynamic>> batchPayload = [];
        final List<Map<String, dynamic>> successLocalUpdates = [];

        // Ensure party mapping is cached to avoid querying for every transaction
        final Map<int, String?> partyIdMap = {};

        for (var tx in allPendingTx) {
          final localTxId = tx['id'] as int;
          final int pId = tx['party_id'] as int;

          // Resolve party server ID
          if (!partyIdMap.containsKey(pId)) {
            final serverId = await db.getPartyServerId(pId);
            partyIdMap[pId] = serverId;
          }
          final serverId = partyIdMap[pId];
          if (serverId == null) continue;

          // Handle UUIDs
          String? txUuid = tx['app_sync_id']?.toString();
          if (txUuid == null || txUuid.isEmpty) {
            txUuid = const Uuid().v4();
            await (await db.database).update(
              'transactions',
              {'app_sync_id': txUuid},
              where: 'id = ?',
              whereArgs: [localTxId],
            );
          }

          // Fetch the freshest data straight from DB, just in case user edited it while loop was running
          final List<Map<String, dynamic>> latest = await (await db.database)
              .query(
                'transactions',
                where: 'id = ?',
                whereArgs: [localTxId],
                limit: 1,
              );
          if (latest.isEmpty ||
              (latest.first['sync_status'] != 'PENDING_INSERT' &&
                  latest.first['sync_status'] != 'PENDING_UPDATE' &&
                  latest.first['sync_status'] != 'PENDING_DELETE')) {
            continue;
          }

          final currentTx = latest.first;

          // Map for Supabase
          batchPayload.add({
            'id': txUuid,
            'party_id': serverId,
            'date': currentTx['date'],
            'details': currentTx['details'],
            'ctns': currentTx['ctns'],
            'amount': currentTx['amount'],
            'rate': currentTx['rate'],
            'cbm_kg': currentTx['cbm_kg'],
            'cbm_rate': currentTx['cbm_rate'],
            't_rate': currentTx['t_rate'],
            'invoice_no': currentTx['invoice_no'],
            'gst': currentTx['gst'],
            'other_expenses': currentTx['other_expenses'],
            'total_debit': currentTx['total_debit'],
            'credit': currentTx['credit'],
            'is_pending': currentTx['is_pending'] == 1,
            'is_deleted': currentTx['is_deleted'] == 1,
            'sort_order': currentTx['sort_order'],
            'deleted_by_name': currentTx['deleted_by_name'],
            'last_modified_by': currentTx['last_modified_by'],
            'updated_at':
                currentTx['updated_at'] ??
                DateTime.now().toUtc().toIso8601String(),
          });

          successLocalUpdates.add({
            'local_id': localTxId,
            'uuid': txUuid,
            'expected_status': currentTx['sync_status'],
          });
        }

        // Chunking the batch request (Max 500 items per chunk)
        for (int i = 0; i < batchPayload.length; i += 500) {
          final chunk = batchPayload.sublist(
            i,
            i + 500 > batchPayload.length ? batchPayload.length : i + 500,
          );
          final chunkMeta = successLocalUpdates.sublist(
            i,
            i + 500 > successLocalUpdates.length
                ? successLocalUpdates.length
                : i + 500,
          );

          try {
            await _supabase
                .from('transactions')
                .upsert(chunk, onConflict: 'id');
            // Update local SQLite for successful chunk
            for (var meta in chunkMeta) {
              await (await db.database).update(
                'transactions',
                {'server_id': meta['uuid']},
                where: 'id = ?',
                whereArgs: [meta['local_id']],
              );
              await db.markSyncedByLocalId(
                'transactions',
                meta['local_id'],
                expectedStatus: meta['expected_status'],
              );
              syncedCount++;
            }
            debugPrint(
              '[SYNC-BATCH] Upserted chunk of ${chunk.length} transactions.',
            );
          } catch (e) {
            errorCount += chunk.length;
            debugPrint('[SYNC-BATCH] TX UPSERT FAILED CHUNK: $e');
          }
        }
      }

      // ═══════════════════════════════════════════════════════
      // STEP D: PUSH PENDING PARTY UPDATES
      // ═══════════════════════════════════════════════════════
      final updateParties = await db.getItemsBySyncStatus(
        'parties',
        'PENDING_UPDATE',
      );
      for (var p in updateParties) {
        final localId = p['id'] as int;
        final List<Map<String, dynamic>> latest = await (await db.database)
            .query(
              'parties',
              columns: ['sync_status'],
              where: 'id = ?',
              whereArgs: [localId],
              limit: 1,
            );
        if (latest.isEmpty || latest.first['sync_status'] != 'PENDING_UPDATE') {
          continue;
        }
        try {
          if (p['server_id'] == null) continue;
          updatePartyLabel(localId, 'UPDATING...');
          await _supabase
              .from('parties')
              .update({
                'name': p['name'],
                'mobile': p['mobile'],
                'email': p['email'],
                'password': p['password'],
                'is_active': p['is_active'] == 1,
                'is_deleted': p['is_deleted'] == 1,
                'updated_at': p['updated_at'],
              })
              .eq('id', p['server_id']);
          await db.markSyncedByLocalId(
            'parties',
            localId,
            expectedStatus: 'PENDING_UPDATE',
          );
          syncedCount++;
        } catch (e) {
          errorCount++;
        } finally {
          updatePartyLabel(localId, '');
        }
      }

      // ═══════════════════════════════════════════════════════
      // ═══════════════════════════════════════════════════════
      // STEP F: PUSH PENDING DELETES (SOFT DELETES)
      // ═══════════════════════════════════════════════════════
      final deleteParties = await db.getItemsBySyncStatus(
        'parties',
        'PENDING_DELETE',
      );
      for (int i = 0; i < deleteParties.length; i += 500) {
        final chunk = deleteParties.skip(i).take(500).toList();
        final List<String> serverIds = [];
        final List<int> localIds = [];

        for (var p in chunk) {
          final sId = p['server_id']?.toString();
          if (sId != null && sId.isNotEmpty) {
            serverIds.add(sId);
            localIds.add(p['id'] as int);
          } else {
            // Local-only, just fake sync it so it gets processed
            await db.markSyncedByLocalId(
              'parties',
              p['id'] as int,
              expectedStatus: 'PENDING_DELETE',
            );
          }
        }

        if (serverIds.isNotEmpty) {
          try {
            await _supabase
                .from('parties')
                .update({
                  'is_deleted': true,
                  'updated_at': DateTime.now().toUtc().toIso8601String(),
                })
                .inFilter('id', serverIds);

            for (int lId in localIds) {
              await db.markSyncedByLocalId(
                'parties',
                lId,
                expectedStatus: 'PENDING_DELETE',
              );
            }
            syncedCount += serverIds.length;
          } catch (e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-F] Bulk Party delete failed: $e');
          }
        }
      }

      // ═══════════════════════════════════════════════════════
      // STEP G: PUSH OFFLINE PERMANENT DELETES (HARD DELETES)
      // ═══════════════════════════════════════════════════════
      final hardDeleteParties = await db.getItemsBySyncStatus(
        'parties',
        'PENDING_HARD_DELETE',
      );
      for (int i = 0; i < hardDeleteParties.length; i += 500) {
        final chunk = hardDeleteParties.skip(i).take(500).toList();
        final List<String> serverIds = [];
        final List<int> localIds = [];

        for (var p in chunk) {
          final sId = p['server_id']?.toString();
          final localId = p['id'] as int;
          localIds.add(localId);
          if (sId != null && sId.isNotEmpty) {
            serverIds.add(sId);
          }
        }

        if (serverIds.isNotEmpty) {
          try {
            await _supabase.from('parties').delete().inFilter('id', serverIds);
            syncedCount += serverIds.length;
          } catch (e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-G] Bulk hard delete parties failed: $e');
          }
        }

        for (int lId in localIds) {
          await (await db.database).delete(
            'parties',
            where: 'id = ?',
            whereArgs: [lId],
          );
        }
      }

      final hardDeleteTXs = await db.getItemsBySyncStatus(
        'transactions',
        'PENDING_HARD_DELETE',
      );
      for (int i = 0; i < hardDeleteTXs.length; i += 500) {
        final chunk = hardDeleteTXs.skip(i).take(500).toList();
        final List<String> serverIds = [];
        final List<int> localIds = [];

        for (var tx in chunk) {
          final sId = tx['app_sync_id']?.toString();
          final localId = tx['id'] as int;
          localIds.add(localId);
          if (sId != null && sId.isNotEmpty) {
            serverIds.add(sId);
          }
        }

        if (serverIds.isNotEmpty) {
          try {
            await _supabase
                .from('transactions')
                .delete()
                .inFilter('id', serverIds);
            syncedCount += serverIds.length;
          } catch (e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-G] Bulk hard delete TXs failed: $e');
          }
        }

        for (int lId in localIds) {
          await (await db.database).delete(
            'transactions',
            where: 'id = ?',
            whereArgs: [lId],
          );
        }
      }

      sw.stop();
      if (syncedCount > 0 || errorCount > 0) {
        debugPrint(
          '[FULL-SYNC] Done in ${sw.elapsedMilliseconds}ms. ✅ Synced: $syncedCount | ❌ Errors: $errorCount',
        );
        // Force UI refresh after local sync completes
        GlobalRefreshNotifier.instance.notifyRefresh();
      }
    } catch (e) {
      debugPrint('[SYNC] Fatal engine error: $e');
    } finally {
      isUploading.value = false;
    }
  }

  /// RECYCLE BIN RULE: Permanent Cloud Deletion with Tombstone
  static Future<void> hardDeleteFromRecycleBin(
    String tableName,
    String recordId,
  ) async {
    try {
      final db = DatabaseHelper.instance;
      final prefs = await SharedPreferences.getInstance();
      final adminId = prefs.getString(
        'admin_id',
      ); // We need the UUID of the admin deleting this

      // 1. DELETE FROM CLOUD TABLE
      await _supabase.from(tableName).delete().eq('id', recordId);

      // 2. INSERT INTO TOMBSTONE TABLE (This triggers other devices to delete locally)
      await _supabase.from('sync_tombstones').insert({
        'deleted_record_id': recordId,
        'table_name': tableName,
        'deleted_by': adminId,
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
      });

      // 3. CLEANUP LOCALLY
      await db.hardDeleteByServerId(tableName, recordId);

      debugPrint(
        '[BIN] Hard deleted $recordId from $tableName with tombstone.',
      );
    } catch (e) {
      debugPrint('[BIN] Failed to perform permanent delete: $e');
      throw Exception('Permanent deletion failed. Record might still exist.');
    }
  }

  static Future<void> updatePartyActiveStatus(
    String serverId,
    bool isActive,
  ) async {
    try {
      await _supabase
          .from('parties')
          .update({
            'is_active': isActive,
            'force_logout': !isActive,
            'is_deleted': !isActive,
          })
          .eq('id', serverId);
    } catch (e) {
      debugPrint('❌ Error updating party active status: $e');
    }
  }

  static Future<void> deleteMessageForEveryone(
    String partyServerId,
    String messageServerId,
  ) async {
    try {
      await _supabase
          .from('messages')
          .update({'is_deleted': true})
          .eq('id', messageServerId);
    } catch (e) {
      debugPrint('Error deleting message for everyone: $e');
    }
  }

  static Future<void> editMessageInCloud(
    String partyServerId,
    String messageServerId,
    String newMessage,
  ) async {
    try {
      await _supabase
          .from('messages')
          .update({'message': newMessage})
          .eq('id', messageServerId);
    } catch (e) {
      debugPrint('Error editing message in cloud: $e');
    }
  }

  static bool isValidUuid(String id) {
    if (id.isEmpty) return false;
    final uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    return uuidRegex.hasMatch(id);
  }

  static Future<void> restoreTransaction(String serverId) async {
    try {
      // Step 1: Clear LOCAL tombstone — SHIELD wapas block na kare
      final dbHelper = DatabaseHelper.instance;
      final db = await dbHelper.database;
      await db.delete(
        'sync_tombstones',
        where: 'deleted_record_id = ?',
        whereArgs: [serverId],
      );
      debugPrint('✅ [RESTORE] Local tombstone cleared for $serverId');

      // Step 3: Update cloud transactions — mark as alive
      await _supabase
          .from('transactions')
          .update({
            'is_deleted': false,
            'deleted_by_name': null,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', serverId);
      debugPrint('✅ [RESTORE] Marked $serverId as is_deleted=false in cloud');

      // Step 4: Also remove from local deleted_transactions_sync
      await db.delete(
        'deleted_transactions_sync',
        where: 'id = ?',
        whereArgs: [serverId],
      );
    } catch (e) {
      debugPrint(
        '⚠️ [RESTORE] Cloud restore failed (will retry via uploadUnsynced): $e',
      );
    }
  }

  static Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    String? id = prefs.getString('app_device_id');
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString('app_device_id', id);
    }
    return id;
  }

  /// Forces a full re-download of all cloud data by resetting the sync watermarks.
  /// Useful for fresh device setup or if local data is corrupted / out of sync.
  static Future<void> forceFullResync() async {
    try {
      debugPrint('🔄 [FORCE-RESYNC] Starting full cloud re-download...');
      final prefs = await SharedPreferences.getInstance();

      // 1. Reset sync watermarks so startGlobalSync catches up from the beginning
      await prefs.remove('last_party_catchup');
      await prefs.remove('last_tx_catchup');

      // 2. Run integrity reconciliation (downloads anything missing locally)
      await IntegritySyncService.reconcileAll();

      // 3. Re-run the global sync catch-up to pull any remaining records
      isDownloading.value = false; // Release guard so startGlobalSync can run
      await startGlobalSync();

      debugPrint('✅ [FORCE-RESYNC] Complete.');
    } catch (e) {
      debugPrint('❌ [FORCE-RESYNC] Error: $e');
      rethrow;
    }
  }

  /// Permanently deletes a batch of transactions from cloud + inserts tombstones.
  /// Used by the Recycle Bin bulk-delete action.
  static Future<void> hardDeleteTransactionsBatch(
    List<String> serverIds,
  ) async {
    if (serverIds.isEmpty) return;

    try {
      final db = DatabaseHelper.instance;
      final prefs = await SharedPreferences.getInstance();
      final adminId = prefs.getString('admin_id');
      final now = DateTime.now().toUtc().toIso8601String();

      debugPrint(
        '🗑️ [BIN-BATCH] Permanently deleting ${serverIds.length} transactions...',
      );

      // Process in chunks of 100 to stay within Supabase payload limits
      for (int i = 0; i < serverIds.length; i += 100) {
        final chunk = serverIds.sublist(
          i,
          i + 100 > serverIds.length ? serverIds.length : i + 100,
        );

        // 1. DELETE from cloud transactions table
        try {
          await _supabase.from('transactions').delete().inFilter('id', chunk);
        } catch (e) {
          debugPrint('⚠️ [BIN-BATCH] Cloud delete chunk error: $e');
        }

        // 2. Insert tombstones (signals other devices to delete locally)
        final tombstoneRows = chunk
            .map(
              (id) => {
                'deleted_record_id': id,
                'table_name': 'transactions',
                'deleted_by': adminId,
                'deleted_at': now,
              },
            )
            .toList();
        try {
          await _supabase.from('sync_tombstones').insert(tombstoneRows);
        } catch (e) {
          debugPrint('⚠️ [BIN-BATCH] Tombstone insert chunk error: $e');
        }

        // 3. Clean up locally (main table + bin sync table)
        for (final sId in chunk) {
          await db.hardDeleteByServerId('transactions', sId);
        }
      }

      // Trigger UI refresh
      GlobalRefreshNotifier.instance.notifyRefresh();
      debugPrint('✅ [BIN-BATCH] Permanent deletion complete.');
    } catch (e) {
      debugPrint('❌ [BIN-BATCH] Fatal error: $e');
      rethrow;
    }
  }
}

