import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Fix Party Catchup Pagination
party_catchup_old = """      // 1. CATCH UP PARTIES: Pull any profiles updated on other devices
      final prefs = await SharedPreferences.getInstance();
      final lastPartySync =
          prefs.getString('last_party_catchup') ?? '1970-01-01T00:00:00Z';
      final partiesData = await _supabase
          .from('parties')
          .select()
          .gt('updated_at', lastPartySync);

      for (var data in partiesData) {"""

party_catchup_new = """      // 1. CATCH UP PARTIES: Pull any profiles updated on other devices
      final prefs = await SharedPreferences.getInstance();
      final lastPartySync = prefs.getString('last_party_catchup') ?? '1970-01-01T00:00:00Z';
      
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
          if (data['updated_at'] != null && data['updated_at'].toString().compareTo(latestPartyTime) > 0) {
             latestPartyTime = data['updated_at'].toString();
          }"""

text = text.replace(party_catchup_old, party_catchup_new)

# Add closing braces for the while loop of party catchup
party_catchup_close_old = """        await dbHelper.updatePartyInCloudLocally(partyId, data);
        _serverIdToLocalId[serverId] = partyId;
      }
      await prefs.setString(
        'last_party_catchup',
        DateTime.now().toUtc().toIso8601String(),
      );"""

party_catchup_close_new = """        await dbHelper.updatePartyInCloudLocally(partyId, data);
        _serverIdToLocalId[serverId] = partyId;
      }
      
      partyOffset += partiesData.length;
      if (partiesData.length < 1000) {
         hasMoreParties = false;
      }
    }
    if (latestPartyTime != lastPartySync) {
      await prefs.setString('last_party_catchup', latestPartyTime);
    }"""

text = text.replace(party_catchup_close_old, party_catchup_close_new)

# 2. Fix Transaction Catchup Pagination
tx_catchup_old = """      // 4. CATCH UP TRANSACTIONS: Pull missed records from other devices
      final lastTxSync =
          prefs.getString('last_tx_catchup') ?? '1970-01-01T00:00:00Z';
      final cloudTxs = await _supabase
          .from('transactions')
          .select()
          .gt('updated_at', lastTxSync)
          .order('updated_at', ascending: true);

      if (cloudTxs.isNotEmpty) {
        for (var tx in cloudTxs) {"""

tx_catchup_new = """      // 4. CATCH UP TRANSACTIONS: Pull missed records from other devices
      final lastTxSync = prefs.getString('last_tx_catchup') ?? '1970-01-01T00:00:00Z';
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
          if (tx['updated_at'] != null && tx['updated_at'].toString().compareTo(latestTxTime) > 0) {
             latestTxTime = tx['updated_at'].toString();
          }"""

text = text.replace(tx_catchup_old, tx_catchup_new)

tx_catchup_close_old = """            debugPrint(
              '⚠️ [CATCHUP] Skipping TX ${tx['id']} — party $pSId not found',
            );
          }
        }
      }"""

tx_catchup_close_new = """            debugPrint(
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
      }"""

text = text.replace(tx_catchup_close_old, tx_catchup_close_new)

# 3. Fix Orphan Cleanup Chunking (Parties)
party_orphan_old = """      if (localServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [CLEANUP] Verifying ${localServerIds.length} local parties against Cloud...',
        );
        final cloudParties = await _supabase
            .from('parties')
            .select('id')
            .inFilter('id', localServerIds);
        final Set<String> cloudIds = (cloudParties as List)
            .map((p) => p['id'].toString())
            .toSet();"""

party_orphan_new = """      if (localServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [CLEANUP] Verifying ${localServerIds.length} local parties against Cloud...',
        );
        final Set<String> cloudIds = {};
        for (int i = 0; i < localServerIds.length; i += 500) {
          final chunk = localServerIds.sublist(i, i + 500 > localServerIds.length ? localServerIds.length : i + 500);
          final cloudPartiesChunk = await _supabase
              .from('parties')
              .select('id')
              .inFilter('id', chunk);
          cloudIds.addAll((cloudPartiesChunk as List).map((p) => p['id'].toString()));
        }"""

text = text.replace(party_orphan_old, party_orphan_new)

# 4. Fix Orphan Cleanup Chunking (Transactions)
tx_orphan_old = """      if (txServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [TX-CLEANUP] Verifying ${txServerIds.length} local transactions against Cloud...',
        );
        final cloudTXs = await _supabase
            .from('transactions')
            .select('id')
            .inFilter('id', txServerIds);
        final Set<String> cloudIds = (cloudTXs as List)
            .map((tx) => tx['id'].toString())
            .toSet();"""

tx_orphan_new = """      if (txServerIds.isNotEmpty) {
        debugPrint(
          '🔍 [TX-CLEANUP] Verifying ${txServerIds.length} local transactions against Cloud...',
        );
        final Set<String> cloudIds = {};
        for (int i = 0; i < txServerIds.length; i += 500) {
          final chunk = txServerIds.sublist(i, i + 500 > txServerIds.length ? txServerIds.length : i + 500);
          final cloudTXsChunk = await _supabase
              .from('transactions')
              .select('id')
              .inFilter('id', chunk);
          cloudIds.addAll((cloudTXsChunk as List).map((p) => p['id'].toString()));
        }"""

text = text.replace(tx_orphan_old, tx_orphan_new)

with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print("Pagination & Chunking injected.")
