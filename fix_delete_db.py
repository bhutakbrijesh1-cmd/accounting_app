import re

with open('lib/database_helper.dart', 'r', encoding='utf-8') as f:
    text = f.read()

replacement1 = """  Future<int> deleteBinEntry(int id, {bool notify = true}) async {
    final db = await database;
    try {
      final tx = await db.query('transactions', where: 'id = ?', whereArgs: [id]);
      if (tx.isNotEmpty) {
        await db.update('transactions', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'id = ?', whereArgs: [id]);
        if (notify) notifyBinChanged();
        notifyTransactionsChanged();
        CloudSyncService.uploadUnsynced();
        return 1;
      }

      final p = await db.query('parties', where: 'id = ?', whereArgs: [id]);
      if (p.isNotEmpty) {
        await db.update('transactions', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'party_id = ?', whereArgs: [id]);
        await db.update('parties', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'id = ?', whereArgs: [id]);
        if (notify) notifyBinChanged();
        notifyPartiesChanged();
        CloudSyncService.uploadUnsynced();
        return 1;
      }
      return 0;
    } catch (e) {
      debugPrint('🚨 Error in deleteBinEntry: $e');
      return 0;
    }
  }"""

pattern1 = re.compile(r"  Future<int> deleteBinEntry\(int id, \{bool notify = true\}\) async \{.*?    \}\n  \}", re.DOTALL)
match1 = pattern1.search(text)

if match1:
    text = text[:match1.start()] + replacement1 + text[match1.end():]
    print("Replaced deleteBinEntry successfully.")
else:
    print("Could not find deleteBinEntry")

replacement2 = """  Future<void> bulkDeleteTransactionsPermanently(List<int> ids) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in ids) {
        batch.update('transactions', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
    notifyBinChanged();
    GlobalRefreshNotifier.instance.notifyRefresh();
    CloudSyncService.uploadUnsynced();
  }

  Future<void> bulkDeleteBinEntries(List<int> ids) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in ids) {
        batch.update('transactions', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'party_id = ?', whereArgs: [id]);
        batch.update('parties', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
    notifyBinChanged();
    GlobalRefreshNotifier.instance.notifyRefresh();
    CloudSyncService.uploadUnsynced();
  }

  Future<int?> getLocalIdByServerId"""

pattern2 = re.compile(r"  Future<void> bulkDeleteTransactionsPermanently\(List<int> ids\) async \{.*?  Future<int\?> getLocalIdByServerId", re.DOTALL)
match2 = pattern2.search(text)

if match2:
    text = text[:match2.start()] + replacement2 + text[match2.end():]
    print("Replaced bulkDeleteTransactionsPermanently successfully.")
else:
    print("Could not find bulkDeleteTransactionsPermanently")


replacement3 = """  Future<void> emptyRecycleBin() async {
    final db = await database;
    try {
      await db.update('transactions', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'is_deleted = 1');
      await db.update('parties', {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2}, where: 'is_deleted = 1');
    } catch (e) {
      debugPrint('🧹 [DEEP_CLEAN] Error purging emptyRecycleBin: $e');
    }
    notifyBinChanged();
    debugPrint('🧹 [DEEP_CLEAN] Recycle Bin is now EMPTY.');
    CloudSyncService.uploadUnsynced();
  }"""
  
pattern3 = re.compile(r"  Future<void> emptyRecycleBin\(\) async \{.*?CloudSyncService\.uploadUnsynced\(\);\n  \}", re.DOTALL)
match3 = pattern3.search(text)

if match3:
    text = text[:match3.start()] + replacement3 + text[match3.end():]
    print("Replaced emptyRecycleBin successfully.")
else:
    print("Could not find emptyRecycleBin")


with open('lib/database_helper.dart', 'w', encoding='utf-8') as f:
    f.write(text)
