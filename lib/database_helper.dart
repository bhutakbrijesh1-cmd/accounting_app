import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _database;
  DatabaseHelper._internal();

  // Reactive Streams
  final _partiesController = StreamController<void>.broadcast();
  final _transactionsController = StreamController<void>.broadcast();
  final _binController = StreamController<void>.broadcast();

  Stream<void> get partiesStream => _partiesController.stream;
  Stream<void> get transactionsStream => _transactionsController.stream;
  Stream<void> get binStream => _binController.stream;

  Stream<List<Map<String, dynamic>>> getPartiesWithBalanceStream() async* {
    yield await getPartiesWithBalance();
    await for (final _ in partiesStream) {
      yield await getPartiesWithBalance();
    }
  }

  Stream<List<Map<String, dynamic>>> getTransactionsStream(int partyId) async* {
    yield await getTransactionsForParty(partyId);
    await for (final _ in transactionsStream) {
      yield await getTransactionsForParty(partyId);
    }
  }

  Stream<List<Map<String, dynamic>>> getBinEntriesStream(String type) async* {
    yield await getBinEntries(type);
    await for (final _ in binStream) {
      yield await getBinEntries(type);
    }
  }

  Stream<List<Map<String, dynamic>>> getPendingTransactionsStream() async* {
    yield await getPendingTransactions();
    await for (final _ in transactionsStream) {
      yield await getPendingTransactions();
    }
  }

  void notifyPartiesChanged() => _partiesController.add(null);
  void notifyTransactionsChanged() => _transactionsController.add(null);
  void notifyBinChanged() => _binController.add(null);

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final String path = join(await getDatabasesPath(), 'accounting_app.db');
    return openDatabase(
      path,
      version: 17,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE parties(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        mobile TEXT,
        email TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE transactions(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        party_id INTEGER NOT NULL,
        date TEXT,
        details TEXT,
        ctns TEXT,
        amount REAL,
        rate REAL,
        cbm_kg REAL,
        cbm_rate REAL,
        t_rate REAL,
        invoice_no TEXT,
        gst REAL,
        other_expenses REAL,
        total_debit REAL,
        credit REAL,
        is_pending INTEGER DEFAULT 0,
        highlighted_fields TEXT,
        highlight_color INTEGER,
        cell_colors TEXT,
        cell_color INTEGER,
        FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
      )
    ''');
    
    // Create Index for faster queries
    await db.execute('CREATE INDEX IF NOT EXISTS idx_transactions_party_date ON transactions(party_id, date)');
    await _createBinTable(db);
    await _createPaymentModesTable(db);
    await _createDraftsTable(db);
    await _createExcelDraftsTable(db);
    await _createPartyNotesTable(db);
  }

  Future<void> _createPaymentModesTable(Database db) async {
    await db.execute('''
      CREATE TABLE payment_modes(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        logo_path TEXT
      )
    ''');
    // Pre-populate with defaults (bundled assets)
    final defaults = [
      {'name': 'RTGS', 'logoPath': null}, // Standard icon
      {'name': 'GPAY', 'logoPath': null}, // Standard icon
      {'name': 'PHONEPE', 'logoPath': 'assets/payment_logos/phonepe.png'},
      {'name': 'PAYTM', 'logoPath': 'assets/payment_logos/paytm.png'},
      {'name': 'AMAZON PAY', 'logoPath': 'assets/payment_logos/amazonpay.png'},
      {'name': 'UPI', 'logoPath': 'assets/payment_logos/upi.png'},
      {'name': 'CASH', 'logoPath': 'assets/payment_logos/cash.png'},
      {'name': 'CHEQUE', 'logoPath': 'assets/payment_logos/cheque.png'},
      {'name': 'BANK TRANSFER', 'logoPath': 'assets/payment_logos/bank_transfer.png'},
    ];
    for (var m in defaults) {
      await db.insert('payment_modes', {'name': m['name'], 'logo_path': m['logoPath']});
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createBinTable(db);
    }
    if (oldVersion < 3) {
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN is_pending INTEGER DEFAULT 0');
      } catch (e) {
        // Ignore if already exists (safe migration)
      }
    }
    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN highlighted_fields TEXT');
        await db.execute('ALTER TABLE transactions ADD COLUMN highlight_color INTEGER');
      } catch (e) {
        // Safe
      }
    }
    if (oldVersion < 17) {
       try {
         await db.execute('CREATE INDEX IF NOT EXISTS idx_transactions_party_date ON transactions(party_id, date)');
       } catch (e) {
         // Index might already exist
       }
    }
    if (oldVersion < 5) {
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN highlight_color INTEGER');
      } catch (e) {
        // Ignore
      }
    }
    if (oldVersion < 6) {
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN cell_colors TEXT');
      } catch (e) {
        // Ignore key error
      }
    }
    if (oldVersion < 7) {
      try {
        await _createPaymentModesTable(db);
      } catch (e) {
        // Ignore
      }
    }
    if (oldVersion < 9) {
      final defaults = [
        {'name': 'PHONEPE', 'logo_path': 'assets/payment_logos/phonepe.png'},
        {'name': 'PAYTM', 'logo_path': 'assets/payment_logos/paytm.png'},
        {'name': 'AMAZON PAY', 'logo_path': 'assets/payment_logos/amazonpay.png'},
        {'name': 'UPI', 'logo_path': 'assets/payment_logos/upi.png'},
        {'name': 'CASH', 'logo_path': 'assets/payment_logos/cash.png'},
        {'name': 'CHEQUE', 'logo_path': 'assets/payment_logos/cheque.png'},
        {'name': 'BANK TRANSFER', 'logo_path': 'assets/payment_logos/bank_transfer.png'},
      ];
      for (var m in defaults) {
        try {
          await db.insert('payment_modes', m);
        } catch (e) {
          // Update logo path if name exists
          await db.update('payment_modes', {'logo_path': m['logo_path']}, where: 'name = ?', whereArgs: [m['name']]);
        }
      }
    }
    if (oldVersion < 12) {
      try {
        await db.execute('ALTER TABLE excel_drafts ADD COLUMN row_count INTEGER');
      } catch (e) {
        // Safe migration
      }
    }
    if (oldVersion < 14) {
      // Robust catch-all for columns and tables missing due to skipped or failed migrations
      final List<String> columnsToAdd = [
        'is_pending INTEGER DEFAULT 0',
        'highlighted_fields TEXT',
        'highlight_color INTEGER',
        'cell_colors TEXT',
        'cell_color INTEGER'
      ];
      
      for (final col in columnsToAdd) {
        try {
          await db.execute('ALTER TABLE transactions ADD COLUMN $col');
        } catch (e) {
          // Normal if column already exists
        }
      }

      try { await _createDraftsTable(db); } catch (_) {}
      try { await _createExcelDraftsTable(db); } catch (_) {}
    }
    if (oldVersion < 16) {
      try { await _createPartyNotesTable(db); } catch (_) {}
    }
  }

  Future<void> _createPartyNotesTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE party_notes(
          party_id INTEGER PRIMARY KEY,
          excel_data TEXT,
          word_data TEXT,
          updated_at TEXT,
          FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createDraftsTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE drafts(
          id TEXT PRIMARY KEY,
          data TEXT
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createExcelDraftsTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE excel_drafts(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          party_name TEXT,
          import_date TEXT,
          row_count INTEGER,
          data TEXT,
          created_at TEXT
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createBinTable(Database db) async {
    await db.execute('''
      CREATE TABLE bin_entries(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_type TEXT NOT NULL, 
        original_id INTEGER,
        party_name TEXT,
        description TEXT,
        old_data TEXT, 
        new_data TEXT, 
        timestamp TEXT NOT NULL
      )
    ''');
  }

  Future<bool> hasTransactions(int partyId) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> results = await db.query(
      'transactions',
      columns: ['id'],
      where: 'party_id = ?',
      whereArgs: [partyId],
      limit: 1,
    );
    return results.isNotEmpty;
  }

  Future<Map<String, dynamic>?> findDeletedPartyByName(String name) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> maps = await db.query(
      'bin_entries',
      where: 'item_type = ? AND party_name = ?',
      whereArgs: ['deleted_party', name.toUpperCase()],
      orderBy: 'timestamp DESC',
      limit: 1,
    );
    if (maps.isNotEmpty) return maps.first;
    return null;
  }

  // --- Bin / History Methods ---

  Future<int> addToBin({
    required String itemType,
    required String description,
    int? originalId,
    String? partyName,
    Map<String, dynamic>? oldData,
    Map<String, dynamic>? newData,
  }) async {
    final db = await instance.database;
    // Auto-clean old entries whenever we add a new one
    await cleanOldBinEntries(); 
    
    final res = await db.insert('bin_entries', {
      'item_type': itemType,
      'original_id': originalId,
      'party_name': partyName,
      'description': description,
      'old_data': oldData != null ? jsonEncode(oldData) : null,
      'new_data': newData != null ? jsonEncode(newData) : null,
      'timestamp': DateTime.now().toIso8601String(),
    });
    notifyBinChanged();
    return res;
  }

  Future<int?> restoreFromBin(int binId) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> maps = await db.query('bin_entries', where: 'id = ?', whereArgs: [binId]);
    if (maps.isEmpty) return null;

    final entry = maps.first;
    final itemType = entry['item_type'] as String;
    final oldDataStr = entry['old_data'] as String?;
    
    if (oldDataStr == null) return null;
    
    Map<String, dynamic> oldData;
    try {
      oldData = jsonDecode(oldDataStr);
    } catch (e) {
      // Fallback: Try to parse toString() format if possible, or just fail loud.
      // Basic repair for simple maps: {key: value} -> {"key": "value"}
      // But it's risky.
      debugPrint('Error decoding JSON: $e');
      throw Exception('Data is in legacy format and cannot be restored. Only newly deleted items are supported.');
    }

    int? restoredId;

    switch (itemType) {
      case 'deleted_party':
        // Restore Party
        final partyMap = oldData['party'] as Map<String, dynamic>?; // If saved as nested
        final partyName = partyMap?['name'] ?? oldData['party_name']; // Fallback

        if (partyName != null) {
          final int? existingId = await findPartyByName(partyName);
          String nameToUse = partyName;
          
          if (existingId != null) {
            nameToUse = '$partyName (Restored)';
          }

          final restoredPartyId = await createParty(nameToUse);
          restoredId = restoredPartyId;
          
          // Restore Transactions
          final transactions = (oldData['transactions'] as List<dynamic>?) ?? [];
          final batch = db.batch();
          for (var tx in transactions) {
             final txMap = Map<String, dynamic>.from(tx as Map<String, dynamic>);
             txMap.remove('id'); // Generate new ID
             txMap['party_id'] = restoredPartyId;
             batch.insert('transactions', _sanitizeMap(txMap));
          }
          await batch.commit(noResult: true);
        }
        notifyPartiesChanged(); // UI Refresh
        notifyTransactionsChanged(); // UI Refresh
        break;

      case 'deleted_transaction':
        final txMap = Map<String, dynamic>.from(oldData);
        // Ensure party exists
        final pName = entry['party_name'] as String?;
        if (pName != null) {
          final int? pId = await findPartyByName(pName);
          if (pId != null) {
             txMap.remove('id');
             txMap['party_id'] = pId;
             await db.insert('transactions', _sanitizeMap(txMap));
             notifyTransactionsChanged(); // UI Refresh
             notifyPartiesChanged(); // Balance changed
          } else {
            throw Exception('The party "$pName" associated with this transaction no longer exists. Please recreate the party first.');
          }
        }
        break;
      
      case 'renamed_party':
        final oldName = oldData['name'];
        if (oldName != null) {
          // We stored newData as {'name': newName}
          final newDataStr = entry['new_data'] as String?;
          if (newDataStr != null) {
             final newData = jsonDecode(newDataStr);
             final nameWhenRenamed = newData['name'];
             if (nameWhenRenamed != null) {
                // Find party that currently has 'nameWhenRenamed'
                final int? pid = await findPartyByName(nameWhenRenamed);
                if (pid != null) {
                   try {
                     await updatePartyName(pid, oldName);
                     restoredId = pid;
                     notifyPartiesChanged(); // UI Refresh
                   } catch (e) {
                     debugPrint('Error restoring name: $e');
                   }
                }
             }
          }
        }
        break;

      case 'edited_transaction':
        final originalId = entry['original_id'] as int?;
        if (originalId != null) {
          // Check if transaction still exists (we might have deleted it since?)
          // If it exists, update it.
          final existing = await db.query('transactions', where: 'id = ?', whereArgs: [originalId]);
           if (existing.isNotEmpty) {
             // We need to restore it.
             // oldData contains the full transaction map
             await updateTransaction(originalId, oldData);
           } else {
             // Re-create it.
              final txMap = Map<String, dynamic>.from(oldData);
              
              // Ensure party exists
              final partyId = txMap['party_id'] as int;
              final pExists = await db.query('parties', where: 'id = ?', whereArgs: [partyId]);
              
              if (pExists.isEmpty) {
                  throw Exception('The party (ID: $partyId) associated with this transaction no longer exists. Please recreate the party first.');
              }

              try {
                 // Try to insert with original ID
                 await db.insert('transactions', _sanitizeMap(txMap));
              } catch (e) {
                 // Return to auto-increment if ID conflicts
                 txMap.remove('id');
                 await db.insert('transactions', _sanitizeMap(txMap));
              }
           }
          notifyTransactionsChanged(); // UI Refresh
          notifyPartiesChanged(); // Balance changed
        }
        break;
    }

    // Remove from bin after restore
    await db.delete('bin_entries', where: 'id = ?', whereArgs: [binId]);
    notifyBinChanged();
    return restoredId;
  }

  Future<void> restoreTransactionsBatch(List<int> binIds) async {
    if (binIds.isEmpty) return;
    
    final db = await instance.database;
    final batch = db.batch();
    
    // Get all bin entries efficiently
    final placeholders = List.filled(binIds.length, '?').join(',');
    final List<Map<String, dynamic>> entries = await db.query(
      'bin_entries', 
      where: 'id IN ($placeholders)', 
      whereArgs: binIds
    );

    // Cache parties to avoid repeated lookups
    final Map<String, int> partyCache = await getPartiesMap();
    final Set<int> processedBinIds = {};

    for (var entry in entries) {
       final itemType = entry['item_type'] as String;
       if (itemType != 'deleted_transaction') continue; // Only optimize transactions for now
       
       final oldDataStr = entry['old_data'] as String?;
       if (oldDataStr == null) continue;

       try {
         final oldData = jsonDecode(oldDataStr);
         final txMap = Map<String, dynamic>.from(oldData);
         
         // Party check
         final pName = entry['party_name'] as String?;
         if (pName != null) {
            int? pId = partyCache[pName.toUpperCase()];
            // If not in cache, fallback check (rare)
            if (pId == null) {
               pId = await findPartyByName(pName);
               if (pId != null) partyCache[pName.toUpperCase()] = pId;
            }

            if (pId != null) {
               txMap.remove('id');
               txMap['party_id'] = pId;
               batch.insert('transactions', _sanitizeMap(txMap));
               processedBinIds.add(entry['id'] as int);
            }
         }
       } catch (e) {
         debugPrint('Batch restore error for ${entry['id']}: $e');
       }
    }

    if (processedBinIds.isNotEmpty) {
       // Commit inserts
       await batch.commit(noResult: true);
       
       // Delete restored bin entries
       final delBatch = db.batch();
       for (var id in processedBinIds) {
          delBatch.delete('bin_entries', where: 'id = ?', whereArgs: [id]);
       }
       await delBatch.commit(noResult: true);
       
       notifyTransactionsChanged();
       notifyPartiesChanged();
       notifyBinChanged();
    }
  }

  Future<void> deleteBinEntry(int id) async {
    final db = await instance.database;
    await db.delete('bin_entries', where: 'id = ?', whereArgs: [id]);
    notifyBinChanged();
  }

  Future<List<Map<String, dynamic>>> getBinEntries(String itemType) async {
    final db = await instance.database;
    return db.query(
      'bin_entries', 
      where: 'item_type = ?', 
      whereArgs: [itemType],
      orderBy: 'timestamp DESC'
    );
  }

  Future<Map<String, dynamic>?> getBinEntryById(int id) async {
    final db = await instance.database;
    final results = await db.query('bin_entries', where: 'id = ?', whereArgs: [id]);
    return results.isNotEmpty ? results.first : null;
  }

  Future<void> cleanOldBinEntries() async {
    final db = await instance.database;
    final thirtyDaysAgo = DateTime.now().subtract(const Duration(days: 30)).toIso8601String();
    await db.delete('bin_entries', where: 'timestamp < ?', whereArgs: [thirtyDaysAgo]);
  }

  Map<String, dynamic> _sanitizeMap(Map<String, dynamic> data) {
    final sanitizedMap = <String, dynamic>{};
    data.forEach((key, value) {
      if (value is String || value is num || value == null) {
        sanitizedMap[key] = value;
      } else {
        sanitizedMap[key] = value.toString();
      }
    });
    return sanitizedMap;
  }

  Future<void> insertBatchTransactions(List<Map<String, dynamic>> transactions) async {
    final db = await instance.database;
    final batch = db.batch();
    for (final tx in transactions) {
      batch.insert('transactions', _sanitizeMap(tx));
    }
    await batch.commit(noResult: true);
    notifyTransactionsChanged();
    notifyPartiesChanged();
  }

  Future<int> insertTransaction(Map<String, dynamic> row) async {
    final db = await instance.database;
    final id = await db.insert('transactions', _sanitizeMap(row));
    notifyTransactionsChanged();
    notifyPartiesChanged();
    return id;
  }

  Future<int> updateTransaction(int id, Map<String, dynamic> row) async {
    final db = await instance.database;
    final res = await db.update('transactions', _sanitizeMap(row), where: 'id = ?', whereArgs: [id]);
    notifyTransactionsChanged();
    notifyPartiesChanged();
    return res;
  }

  Future<int> deleteTransaction(int id) async {
    final db = await instance.database;
    final res = await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
    notifyTransactionsChanged();
    notifyPartiesChanged();
    return res;
  }

  // --- Payment Mode Methods ---

  Future<List<Map<String, dynamic>>> getPaymentModes() async {
    final db = await instance.database;
    return db.query('payment_modes', orderBy: 'name ASC');
  }

  Future<int> insertPaymentMode(String name, {String? logoPath}) async {
    final db = await instance.database;
    return db.insert('payment_modes', {
      'name': name.toUpperCase(),
      'logo_path': logoPath,
    });
  }

  Future<int> updatePaymentMode(int id, String newName, {String? logoPath}) async {
    final db = await instance.database;
    final Map<String, dynamic> row = {'name': newName.toUpperCase()};
    if (logoPath != null) row['logo_path'] = logoPath;
    return db.update('payment_modes', row, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deletePaymentMode(int id) async {
    final db = await instance.database;
    return db.delete('payment_modes', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updatePartyName(int partyId, String newName) async {
    final db = await instance.database;
    final res = await db.update(
      'parties',
      {'name': newName.toUpperCase()},
      where: 'id = ?',
      whereArgs: [partyId],
    );
    notifyPartiesChanged();
    return res;
  }

  Future<List<String>> searchParties(String query) async {
    final db = await instance.database;
    if (query.isEmpty) return [];
    final List<Map<String, dynamic>> maps = await db.query(
      'parties',
      columns: ['name'],
      where: 'name LIKE ?',
      whereArgs: ['${query.toUpperCase()}%'],
      limit: 5,
    );
    return List.generate(maps.length, (i) => maps[i]['name'] as String);
  }

  Future<int?> findPartyByName(String name) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> maps = await db.query('parties', columns: ['id'], where: 'name = ?', whereArgs: [name.toUpperCase()], limit: 1);
    if (maps.isNotEmpty) return maps.first['id'] as int?;
    return null;
  }

  Future<Map<String, int>> getPartiesMap() async {
    final db = await instance.database;
    final List<Map<String, dynamic>> maps = await db.query('parties', columns: ['id', 'name']);
    final Map<String, int> result = {};
    for (var m in maps) {
      if (m['name'] != null) {
        result[m['name'].toString().toUpperCase()] = m['id'] as int;
      }
    }
    return result;
  }

  Future<int> createParty(String name) async {
    final db = await instance.database;
    final id = await db.insert('parties', {'name': name.toUpperCase()});
    notifyPartiesChanged();
    return id;
  }
  
  Future<int> findOrCreateParty(String name) async {
    final upperCaseName = name.toUpperCase();
    final existingPartyId = await findPartyByName(upperCaseName);
    if (existingPartyId != null) {
      return existingPartyId;
    } else {
      return createParty(upperCaseName);
    }
  }

  Future<void> deleteParty(int partyId) async {
    final db = await instance.database;
    await db.delete('parties', where: 'id = ?', whereArgs: [partyId]);
    notifyPartiesChanged();
  }

  Future<void> nillPartyBalance(int partyId) async {
    final balanceData = await getPartiesWithBalance();
    final party = balanceData.firstWhere((p) => p['id'] == partyId, orElse: () => {});
    if (party.isEmpty) return;

    final double balance = party['balance'] ?? 0.0;
    if (balance == 0) return;

    await insertTransaction({
      'party_id': partyId,
      'date': DateTime.now().toIso8601String(),
      'details': 'Balance Nilled',
      'total_debit': balance < 0 ? balance.abs() : 0,
      'credit': balance > 0 ? balance : 0,
    });
  }

  Future<List<Map<String, dynamic>>> getPartiesWithBalance() async {
    final db = await instance.database;
    // Optimized single query to get all party details and balance
    final List<Map<String, dynamic>> results = await db.rawQuery('''
        SELECT 
          p.*, 
          MAX(t.date) as last_transaction_date,
          COALESCE(SUM(t.total_debit), 0) - COALESCE(SUM(t.credit), 0) as balance
        FROM parties p
        LEFT JOIN transactions t ON p.id = t.party_id
        GROUP BY p.id
        ORDER BY p.name ASC
    ''');
    return results;
  }
  
  Future<List<Map<String, dynamic>>> getTransactionsForParty(int partyId, {DateTime? startDate, DateTime? endDate}) async {
    final db = await instance.database;
    String whereClause;
    List<dynamic> whereArgs;

    if (startDate != null && endDate != null) {
      whereClause = 'party_id = ? AND date BETWEEN ? AND ?';
      whereArgs = [partyId, startDate.toIso8601String(), endDate.toIso8601String()];
    } else {
      whereClause = 'party_id = ?';
      whereArgs = [partyId];
    }

    return db.query(
      'transactions',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'substr(date, 1, 10) ASC, (CASE WHEN total_debit > 0 THEN 0 ELSE 1 END) ASC, date ASC, id ASC',
    );
  }
  Future<Map<String, dynamic>?> getTransactionById(int id) async {
    final db = await instance.database;
    final results = await db.query('transactions', where: 'id = ?', whereArgs: [id]);
    return results.isNotEmpty ? results.first : null;
  }
  Future<Map<String, dynamic>> getTransactionsWindow(int partyId, int targetTxId) async {
    final db = await instance.database;
    const orderBy = 'substr(date, 1, 10) ASC, (CASE WHEN total_debit > 0 THEN 0 ELSE 1 END) ASC, date ASC, id ASC';
    
    // 1. Get all IDs to find the exact ordinal position
    final List<Map<String, dynamic>> idMaps = await db.query(
      'transactions',
      columns: ['id'],
      where: 'party_id = ?',
      whereArgs: [partyId],
      orderBy: orderBy,
    );
    
    final ids = idMaps.map((m) => m['id'] as int).toList();
    final targetIndex = ids.indexOf(targetTxId);
    
    if (targetIndex == -1) return {'transactions': [], 'openingBalance': 0.0};
    
    final startIndex = (targetIndex - 25).clamp(0, ids.length - 1);
    final endIndex = (targetIndex + 25).clamp(0, ids.length - 1);
    
    debugPrint('GetTransactionsWindow: TargetIdx=$targetIndex, Start=$startIndex, End=$endIndex, Total=${ids.length}, ResultSize=${endIndex - startIndex + 1}');

    final windowIds = ids.sublist(startIndex, endIndex + 1);
    
    // 2. Fetch Opening Balance (Sum of all preceding transactions)
    // We fetch the target ordering criteria of the first item in the window
    final windowStartTx = await getTransactionById(windowIds.first);
    double openingBalance = 0.0;
    
    if (windowStartTx != null && startIndex > 0) {
       final dateStr = (windowStartTx['date'] as String).substring(0, 10);
       final typeSort = (windowStartTx['total_debit'] as num? ?? 0) > 0 ? 0 : 1;
       final fullDate = windowStartTx['date'] as String;
       final id = windowStartTx['id'] as int;

       final result = await db.rawQuery('''
         SELECT SUM(total_debit) as deb, SUM(credit) as cre 
         FROM transactions 
         WHERE party_id = ? 
         AND (
           substr(date, 1, 10) < ? 
           OR (substr(date, 1, 10) = ? AND (CASE WHEN total_debit > 0 THEN 0 ELSE 1 END) < ?)
           OR (substr(date, 1, 10) = ? AND (CASE WHEN total_debit > 0 THEN 0 ELSE 1 END) = ? AND date < ?)
           OR (substr(date, 1, 10) = ? AND (CASE WHEN total_debit > 0 THEN 0 ELSE 1 END) = ? AND date = ? AND id < ?)
         )
       ''', [partyId, dateStr, dateStr, typeSort, dateStr, typeSort, fullDate, dateStr, typeSort, fullDate, id]);
       
       if (result.isNotEmpty) {
          openingBalance = ((result.first['deb'] as num? ?? 0.0) - (result.first['cre'] as num? ?? 0.0)).toDouble();
       }
    }
    
    // 3. Fetch the actual rows
    final transactions = await db.query(
       'transactions',
       where: 'id IN (${windowIds.join(',')})',
       orderBy: orderBy,
    );
    
    return {
      'transactions': transactions,
      'openingBalance': openingBalance,
    };
  }

  Future<List<Map<String, dynamic>>> getTransactionsInRange(DateTime startDate, DateTime endDate) async {
    final db = await instance.database;
    final startStr = startDate.toIso8601String();
    final endStr = endDate.toIso8601String();

    return db.rawQuery('''
      SELECT t.*, p.name as party_name 
      FROM transactions t
      JOIN parties p ON t.party_id = p.id
      WHERE t.date BETWEEN ? AND ?
      ORDER BY t.date DESC
    ''', [startStr, endStr]);
  }

  // --- Pending Transactions Methods ---

  Future<List<Map<String, dynamic>>> getPendingTransactions() async {
    final db = await instance.database;
    // Join with parties to show names
    return db.rawQuery('''
      SELECT t.*, p.name as party_name 
      FROM transactions t
      JOIN parties p ON t.party_id = p.id
      WHERE t.is_pending = 1
      ORDER BY t.date DESC
    ''');
  }


  Future<int> flagTransactionAsPending(int transactionId, {List<String>? fields, int? color}) async {
    final db = await instance.database;
    final Map<String, dynamic> row = {
      'is_pending': 1,
    };
    if (fields != null) {
      row['highlighted_fields'] = fields.join(',');
    }
    if (color != null) {
      row['highlight_color'] = color;
    }
    return db.update(
      'transactions',
      row,
      where: 'id = ?',
      whereArgs: [transactionId],
    );
  }

  Future<void> resolvePendingTransaction(int transactionId, {List<String>? remainingFields}) async {
    final db = await instance.database;
    if (remainingFields == null || remainingFields.isEmpty) {
      await db.update(
        'transactions', 
        {
          'is_pending': 0,
          'highlighted_fields': null,
          'highlight_color': null,
        }, 
        where: 'id = ?', 
        whereArgs: [transactionId]
      );
      notifyTransactionsChanged();
    } else {
      await db.update(
        'transactions', 
        {
          'highlighted_fields': remainingFields.join(','),
        }, 
        where: 'id = ?', 
        whereArgs: [transactionId]
      );
      notifyTransactionsChanged();
    }
  }
  Future<Map<int, Map<String, double>>> getWeeklySummaryForParties(List<int> partyIds) async {
    final db = await instance.database;
    if (partyIds.isEmpty) return {};

    final endDate = DateTime.now();
    final startDate = endDate.subtract(const Duration(days: 6));
    
    final idList = partyIds.join(',');
    final results = await db.rawQuery('''
      SELECT 
        party_id, 
        date, 
        SUM(total_debit - credit) as net_amount 
      FROM transactions 
      WHERE party_id IN ($idList) 
        AND date >= ? 
        AND date <= ?
      GROUP BY party_id, date
    ''', [startDate.toIso8601String().split('T')[0], endDate.toIso8601String()]);

    final Map<int, Map<String, double>> summary = {};
    
    for (var row in results) {
      final partyId = row['party_id'] as int;
      final dateStr = (row['date'] as String).split('T')[0];
      final amount = (row['net_amount'] as num).toDouble();
      
      summary.putIfAbsent(partyId, () => {});
      summary[partyId]![dateStr] = amount;
    }
    
    return summary;
  }

  // --- Draft Persistence Methods ---

  Future<void> saveDraft(String id, Map<String, dynamic> data) async {
    final db = await instance.database;
    await db.insert(
      'drafts',
      {'id': id, 'data': jsonEncode(data)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getDraft(String id) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> results = await db.query(
      'drafts',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (results.isEmpty) return null;
    return jsonDecode(results.first['data'] as String) as Map<String, dynamic>;
  }

  Future<void> clearDraft(String id) async {
    final db = await instance.database;
    await db.delete('drafts', where: 'id = ?', whereArgs: [id]);
  }

  // --- Multi-Draft Excel Methods ---

  Future<List<Map<String, dynamic>>> getExcelDrafts() async {
    final db = await instance.database;
    return db.query('excel_drafts', orderBy: 'created_at DESC');
  }

  Future<int> saveExcelDraft({int? id, required String partyName, required String importDate, int? rowCount, required Map<String, dynamic> data}) async {
    final db = await instance.database;
    final row = {
      'party_name': partyName,
      'import_date': importDate,
      'row_count': rowCount,
      'data': jsonEncode(data),
      'created_at': DateTime.now().toIso8601String(),
    };

    if (id != null) {
      await db.update('excel_drafts', row, where: 'id = ?', whereArgs: [id]);
      return id;
    } else {
      return await db.insert('excel_drafts', row);
    }
  }

  Future<void> deleteExcelDraft(int id) async {
    final db = await instance.database;
    await db.delete('excel_drafts', where: 'id = ?', whereArgs: [id]);
  }

  // --- Party Notes Methods ---

  Future<void> savePartyNotes(int partyId, {String? excelData, String? wordData}) async {
    final db = await instance.database;
    final Map<String, dynamic> row = {
      'party_id': partyId,
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (excelData != null) row['excel_data'] = excelData;
    if (wordData != null) row['word_data'] = wordData;

    await db.insert(
      'party_notes',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getPartyNotes(int partyId) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> results = await db.query(
      'party_notes',
      where: 'party_id = ?',
      whereArgs: [partyId],
    );
    if (results.isEmpty) return null;
    return results.first;
  }
}
