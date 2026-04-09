import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# I will replace the mapping block
old_mapping = """          // Verify status hasn't changed to deleted during loop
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
          });"""


new_mapping = """          // Fetch the freshest data straight from DB, just in case user edited it while loop was running
          final List<Map<String, dynamic>> latest = await (await db.database)
              .query('transactions', where: 'id = ?', whereArgs: [localTxId], limit: 1);
          if (latest.isEmpty || (latest.first['sync_status'] != 'PENDING_INSERT' && latest.first['sync_status'] != 'PENDING_UPDATE')) {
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
            'updated_at': currentTx['updated_at'] ?? DateTime.now().toUtc().toIso8601String(),
          });

          successLocalUpdates.add({
            'local_id': localTxId,
            'uuid': txUuid,
            'expected_status': currentTx['sync_status']
          });"""

text = text.replace(old_mapping, new_mapping)

with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print("Mapped to currentTx successfully.")
