import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

replacement_f = """      // ═══════════════════════════════════════════════════════
      // STEP F: PUSH PENDING DELETES (SOFT DELETES)
      // ═══════════════════════════════════════════════════════
      final deleteParties = await db.getItemsBySyncStatus('parties', 'PENDING_DELETE');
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
             await db.markSyncedByLocalId('parties', p['id'] as int, expectedStatus: 'PENDING_DELETE');
          }
        }
        
        if (serverIds.isNotEmpty) {
          try {
            await _supabase.from('parties').update({
              'is_deleted': true,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }).inFilter('id', serverIds);
            
            for (int lId in localIds) {
              await db.markSyncedByLocalId('parties', lId, expectedStatus: 'PENDING_DELETE');
            }
            syncedCount += serverIds.length;
          } catch (e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-F] Bulk Party delete failed: $e');
          }
        }
      }

      final deleteTXs = await db.getItemsBySyncStatus('transactions', 'PENDING_DELETE');
      for (int i = 0; i < deleteTXs.length; i += 500) {
        final chunk = deleteTXs.skip(i).take(500).toList();
        final List<String> serverIds = [];
        final List<int> localIds = [];
        String? latestAdminName;
        
        for (var tx in chunk) {
          final txServerId = tx['app_sync_id']?.toString();
          final localTxId = tx['id'] as int;
          if (txServerId != null && txServerId.isNotEmpty) {
            serverIds.add(txServerId);
            localIds.add(localTxId);
            if (tx['deleted_by_name'] != null) {
               latestAdminName = tx['deleted_by_name']?.toString();
            }
          } else {
             // Local-only, delete directly
             await db.hardDeleteByLocalId('transactions', localTxId);
             syncedCount++;
          }
        }
        
        if (serverIds.isNotEmpty) {
          try {
            final updateData = {
              'is_deleted': true,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            };
            if (latestAdminName != null) {
              updateData['deleted_by_name'] = latestAdminName;
            }
            
            await _supabase.from('transactions').update(updateData).inFilter('id', serverIds);
            
            for (int lId in localIds) {
               await db.hardDeleteByLocalId('transactions', lId); // As per original design, hard delete locally after soft delete in cloud
            }
            syncedCount += serverIds.length;
          } catch (e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-F] Bulk TX delete failed: $e');
            // STILL local hard delete them to prevent stuck items
            for (int lId in localIds) {
               await db.hardDeleteByLocalId('transactions', lId);
            }
          }
        }
      }

      // ═══════════════════════════════════════════════════════
      // STEP G: PUSH OFFLINE PERMANENT DELETES (HARD DELETES)
      // ═══════════════════════════════════════════════════════
      final hardDeleteParties = await db.getItemsBySyncStatus('parties', 'PENDING_HARD_DELETE');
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
           await (await db.database).delete('parties', where: 'id = ?', whereArgs: [lId]);
        }
      }

      final hardDeleteTXs = await db.getItemsBySyncStatus('transactions', 'PENDING_HARD_DELETE');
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
            await _supabase.from('transactions').delete().inFilter('id', serverIds);
            syncedCount += serverIds.length;
          } catch(e) {
            errorCount += serverIds.length;
            debugPrint('[SYNC-G] Bulk hard delete TXs failed: $e');
          }
        }
        
        for (int lId in localIds) {
           await (await db.database).delete('transactions', where: 'id = ?', whereArgs: [lId]);
        }
      }"""

# regex block replacement
pattern = re.compile(r"// ═══════════════════════════════════════════════════════\s*// STEP F: PUSH PENDING DELETES \(SOFT DELETES\)\s*// ═══════════════════════════════════════════════════════.*?sw\.stop\(\);", re.DOTALL)
match = pattern.search(text)

if match:
    # Append sw.stop() that was matched out
    replaced_text = text[:match.start()] + replacement_f + "\n\n      sw.stop();" + text[match.end():]
    with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
        f.write(replaced_text)
    print("Replaced successfully")
else:
    print("Match not found")
