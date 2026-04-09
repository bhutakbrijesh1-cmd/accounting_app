import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    content = f.read()

# find the exact string that was injected
exact_str = '''
  static Future<bool> verifyAndHealPartyIntegrity(String partyServerId) async {
    try {
      final db = DatabaseHelper.instance;
      final localHash = await db.getLocalIntegrityHash(partyServerId);
      final cloudHash = await _supabase.rpc('get_party_integrity_hash', params: {'p_uuid': partyServerId});
      
      if (localHash != cloudHash) {
         debugPrint('⚠️ [INTEGRITY] Hash Mismatch for $partyServerId! Local: $localHash, Cloud: $cloudHash. FORCING HEAL!');
         final cloudTxs = await _supabase.from('transactions').select().eq('party_id', partyServerId).eq('is_deleted', 0);
         for(var tx in cloudTxs) {
            final existing = await db.getItemsBySyncStatus('transactions', 'SYNCED'); 
            // Just basic overwrite to heal
            await db.upsertTransactionFromCloud(tx);
         }
         return true; // Healed
      }
      debugPrint('✅ [INTEGRITY] Hash matches for $partyServerId: $localHash');
      return true;
    } catch (e) {
      debugPrint('[INTEGRITY] Check failed (Check if RPC exists): $e');
      return false;
    }
  }
}
'''
exact_str = exact_str.strip() + '\n'

# Replace it out with just the closing bracket we original had
content = content.replace(exact_str, '}\n')

with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
    f.write(content)
print('Done!')
