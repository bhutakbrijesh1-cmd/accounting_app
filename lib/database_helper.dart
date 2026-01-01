import 'dart:async';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _database;
  static const int _dbVersion = 2; // Incremented DB version

  DatabaseHelper._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    String path = join(await getDatabasesPath(), 'accounting_app.db');
    return await openDatabase(
      path,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade, // Add the upgrade callback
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
        FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
      )
    ''');
    // Also create notifications table on creation
    await _createNotificationsTable(db);
  }

  // Handles database schema upgrades
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createNotificationsTable(db);
    }
  }

  Future<void> _createNotificationsTable(Database db) async {
     await db.execute('''
        CREATE TABLE notifications(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          party_name TEXT NOT NULL,
          message TEXT NOT NULL,
          date TEXT NOT NULL,
          is_read INTEGER DEFAULT 0
        )
      ''');
  }

  Future<void> addNotification(String partyName, String message) async {
    final db = await instance.database;
    await db.insert('notifications', {
      'party_name': partyName.toUpperCase(),
      'message': message,
      'date': DateTime.now().toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> getNotifications() async {
    final db = await instance.database;
    return await db.query('notifications', orderBy: 'date DESC');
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
  }

  Future<int> insertTransaction(Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.insert('transactions', _sanitizeMap(row));
  }

  Future<int> updateTransaction(int id, Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.update('transactions', _sanitizeMap(row), where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteTransaction(int id) async {
    final db = await instance.database;
    return await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updatePartyName(int partyId, String newName) async {
    final db = await instance.database;
    return await db.update(
      'parties',
      {'name': newName.toUpperCase()},
      where: 'id = ?',
      whereArgs: [partyId],
    );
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

  Future<int> createParty(String name) async {
    final db = await instance.database;
    return await db.insert('parties', {'name': name.toUpperCase()});
  }
  
  Future<int> findOrCreateParty(String name) async {
    final upperCaseName = name.toUpperCase();
    final existingPartyId = await findPartyByName(upperCaseName);
    if (existingPartyId != null) {
      return existingPartyId;
    } else {
      return await createParty(upperCaseName);
    }
  }

  Future<void> deleteParty(int partyId) async {
    final db = await instance.database;
    await db.delete('parties', where: 'id = ?', whereArgs: [partyId]);
  }

  Future<void> nillPartyBalance(int partyId) async {
    final balanceData = await getPartiesWithBalance();
    final party = balanceData.firstWhere((p) => p['id'] == partyId, orElse: () => {});
    if (party.isEmpty) return;

    double balance = party['balance'] ?? 0.0;
    if (balance == 0) return;

    await insertTransaction({
      'party_id': partyId,
      'date': DateTime.now().toIso8601String(),
      'details': 'Balance Nilled',
      'total_debit': balance < 0 ? balance.abs() : 0,
      'credit': balance > 0 ? balance : 0,
    });
  }

  Future<double> getPartyBalance(int partyId) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> transactions = await db.query('transactions',
        columns: ['total_debit', 'credit'],
        where: 'party_id = ?',
        whereArgs: [partyId]);
    double totalDebit = 0;
    double totalCredit = 0;
    for (var tx in transactions) {
      totalDebit += (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
      totalCredit += (tx['credit'] as num?)?.toDouble() ?? 0.0;
    }
    return totalDebit - totalCredit;
  }

  Future<List<Map<String, dynamic>>> getPartiesWithBalance() async {
    final db = await instance.database;
    final List<Map<String, dynamic>> parties = await db.rawQuery('''
        SELECT p.*, MAX(t.date) as last_transaction_date
        FROM parties p
        LEFT JOIN transactions t ON p.id = t.party_id
        GROUP BY p.id
    ''');

    final List<Map<String, dynamic>> partiesWithBalance = [];

    for (var party in parties) {
      final balance = await getPartyBalance(party['id']);
      var mutableParty = Map<String, dynamic>.from(party);
      mutableParty['balance'] = balance;
      partiesWithBalance.add(mutableParty);
    }
    return partiesWithBalance;
  }
  
  Future<List<Map<String, dynamic>>> getTransactionsForParty(int partyId, {DateTime? startDate, DateTime? endDate}) async {
    final db = await instance.database;
    String? whereClause;
    List<dynamic>? whereArgs;

    if (startDate != null && endDate != null) {
      whereClause = 'party_id = ? AND date BETWEEN ? AND ?';
      whereArgs = [partyId, startDate.toIso8601String(), endDate.toIso8601String()];
    } else {
      whereClause = 'party_id = ?';
      whereArgs = [partyId];
    }

    return await db.query(
      'transactions',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'date',
    );
  }
}
