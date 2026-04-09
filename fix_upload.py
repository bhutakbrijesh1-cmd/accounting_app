import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Locate Step C to E
start_marker = "      // ═══════════════════════════════════════════════════════\n      // STEP C: PUSH PENDING TRANSACTION INSERTS\n      // ═══════════════════════════════════════════════════════"
end_marker = "      // ═══════════════════════════════════════════════════════\n      // STEP F: PUSH PENDING DELETES\n      // ═══════════════════════════════════════════════════════"

idx_start = text.find(start_marker)
idx_end = text.find(end_marker)

if idx_start == -1 or idx_end == -1:
    print("Marks not found!")
    exit(1)

new_code = """      // ═══════════════════════════════════════════════════════
      // STEP C: PUSH PENDING TRANSACTION INSERTS & UPDATES (BATCHED)
      // ═══════════════════════════════════════════════════════
      final pendingTXs = await db.getItemsBySyncStatus('transactions', 'PENDING_INSERT');
      final updateTXs = await db.getItemsBySyncStatus('transactions', 'PENDING_UPDATE');
      List<Map<String, dynamic>> allPendingTx = [...pendingTXs, ...updateTXs];

      if (allPendingTx.isNotEmpty) {
        List<Map<String, dynamic>> batchPayload = [];
        List<Map<String, dynamic>> successLocalUpdates = [];
        
        // Ensure party mapping is cached to avoid querying for every transaction
        Map<int, String?> partyIdMap = {};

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

          // Verify status hasn't changed to deleted during loop
          final List<Map<String, dynamic>> latest = await (await db.database)
              .query('transactions', columns: ['sync_status', 'is_deleted'], where: 'id = ?', whereArgs: [localTxId], limit: 1);
          if (latest.isEmpty || (latest.first['sync_status'] != 'PENDING_INSERT' && latest.first['sync_status'] != 'PENDING_UPDATE')) {
            continue;
          }

          // Map for Supabase
          batchPayload.add({
            'id': txUuid,
            'party_id': serverId,
            'date': tx['date'],
            'details': tx['details'],
            'ctns': tx['ctns'],
            'amount': tx['amount'],
            'rate': tx['rate'],
            'cbm_kg': tx['cbm_kg'],
            'cbm_rate': tx['cbm_rate'],
            't_rate': tx['t_rate'],
            'invoice_no': tx['invoice_no'],
            'gst': tx['gst'],
            'other_expenses': tx['other_expenses'],
            'total_debit': tx['total_debit'],
            'credit': tx['credit'],
            'is_pending': tx['is_pending'] == 1,
            'is_deleted': tx['is_deleted'] == 1,
            'sort_order': tx['sort_order'],
            'updated_at': tx['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });

          successLocalUpdates.add({
            'local_id': localTxId,
            'uuid': txUuid,
            'expected_status': tx['sync_status']
          });
        }

        // Chunking the batch request (Max 500 items per chunk)
        for (int i = 0; i < batchPayload.length; i += 500) {
          final chunk = batchPayload.sublist(i, i + 500 > batchPayload.length ? batchPayload.length : i + 500);
          final chunkMeta = successLocalUpdates.sublist(i, i + 500 > successLocalUpdates.length ? successLocalUpdates.length : i + 500);
          
          try {
            await _supabase.from('transactions').upsert(chunk, onConflict: 'id');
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
            debugPrint('[SYNC-BATCH] Upserted chunk of ${chunk.length} transactions.');
          } catch (e) {
             errorCount += chunk.length;
             debugPrint('[SYNC-BATCH] TX UPSERT FAILED CHUNK: $e');
          }
        }
      }

      // ═══════════════════════════════════════════════════════
      // STEP D: PUSH PENDING PARTY UPDATES
      // ═══════════════════════════════════════════════════════
      final updateParties = await db.getItemsBySyncStatus('parties', 'PENDING_UPDATE');
      for (var p in updateParties) {
        final localId = p['id'] as int;
        final List<Map<String, dynamic>> latest = await (await db.database)
            .query('parties', columns: ['sync_status'], where: 'id = ?', whereArgs: [localId], limit: 1);
        if (latest.isEmpty || latest.first['sync_status'] != 'PENDING_UPDATE') {
          continue;
        }
        try {
          if (p['server_id'] == null) continue;
          updatePartyLabel(localId, 'UPDATING...');
          await _supabase.from('parties').update({
            'name': p['name'],
            'mobile': p['mobile'],
            'email': p['email'],
            'password': p['password'],
            'is_active': p['is_active'] == 1,
            'is_deleted': p['is_deleted'] == 1,
            'updated_at': p['updated_at'],
          }).eq('id', p['server_id']);
          await db.markSyncedByLocalId('parties', localId, expectedStatus: 'PENDING_UPDATE');
          syncedCount++;
        } catch (e) {
          errorCount++;
        } finally {
          updatePartyLabel(localId, '');
        }
      }

"""

new_text = text[:idx_start] + new_code + text[idx_end:]

with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
    f.write(new_text)

print("Batch Upsert logic injected.")
