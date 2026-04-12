import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/cloud_sync_service.dart';
import 'global_refresh_notifier.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._internal();
  static Database? _database;
  DatabaseHelper._internal();

  // Reactive Streams
  final _partiesController = StreamController<void>.broadcast();
  final _transactionsController = StreamController<void>.broadcast();
  final _binController = StreamController<void>.broadcast();
  final _messagesController = StreamController<void>.broadcast();

  Stream<void> get partiesStream => _partiesController.stream;
  Stream<void> get transactionsStream => _transactionsController.stream;
  Stream<void> get binStream => _binController.stream;
  Stream<void> get messagesStream => _messagesController.stream;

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
    yield await getBinEntries(type, limit: 1000000);
    await for (final _ in binStream) {
      yield await getBinEntries(type, limit: 1000000);
    }
  }

  Stream<List<Map<String, dynamic>>> getMessagesStream(int partyId) async* {
    yield await getMessagesForParty(partyId);
    await for (final _ in messagesStream) {
      yield await getMessagesForParty(partyId);
    }
  }

  Future<List<Map<String, dynamic>>> getMessagesForParty(int partyId) async {
    final db = await instance.database;
    return db.query(
      'messages',
      where: 'party_id = ?',
      whereArgs: [partyId],
      orderBy: 'timestamp DESC',
    );
  }

  // --- Integrity & Parity Engine Methods ---

  Future<Map<String, dynamic>> getIntegrityStats() async {
    final db = await instance.database;

    // 1. Transaction Stats
    final txRes = await db.rawQuery('''
      SELECT COUNT(*) as cnt, SUM(total_debit) as dr, SUM(credit) as cr 
      FROM transactions WHERE (is_deleted = 0 OR is_deleted IS NULL)
    ''');

    // 2. Party Stats
    final ptRes = await db.rawQuery('''
      SELECT COUNT(*) as cnt, MAX(updated_at) as ts 
      FROM parties WHERE (is_deleted = 0 OR is_deleted IS NULL)
    ''');

    // 3. Member Stats
    final mbRes = await db.rawQuery('''
      SELECT COUNT(*) as cnt, MAX(updated_at) as ts 
      FROM admin_members WHERE is_active = 1
    ''');

    return {
      'tx': {
        'cnt': txRes.first['cnt'] ?? 0,
        'dr': txRes.first['dr'] ?? 0.0,
        'cr': txRes.first['cr'] ?? 0.0,
      },
      'pt': {
        'cnt': ptRes.first['cnt'] ?? 0,
        'ts': ptRes.first['ts'] ?? '1970-01-01T00:00:00Z',
      },
      'mb': {
        'cnt': mbRes.first['cnt'] ?? 0,
        'ts': mbRes.first['ts'] ?? '1970-01-01T00:00:00Z',
      },
    };
  }

  Future<List<Map<String, dynamic>>> getTransactionParityList() async {
    final db = await instance.database;
    return db.query(
      'transactions',
      columns: ['app_sync_id as u', 'updated_at as t'],
      where: 'is_deleted = 0 OR is_deleted IS NULL',
    );
  }

  Future<List<Map<String, dynamic>>> getPartyParityList() async {
    final db = await database;
    final parties = await db.query(
      'parties',
      columns: [
        'server_id as u',
        'name',
        'mobile',
        'password',
        'updated_at as t',
      ],
      where: 'is_deleted = 0 OR is_deleted IS NULL',
    );

    return parties.map((p) {
      final String data =
          "${p['name'].toString().toUpperCase()}|${p['mobile'] ?? ''}|${p['password'] ?? ''}";
      final String hash = _generateMd5(data);
      return {'u': p['u'], 'h': hash, 't': p['t']};
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getMemberParityList() async {
    final db = await database;
    final members = await db.query(
      'admin_members',
      columns: ['id as u', 'role', 'password'],
      where: 'is_active = 1',
    );

    return members.map((m) {
      final String data =
          "${m['role'].toString().toUpperCase()}|${m['password'] ?? ''}";
      final String hash = _generateMd5(data);
      return {'u': m['u'], 'h': hash};
    }).toList();
  }

  String _generateMd5(String input) {
    return md5.convert(utf8.encode(input)).toString();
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
  void notifyMessagesChanged() => _messagesController.add(null);

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final String path = join(await getDatabasesPath(), 'accounting_app.db');
    return openDatabase(
      path,
      version: 42,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      singleInstance: true,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        await db.rawQuery('PRAGMA journal_mode = WAL');
        // Runtime column guard — runs on every app open, safe to ignore if exists
        for (final t in ['bin_entries', 'deleted_transactions_sync']) {
          try {
            await db.execute('ALTER TABLE $t ADD COLUMN deleted_by_name TEXT');
          } catch (_) {}
        }
        // 🛡️ UNIQUE index on app_sync_id — prevents duplicate TX at DB level
        try {
          await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_tx_app_sync_id_unique ON transactions(app_sync_id) WHERE app_sync_id IS NOT NULL',
          );
        } catch (_) {}
        // ⚡ SPEED index for Recycle Bin query (is_deleted + updated_at)
        try {
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_tx_deleted_at ON transactions(is_deleted, updated_at)',
          );
        } catch (_) {}
        // ⚡ SPEED index for party join in bin query
        try {
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_tx_party_id ON transactions(party_id)',
          );
        } catch (_) {}
      },
      onOpen: (db) async {
        // 🧹 DEDUP: Remove duplicate transactions (same app_sync_id), keep highest local id
        try {
          final result = await db.rawDelete('''
            DELETE FROM transactions
            WHERE id NOT IN (
              SELECT MAX(id) FROM transactions
              WHERE app_sync_id IS NOT NULL
              GROUP BY app_sync_id
            ) AND app_sync_id IS NOT NULL
          ''');
          if (result > 0) {
            debugPrint('🧹 [DEDUP] Removed $result duplicate transaction rows');
          }
        } catch (e) {
          debugPrint('⚠️ [DEDUP] Dedup failed: $e');
        }
      },
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE parties(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        mobile TEXT,
        email TEXT,
        password TEXT,
        server_id TEXT,
        sync_status TEXT DEFAULT 'SYNCED',
        is_deleted INTEGER DEFAULT 0,
        is_synced INTEGER DEFAULT 0,
        is_active INTEGER DEFAULT 1,
        app_sync_id TEXT UNIQUE,
        admin_id TEXT DEFAULT '',
        last_modified_by TEXT,
        metadata TEXT DEFAULT '{}',
        updated_at TEXT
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
        server_id TEXT,
        app_sync_id TEXT,
        sync_status TEXT DEFAULT 'SYNCED',
        is_deleted INTEGER DEFAULT 0,
        last_modified_by TEXT,
        updated_at TEXT,
        is_synced INTEGER DEFAULT 0,
        sort_order INTEGER DEFAULT 0,
        metadata TEXT DEFAULT '{}',
        admin_id TEXT DEFAULT '',
        deleted_by_name TEXT, -- Metadata for attribution
        voice_note_url TEXT,
        voice_note_duration INTEGER,
        FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE messages(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        party_id INTEGER NOT NULL,
        sender_type TEXT,
        message TEXT,
        message_type TEXT,
        timestamp TEXT,
        local_file_path TEXT, -- Device me kahan save hai (No need to download again)
        cloud_file_url TEXT,  -- Firebase storage ka link
        file_name TEXT,
        server_id TEXT UNIQUE, -- Isko UNIQUE banaya taaki duplicate na ho
        status INTEGER DEFAULT 0, -- 0: Pending, 1: Sent, 2: Delivered, 3: Read
        delivered_at TEXT, -- Time when delivered
        read_at TEXT, -- Time when read
        is_deleted INTEGER DEFAULT 0, -- 0: Visible, 1: Deleted
        reply_to_serverId TEXT, -- For replying to a message
        reply_to_message TEXT, -- For faster display of what we're replying to
        FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
      )
    ''');

    // Create Index for faster queries
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transactions_party_date ON transactions(party_id, date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_transactions_date ON transactions(date)',
    );
    await _createBinTable(db);
    await _createPaymentModesTable(db);
    await _createDraftsTable(db);
    await _createExcelDraftsTable(db);
    await _createPartyNotesTable(db);
    await _createSyncTombstonesTable(db);
    await _createDeletedTransactionsSyncTable(db);
    await _createAdminMembersTable(db);
    await _createAuditLogsTable(db); // V40 table — must be in onCreate too
  }

  Future<void> _createAuditLogsTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS audit_logs(
          id TEXT PRIMARY KEY,
          table_name TEXT,
          record_id TEXT,
          action TEXT,
          changed_data TEXT,
          modified_by TEXT,
          timestamp TEXT,
          sync_status TEXT DEFAULT 'PENDING'
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createAdminMembersTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS admin_members(
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          mobile TEXT,
          email TEXT,
          role TEXT,
          password TEXT,
          local_pin TEXT DEFAULT '',
          is_active INTEGER DEFAULT 1,
          updated_at TEXT
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createDeletedTransactionsSyncTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS deleted_transactions_sync(
          id TEXT PRIMARY KEY,
          party_id INTEGER,
          data TEXT,
          deleted_at TEXT,
          deleted_by_name TEXT
        )
      ''');
    } catch (_) {}
  }

  Future<void> _createSyncTombstonesTable(Database db) async {
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS sync_tombstones(
          id TEXT PRIMARY KEY,
          deleted_record_id TEXT,
          table_name TEXT,
          deleted_at TEXT
        )
      ''');
    } catch (_) {}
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
      {'name': 'CHEQUE', 'logo_path': 'assets/payment_logos/cheque.png'},
      {
        'name': 'BANK TRANSFER',
        'logo_path': 'assets/payment_logos/bank_transfer.png',
      },
    ];
    for (var m in defaults) {
      await db.insert('payment_modes', {
        'name': m['name'],
        'logo_path': m['logoPath'],
      });
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createBinTable(db);
    }
    if (oldVersion < 3) {
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN is_pending INTEGER DEFAULT 0',
        );
      } catch (e) {
        // Ignore if already exists (safe migration)
      }
    }
    if (oldVersion < 32) {
      await _createAdminMembersTable(db);
    }
    if (oldVersion < 4) {
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN highlighted_fields TEXT',
        );
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN highlight_color INTEGER',
        );
      } catch (e) {
        // Safe
      }
    }
    if (oldVersion < 17) {
      try {
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_transactions_party_date ON transactions(party_id, date)',
        );
      } catch (e) {
        // Index might already exist
      }
    }
    if (oldVersion < 5) {
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN highlight_color INTEGER',
        );
      } catch (e) {
        // Ignore
      }
    }
    if (oldVersion < 6) {
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN cell_colors TEXT',
        );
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
        {
          'name': 'AMAZON PAY',
          'logo_path': 'assets/payment_logos/amazonpay.png',
        },
        {'name': 'UPI', 'logo_path': 'assets/payment_logos/upi.png'},
        {'name': 'CASH', 'logo_path': 'assets/payment_logos/cash.png'},
        {'name': 'CHEQUE', 'logo_path': 'assets/payment_logos/cheque.png'},
        {
          'name': 'BANK TRANSFER',
          'logo_path': 'assets/payment_logos/bank_transfer.png',
        },
      ];
      for (var m in defaults) {
        try {
          await db.insert('payment_modes', m);
        } catch (e) {
          // Update logo path if name exists
          await db.update(
            'payment_modes',
            {'logo_path': m['logo_path']},
            where: 'name = ?',
            whereArgs: [m['name']],
          );
        }
      }
    }
    if (oldVersion < 12) {
      try {
        await db.execute(
          'ALTER TABLE excel_drafts ADD COLUMN row_count INTEGER',
        );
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
        'cell_color INTEGER',
      ];

      for (final col in columnsToAdd) {
        try {
          await db.execute('ALTER TABLE transactions ADD COLUMN $col');
        } catch (e) {
          // Normal if column already exists
        }
      }

      try {
        await _createDraftsTable(db);
      } catch (_) {}
      try {
        await _createExcelDraftsTable(db);
      } catch (_) {}
    }
    if (oldVersion < 16) {
      try {
        await _createPartyNotesTable(db);
      } catch (_) {}
    }
    if (oldVersion < 19) {
      try {
        await db.execute('ALTER TABLE parties ADD COLUMN server_id TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE parties ADD COLUMN password TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE transactions ADD COLUMN server_id TEXT');
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN is_synced INTEGER DEFAULT 0',
        );
      } catch (_) {}
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS messages(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            party_id INTEGER NOT NULL,
            sender_type TEXT,
            message TEXT,
            message_type TEXT,
            timestamp TEXT,
            local_file_path TEXT,
            cloud_file_url TEXT,
            file_name TEXT,
            server_id TEXT UNIQUE,
            status INTEGER DEFAULT 0,
            FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
          )
        ''');
      } catch (_) {}
    }
    if (oldVersion < 20) {
      try {
        await db.execute('DROP TABLE IF EXISTS messages');
      } catch (_) {}
      try {
        await db.execute('''
          CREATE TABLE messages(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            party_id INTEGER NOT NULL,
            sender_type TEXT,
            message TEXT,
            message_type TEXT,
            timestamp TEXT,
            local_file_path TEXT,
            cloud_file_url TEXT,
            file_name TEXT,
            server_id TEXT UNIQUE,
            status INTEGER DEFAULT 0,
            FOREIGN KEY (party_id) REFERENCES parties (id) ON DELETE CASCADE
          )
        ''');
      } catch (_) {}
    }
    if (oldVersion < 21) {
      try {
        await db.execute('ALTER TABLE messages ADD COLUMN delivered_at TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE messages ADD COLUMN read_at TEXT');
      } catch (_) {}
    }
    if (oldVersion < 22) {
      try {
        await db.execute(
          'ALTER TABLE messages ADD COLUMN is_deleted INTEGER DEFAULT 0',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE messages ADD COLUMN reply_to_serverId TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE messages ADD COLUMN reply_to_message TEXT',
        );
      } catch (_) {}
    }
    if (oldVersion < 23) {
      try {
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_transactions_date ON transactions(date)',
        );
      } catch (_) {}
    }
    if (oldVersion < 26) {
      debugPrint('🔧 [DB] Running catch-all migration for v26...');
      final List<String> txCols = [
        'is_synced INTEGER DEFAULT 0',
        'server_id TEXT',
        'app_sync_id TEXT',
        'sync_status TEXT DEFAULT \'PENDING\'',
        'sort_order INTEGER DEFAULT 0',
        'is_pending INTEGER DEFAULT 0',
        'highlighted_fields TEXT',
        'highlight_color INTEGER',
        'cell_colors TEXT',
        'updated_at TEXT',
      ];
      for (final col in txCols) {
        try {
          await db.execute('ALTER TABLE transactions ADD COLUMN $col');
        } catch (_) {}
      }

      final List<String> partyCols = [
        'server_id TEXT',
        'password TEXT',
        'mobile TEXT',
        'email TEXT',
        'is_active INTEGER DEFAULT 1',
        'is_synced INTEGER DEFAULT 0',
        'sync_status TEXT DEFAULT \'PENDING\'',
        'updated_at TEXT',
      ];
      for (final col in partyCols) {
        try {
          await db.execute('ALTER TABLE parties ADD COLUMN $col');
        } catch (_) {}
      }

      // Check final schema for debugging
      final info = await db.rawQuery('PRAGMA table_info(transactions)');
      debugPrint('🔍 [DB] TX Schema: ${info.map((c) => c['name']).join(", ")}');
    }
    if (oldVersion < 28) {
      debugPrint('🔧 [DB] DEFINITIVE Sync Fix (V28)...');
      final List<String> txCols28 = [
        'app_sync_id TEXT',
        'sync_status TEXT DEFAULT \'SYNCED\'',
        'is_deleted INTEGER DEFAULT 0',
        'updated_at TEXT',
        'is_synced INTEGER DEFAULT 0',
      ];
      for (var col in txCols28) {
        try {
          await db.execute('ALTER TABLE transactions ADD COLUMN $col');
        } catch (_) {}
      }
      final List<String> pCols28 = [
        'sync_status TEXT DEFAULT \'SYNCED\'',
        'is_deleted INTEGER DEFAULT 0',
        'is_synced INTEGER DEFAULT 0',
        'app_sync_id TEXT',
      ];
      for (var col in pCols28) {
        try {
          await db.execute('ALTER TABLE parties ADD COLUMN $col');
        } catch (_) {}
      }
    }
    if (oldVersion < 29) {
      debugPrint(
        '🔧 [DB] DEFINITIVE Sync Fix (V29) - Adding missing column/table...',
      );
      try {
        await db.execute('ALTER TABLE parties ADD COLUMN updated_at TEXT');
      } catch (_) {}
      await _createSyncTombstonesTable(db);
    }
    if (oldVersion < 30) {
      debugPrint(
        '🔧 [DB] DEFINITIVE Sync Fix (V30) - Adding missing is_active column...',
      );
      try {
        await db.execute(
          'ALTER TABLE parties ADD COLUMN is_active INTEGER DEFAULT 1',
        );
      } catch (_) {}
    }
    if (oldVersion < 31) {
      debugPrint(
        '🔧 [DB] DEFINITIVE Sync Fix (V31) - Adding deleted_transactions_sync table...',
      );
      await _createDeletedTransactionsSyncTable(db);
    }
    if (oldVersion < 33) {
      debugPrint(
        '🔧 [DB] Foundation Tables Update (V33) - WAL mode, admin_id, and metadata support...',
      );
      try {
        await db.execute(
          'ALTER TABLE parties ADD COLUMN admin_id TEXT DEFAULT \'\'',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE parties ADD COLUMN metadata TEXT DEFAULT \'{}\'',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN metadata TEXT DEFAULT \'{}\'',
        );
      } catch (_) {}
    }
    if (oldVersion < 34) {
      debugPrint(
        '🔧 [DB] App Lock Security (V34) - Adding local_pin to admin_members...',
      );
      try {
        await db.execute(
          'ALTER TABLE admin_members ADD COLUMN local_pin TEXT DEFAULT \'\'',
        );
      } catch (_) {}
    }
    if (oldVersion < 36) {
      debugPrint(
        '🔧 [DB] Deletion Metadata Update (V36) - Adding deleted_by_name support...',
      );
      try {
        await db.execute('ALTER TABLE bin_entries ADD COLUMN party_name TEXT');
      } catch (_) {} // Existing check
      try {
        await db.execute(
          'ALTER TABLE bin_entries ADD COLUMN deleted_by_name TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE deleted_transactions_sync ADD COLUMN deleted_by_name TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN deleted_by_name TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN deleted_by_name TEXT',
        );
      } catch (_) {}
    }
    if (oldVersion < 38) {
      debugPrint('🔧 [DB] Force-Adding deleted_by_name to all tables (V38)...');
      final tables = [
        'transactions',
        'bin_entries',
        'deleted_transactions_sync',
      ];
      for (final table in tables) {
        try {
          await db.execute(
            'ALTER TABLE $table ADD COLUMN deleted_by_name TEXT',
          );
          debugPrint('✅ [DB] Added deleted_by_name to $table');
        } catch (e) {
          debugPrint('ℹ️ [DB] Column might already exist in $table: $e');
        }
      }
    }
    if (oldVersion < 39) {
      debugPrint(
        '🔧 [DB] V39 - Guaranteed deleted_by_name fix for all bin tables...',
      );
      for (final table in ['bin_entries', 'deleted_transactions_sync']) {
        try {
          await db.execute(
            'ALTER TABLE $table ADD COLUMN deleted_by_name TEXT',
          );
          debugPrint('✅ [DB] V39: deleted_by_name added to $table');
        } catch (e) {
          debugPrint('ℹ️ [DB] V39: Column already exists in $table (ok)');
        }
      }
    }
    if (oldVersion < 40) {
      debugPrint('🔧 [DB] V40 - The Great Architecture Overhaul (Block 1)...');
      await _createAuditLogsTable(db); // Safe CREATE IF NOT EXISTS
      try {
        await db.execute(
          'ALTER TABLE parties ADD COLUMN last_modified_by TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN last_modified_by TEXT',
        );
      } catch (_) {}
    }
    if (oldVersion < 41) {
      debugPrint(
        '🔧 [DB] V41 - Creating audit_logs table on existing devices...',
      );
      await _createAuditLogsTable(db);
    }
    if (oldVersion < 42) {
      debugPrint('🔧 [DB] V42 - Adding voice_note columns...');
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN voice_note_url TEXT',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN voice_note_duration INTEGER',
        );
      } catch (_) {}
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
        deleted_by_name TEXT,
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

  Future<void> cleanOldBinEntries() async {
    final db = await instance.database;
    final thirtyDaysAgo = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    await db.delete(
      'parties',
      where: 'is_deleted = 1 AND updated_at < ?',
      whereArgs: [thirtyDaysAgo],
    );
    await db.delete(
      'transactions',
      where: 'is_deleted = 1 AND updated_at < ?',
      whereArgs: [thirtyDaysAgo],
    );
  }

  Future<void> restoreTransactionsBatch(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await database;

    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final id in ids) {
        batch.update(
          'transactions',
          {
            'is_deleted': 0,
            'sync_status': 'PENDING_UPDATE',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'id = ? AND is_deleted = 1',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });

    notifyTransactionsChanged();
    notifyPartiesChanged();
    notifyBinChanged();
    CloudSyncService.uploadUnsyncedFast();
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

  Future<void> insertBatchTransactions(
    List<Map<String, dynamic>> transactions,
  ) async {
    final db = await instance.database;

    // ATOMIC BATCH TRANSACTION
    await db.transaction((txn) async {
      final batch = txn.batch();
      final int baseSortOrder = DateTime.now().millisecondsSinceEpoch;

      for (int i = 0; i < transactions.length; i++) {
        final tx = transactions[i];
        final sanitized = _sanitizeMap(tx);
        sanitized.remove('id');
        sanitized.remove('created_at');
        sanitized.remove('cloud_id');

        // RULE 3 & 4: UUID STAMPING & SYNC QUEUE FLAG
        sanitized['app_sync_id'] ??= const Uuid().v4();
        sanitized['sync_status'] = 'PENDING_INSERT';
        sanitized['is_synced'] = 0; // Explicitly mark for sync

        // ✅ VERY IMPORTANT: Preserve Excel sequence/order
        if (sanitized['sort_order'] == null || sanitized['sort_order'] == 0) {
          sanitized['sort_order'] = baseSortOrder + i;
        }

        batch.insert(
          'transactions',
          sanitized,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });

    notifyTransactionsChanged();
    notifyPartiesChanged();

    // Automatically push imported data to cloud
    CloudSyncService.uploadUnsynced();
  }

  /// Alias for insertBatchTransactions — called from data_transfer_page.dart
  Future<void> bulkInsertTransactions(
    List<Map<String, dynamic>> transactions,
  ) => insertBatchTransactions(transactions);

  Future<int> insertTransaction(
    Map<String, dynamic> row, {
    bool notify = true,
    Transaction? txn,
  }) async {
    final db = txn ?? await instance.database;
    final sanitized = _sanitizeMap(row);

    final bool isFromCloud = sanitized['sync_status'] == 'SYNCED';

    if (!isFromCloud) {
      // New local transaction: assign UUID and mark for upload
      sanitized['app_sync_id'] ??= const Uuid().v4();
      sanitized['sync_status'] = 'PENDING_INSERT';
      sanitized['is_synced'] = 0;
      sanitized['updated_at'] ??= DateTime.now().toUtc().toIso8601String();
      if (sanitized['sort_order'] == null || sanitized['sort_order'] == 0) {
        sanitized['sort_order'] = DateTime.now().millisecondsSinceEpoch;
      }
    } else {
      sanitized['is_synced'] = 1;
    }

    // 🛡️ TOMBSTONE SHIELD: Prevent re-insertion of deleted records
    final String? sId = sanitized['server_id']?.toString();
    final String? aId = sanitized['app_sync_id']?.toString();

    if (sId != null || aId != null) {
      final dbQuery = txn ?? await instance.database;

      final bool incomingIsAlive =
          sanitized['is_deleted'] == 0 ||
          sanitized['is_deleted'] == false ||
          sanitized['is_deleted'] == null ||
          sanitized['is_deleted'] == 'false';

      if (isFromCloud && incomingIsAlive) {
        // 🔥 CLOUD SAYS ALIVE -> DESTROY STALE LOCAL TOMBSTONES
        await dbQuery.delete(
          'sync_tombstones',
          where: 'deleted_record_id = ? OR deleted_record_id = ?',
          whereArgs: [sId ?? 'NONE', aId ?? 'NONE'],
        );
        await dbQuery.delete(
          'deleted_transactions_sync',
          where: 'id = ? OR id = ?',
          whereArgs: [sId ?? 'NONE', aId ?? 'NONE'],
        );
      } else {
        final tombstones = await dbQuery.query(
          'sync_tombstones',
          where: 'deleted_record_id = ? OR deleted_record_id = ?',
          whereArgs: [sId ?? 'NONE', aId ?? 'NONE'],
        );

        if (tombstones.isNotEmpty) {
          debugPrint(
            '🛡️ [SHIELD] Blocking re-insertion of deleted record: ${sId ?? aId}',
          );
          return 0; // Abort insertion
        }
      }
    }

    // 🛡️ GUARD 2A: server_id se check karo
    if (sanitized['server_id'] != null) {
      final existing = await db.rawQuery(
        'SELECT id, is_deleted, sync_status FROM transactions WHERE server_id = ? LIMIT 1',
        [sanitized['server_id'].toString()],
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final bool existingIsDeleted = existing.first['is_deleted'] == 1;
        final String existingSyncStatus =
            existing.first['sync_status'] as String? ?? 'SYNCED';
        final bool incomingIsAlive =
            sanitized['is_deleted'] == 0 ||
            sanitized['is_deleted'] == false ||
            sanitized['is_deleted'] == null;
        debugPrint(
          '🛡️ [GUARD-2A] server_id match → update existing #$existingId',
        );

        // 🛡️ PREVENT DATA LOSS: Never overwrite local un-synced changes with older cloud data
        // 🚨 EXCEPTION: If the cloud signal is a DELETE (is_deleted: true), we MUST accept it
        // because deletion is a terminal state that should propagate.
        final bool incomingIsDeleted =
            sanitized['is_deleted'] == true || sanitized['is_deleted'] == 1;

        if (isFromCloud &&
            !incomingIsDeleted &&
            (existingSyncStatus == 'PENDING_UPDATE' ||
                existingSyncStatus == 'PENDING_DELETE' ||
                existingSyncStatus == 'PENDING_INSERT' ||
                existingSyncStatus == 'PENDING_HARD_DELETE')) {
          debugPrint(
            '🛡️ [GUARD-2A] Keeping local pending change for $existingId, discarding incoming cloud row.',
          );
          return existingId;
        }

        if (isFromCloud || (incomingIsAlive && existingIsDeleted)) {
          return updateTransaction(existingId, sanitized, txn: txn, notify: notify);
        }
        return existingId;
      }
    }

    // 🛡️ GUARD 2B: app_sync_id se check karo
    if (sanitized['app_sync_id'] != null) {
      final existing = await db.rawQuery(
        'SELECT id, is_deleted, sync_status FROM transactions WHERE app_sync_id = ? LIMIT 1',
        [sanitized['app_sync_id'].toString()],
      );
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as int;
        final bool existingIsDeleted = existing.first['is_deleted'] == 1;
        final String existingSyncStatus =
            existing.first['sync_status'] as String? ?? 'SYNCED';
        final bool incomingIsAlive =
            sanitized['is_deleted'] == 0 ||
            sanitized['is_deleted'] == false ||
            sanitized['is_deleted'] == null;
        debugPrint(
          '🛡️ [GUARD-2B] app_sync_id match → update existing #$existingId',
        );

        // 🛡️ PREVENT DATA LOSS: Never overwrite local un-synced changes
        if (isFromCloud &&
            (existingSyncStatus == 'PENDING_UPDATE' ||
                existingSyncStatus == 'PENDING_DELETE' ||
                existingSyncStatus == 'PENDING_INSERT' ||
                existingSyncStatus == 'PENDING_HARD_DELETE')) {
          debugPrint(
            '🛡️ [GUARD-2B] Keeping local pending change for $existingId, discarding incoming cloud row.',
          );
          return existingId;
        }

        if (isFromCloud || (incomingIsAlive && existingIsDeleted)) {
          return updateTransaction(existingId, sanitized, txn: txn, notify: notify);
        }
        return existingId;
      }
    }

    // 🛡️ Always remove 'id' from the map being inserted.
    final mapToSave = Map<String, dynamic>.from(sanitized);
    mapToSave.remove('id');
    mapToSave.remove('created_at');
    mapToSave.remove('cloud_id');

    try {
      final id = await db.insert(
        'transactions',
        mapToSave,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (notify) {
        notifyTransactionsChanged();
        notifyPartiesChanged();
      }
      if (!isFromCloud) {
        CloudSyncService.uploadUnsyncedFast(); // ⚡ Fast path: skip tombstone pull
      }
      return id;
    } catch (e) {
      debugPrint('🚨 [DB_INSERT_ERR] Table: transactions, Error: $e');
      rethrow;
    }
  }

  Future<int> updateTransaction(
    int id,
    Map<String, dynamic> row, {
    Transaction? txn,
    bool notify = true,
  }) async {
    final db = txn ?? await instance.database;
    final sanitized = _sanitizeMap(row);

    final bool isFromCloud = sanitized['sync_status'] == 'SYNCED';
    if (!isFromCloud) {
      sanitized['sync_status'] = 'PENDING_UPDATE';
      sanitized['is_synced'] = 0;
      sanitized['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }

    // 🛡️ CRITICAL FIX: Always remove 'id' from the map being updated.
    final mapToSave = Map<String, dynamic>.from(sanitized);
    mapToSave.remove('id');
    mapToSave.remove('created_at');
    mapToSave.remove('cloud_id');

    final res = await db.update(
      'transactions',
      mapToSave,
      where: 'id = ?',
      whereArgs: [id],
    );

    if (!isFromCloud) {
      CloudSyncService.uploadUnsyncedFast(); // ⚡ Fast path: skip tombstone pull
    }

    if (notify) {
      notifyTransactionsChanged();
      notifyPartiesChanged();
    }
    return res;
  }

  Future<int> deleteTransaction(int id, {Transaction? txn}) async {
    final db = txn ?? await instance.database;
    // Capture full TX data BEFORE deletion
    final tx = await getTransactionById(id, txn: txn);
    if (tx != null) {
      final prefs = await SharedPreferences.getInstance();
      final userName =
          prefs.getString('logged_in_user_name') ??
          prefs.getString('logged_in_user') ??
          'Unknown User';

      // 1. Mark as PENDING_UPDATE locally instead of HARD DELETE
      final Map<String, dynamic> updateRow = {
        'is_deleted': 1,
        'sync_status': 'PENDING_UPDATE',
        'last_modified_by': userName,
        'deleted_by_name': userName,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      final res = await db.update(
        'transactions',
        updateRow,
        where: 'id = ?',
        whereArgs: [id],
      );

      // 2. Audit log
      try {
        await db.insert('audit_logs', {
          'id': const Uuid().v4(),
          'table_name': 'transactions',
          'record_id': id.toString(),
          'action': 'DELETE',
          'changed_data': jsonEncode(tx),
          'modified_by': userName,
          'timestamp': updateRow['updated_at'],
          'sync_status': 'PENDING',
        });
      } catch (e) {
        debugPrint('Audit Log Error: $e');
      }

      notifyTransactionsChanged();
      notifyPartiesChanged();
      notifyBinChanged(); // 🗑️ Mirror: deleted TX instantly appears in Recycle Bin on THIS device too
      GlobalRefreshNotifier.instance.notifyRefresh(); // ✅ Instantly update UI

      // 3. Trigger immediate cloud push attempt
      CloudSyncService.uploadUnsyncedFast();

      return res;
    }
    return 0;
  }

  Future<void> hardDeleteByLocalId(String table, int localId) async {
    final db = await database;
    await db.delete(table, where: 'id = ?', whereArgs: [localId]);
    notifyTransactionsChanged();
    notifyPartiesChanged();
  }

  Future<int> updateTransactionServerId(int localId, String serverId) async {
    final db = await instance.database;
    return db.update(
      'transactions',
      {'server_id': serverId},
      where: 'id = ?',
      whereArgs: [localId],
    );
  }

  Future<void> bulkMarkSyncedByLocalIds(
    String table,
    List<int> localIds,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in localIds) {
        batch.update(
          table,
          {'sync_status': 'SYNCED'},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> bulkMarkPendingInsertByServerIds(
    String table,
    List<String> serverIds,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var sId in serverIds) {
        batch.update(
          table,
          {'sync_status': 'PENDING_INSERT'},
          where: 'server_id = ? OR app_sync_id = ?',
          whereArgs: [sId, sId],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> bulkHardDeleteByLocalIds(
    String table,
    List<int> localIds,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in localIds) {
        batch.delete(table, where: 'id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> bulkUpdateTransactionsServerIds(
    List<Map<String, dynamic>> metaList,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var meta in metaList) {
        batch.update(
          'transactions',
          {'server_id': meta['uuid'], 'sync_status': 'SYNCED'},
          where: 'id = ?',
          whereArgs: [meta['local_id']],
        );
      }
      await batch.commit(noResult: true);
    });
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

  Future<int> updatePaymentMode(
    int id,
    String newName, {
    String? logoPath,
  }) async {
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
    try {
      await CloudSyncService.updatePartyInCloud(partyId, name: newName);
    } catch (e) {
      debugPrint('Cloud Sync Error during rename: $e');
    }
    return res;
  }

  Future<int> updatePartyPassword(int partyId, String newPassword) async {
    final db = await instance.database;
    final res = await db.update(
      'parties',
      {'password': newPassword},
      where: 'id = ?',
      whereArgs: [partyId],
    );
    notifyPartiesChanged();
    try {
      await CloudSyncService.updatePartyInCloud(partyId, password: newPassword);
    } catch (e) {
      debugPrint('Cloud Sync Error during password update: $e');
    }
    return res;
  }

  Future<int> updatePartyServerId(int partyId, String serverId) async {
    final db = await instance.database;
    final res = await db.update(
      'parties',
      {'server_id': serverId},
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
      where: 'name LIKE ? AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: ['${query.toUpperCase()}%'],
      limit: 5,
    );
    return List.generate(maps.length, (i) => maps[i]['name'] as String);
  }

  Future<int?> findPartyByName(
    String name, {
    bool includeDeleted = false,
  }) async {
    final db = await instance.database;
    final whereClause = includeDeleted
        ? 'name = ?'
        : 'name = ? AND (is_deleted = 0 OR is_deleted IS NULL)';
    final List<Map<String, dynamic>> maps = await db.query(
      'parties',
      columns: ['id'],
      where: whereClause,
      whereArgs: [name.toUpperCase()],
      limit: 1,
    );
    if (maps.isNotEmpty) return maps.first['id'] as int?;
    return null;
  }

  Future<Map<String, int>> getPartiesMap() async {
    final db = await instance.database;
    final List<Map<String, dynamic>> maps = await db.query(
      'parties',
      columns: ['id', 'name'],
      where: 'is_deleted = 0 OR is_deleted IS NULL',
    );
    final Map<String, int> result = {};
    for (var m in maps) {
      if (m['name'] != null) {
        result[m['name'].toString().toUpperCase()] = m['id'] as int;
      }
    }
    return result;
  }

  Future<int> createParty(
    String name, {
    String? password,
    String? serverId,
  }) async {
    final db = await instance.database;
    final id = await db.insert('parties', {
      'name': name.toUpperCase(),
      'password': password,
      'server_id': serverId,
    });
    notifyPartiesChanged();

    // Proactive sync for new party
    if (serverId == null) {
      CloudSyncService.updatePartyInCloud(id, name: name, password: password);
    }

    return id;
  }

  Future<int> findOrCreateParty(String name) async {
    final upperCaseName = name.toUpperCase();
    final existingPartyId = await findPartyByName(
      upperCaseName,
      includeDeleted: true,
    );
    if (existingPartyId != null) {
      final db = await instance.database;
      await db.update(
        'parties',
        {'is_deleted': 0},
        where: 'id = ?',
        whereArgs: [existingPartyId],
      );
      notifyPartiesChanged();
      return existingPartyId;
    } else {
      return createParty(upperCaseName);
    }
  }

  Future<bool> hasBinTransactions(String partyName) async {
    final db = await instance.database;
    final pId = await findPartyByName(partyName);
    if (pId == null) return false;
    final res = await db.query(
      'transactions',
      where: 'party_id = ? AND is_deleted = 1',
      whereArgs: [pId],
      limit: 1,
    );
    return res.isNotEmpty;
  }

  Future<void> deleteParty(int partyId) async {
    final db = await instance.database;
    final parties = await db.query(
      'parties',
      where: 'id = ?',
      whereArgs: [partyId],
    );
    if (parties.isEmpty) return;

    final party = parties.first;
    final prefs = await SharedPreferences.getInstance();
    final userName =
        prefs.getString('logged_in_user_name') ??
        prefs.getString('logged_in_user') ??
        'Unknown User';

    // 1. Soft Delete Party AND its Transactions
    final Map<String, dynamic> updateRow = {
      'is_deleted': 1,
      'sync_status': 'PENDING_UPDATE',
      'last_modified_by': userName,
      'deleted_by_name': userName,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    await db.update(
      'transactions',
      updateRow,
      where: 'party_id = ?',
      whereArgs: [partyId],
    );
    await db.update(
      'parties',
      updateRow,
      where: 'id = ?',
      whereArgs: [partyId],
    );

    // 2. Audit log
    try {
      await db.insert('audit_logs', {
        'id': const Uuid().v4(),
        'table_name': 'parties',
        'record_id': partyId.toString(),
        'action': 'DELETE',
        'changed_data': jsonEncode(party),
        'modified_by': userName,
        'timestamp': updateRow['updated_at'],
        'sync_status': 'PENDING',
      });
    } catch (_) {}

    notifyPartiesChanged();
    notifyTransactionsChanged();
    notifyBinChanged();
    CloudSyncService.uploadUnsyncedFast();
  }

  Future<void> nillPartyBalance(int partyId) async {
    final balanceData = await getPartiesWithBalance();
    final party = balanceData.firstWhere(
      (p) => p['id'] == partyId,
      orElse: () => {},
    );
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
        LEFT JOIN transactions t ON p.id = t.party_id AND (t.is_deleted = 0 OR t.is_deleted IS NULL)
        WHERE (p.is_deleted = 0 OR p.is_deleted IS NULL)
        GROUP BY p.id
        ORDER BY p.name ASC
    ''');
    return results;
  }

  Future<List<Map<String, dynamic>>> getTransactionsForParty(
    int partyId, {
    DateTime? startDate,
    DateTime? endDate,
    int? limit,
    int? offset,
  }) async {
    final db = await instance.database;
    String whereClause;
    List<dynamic> whereArgs;

    if (startDate != null && endDate != null) {
      whereClause =
          '(is_deleted = 0 OR is_deleted IS NULL) AND party_id = ? AND date BETWEEN ? AND ?';
      whereArgs = [
        partyId,
        startDate.toIso8601String(),
        endDate.toIso8601String(),
      ];
    } else {
      whereClause = '(is_deleted = 0 OR is_deleted IS NULL) AND party_id = ?';
      whereArgs = [partyId];
    }
    return db.query(
      'transactions',
      columns: [
        'id',
        'party_id',
        'date',
        'details',
        'ctns',
        'amount',
        'rate',
        'cbm_kg',
        'cbm_rate',
        't_rate',
        'invoice_no',
        'gst',
        'other_expenses',
        'total_debit',
        'credit',
        'is_pending',
        'highlighted_fields',
        'highlight_color',
        'cell_colors',
        'cell_color',
        'server_id',
        'app_sync_id',
        'sync_status',
        'is_deleted',
        'last_modified_by',
        'updated_at',
        'is_synced',
        'sort_order',
        'metadata',
        'admin_id',
      ],
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'date ASC, sort_order ASC, server_id ASC, id ASC',
      limit: limit,
      offset: offset,
    );
  }

  Future<Map<String, dynamic>?> getTransactionById(
    int id, {
    Transaction? txn,
  }) async {
    final db = txn ?? await instance.database;
    final results = await db.query(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
    );
    return results.isNotEmpty ? results.first : null;
  }

  Future<Map<String, dynamic>> getTransactionsWindow(
    int partyId,
    int targetTxId,
  ) async {
    final db = await instance.database;

    // 1. Fetch lightweight rows to drastically limit method-channel serialization lag
    final List<Map<String, dynamic>> allLightRows = await db.rawQuery(
      '''
       SELECT id, date, total_debit, credit, sort_order FROM transactions WHERE party_id = ? AND (is_deleted = 0 OR is_deleted IS NULL)
    ''',
      [partyId],
    );

    // 2. Replicate the complex chronological sort in hardware-accelerated Dart
    final sortedRows = List<Map<String, dynamic>>.from(allLightRows);
    sortedRows.sort((a, b) {
      final dateA = a['date'] as String? ?? '';
      final dateB = b['date'] as String? ?? '';

      String sDate(String d) {
        if (d.isEmpty) return d;
        try {
          final dashParts = d.split('-');
          if (dashParts.length >= 3) {
            if (dashParts[0].length == 4) {
              return "${dashParts[0]}${dashParts[1].padLeft(2, '0')}${dashParts[2].substring(0, 2).padLeft(2, '0')}";
            } else {
              final year = dashParts[2].length > 4
                  ? dashParts[2].substring(0, 4)
                  : dashParts[2];
              return "$year${dashParts[1].padLeft(2, '0')}${dashParts[0].padLeft(2, '0')}";
            }
          }
          final slashParts = d.split('/');
          if (slashParts.length >= 3) {
            final year = slashParts[2].length > 4
                ? slashParts[2].substring(0, 4)
                : slashParts[2];
            return "$year${slashParts[1].padLeft(2, '0')}${slashParts[0].padLeft(2, '0')}";
          }
        } catch (_) {}
        return d;
      }

      int cmp = sDate(dateA).compareTo(sDate(dateB));
      if (cmp != 0) return cmp;

      final creditA = (a['credit'] as num?)?.toDouble() ?? 0.0;
      final creditB = (b['credit'] as num?)?.toDouble() ?? 0.0;
      final typeA = creditA > 0 ? 1 : 0;
      final typeB = creditB > 0 ? 1 : 0;
      cmp = typeA.compareTo(typeB);
      if (cmp != 0) return cmp;

      final sA = a['sort_order'] as int? ?? 0;
      final sB = b['sort_order'] as int? ?? 0;
      cmp = sA.compareTo(sB);
      if (cmp != 0) return cmp;

      final idA = a['id'] as int? ?? 0;
      final idB = b['id'] as int? ?? 0;
      return idA.compareTo(idB);
    });

    // 3. Search target and define a 100-row window viewport boundary
    final targetIndex = sortedRows.indexWhere((r) => r['id'] == targetTxId);
    if (targetIndex == -1) return {'transactions': [], 'openingBalance': 0.0};

    final startIndex = (targetIndex - 50).clamp(0, sortedRows.length - 1);
    final endIndex = (targetIndex + 50).clamp(0, sortedRows.length - 1);

    debugPrint(
      'GetTransactionsWindow Optim: TargetIdx=$targetIndex, Start=$startIndex, End=$endIndex, ResultSize=${endIndex - startIndex + 1}',
    );

    // 4. Safely compute Opening Balance across all historical rows prior to the window
    double openingBalance = 0.0;
    for (int i = 0; i < startIndex; i++) {
      final d = (sortedRows[i]['total_debit'] as num?)?.toDouble() ?? 0.0;
      final c = (sortedRows[i]['credit'] as num?)?.toDouble() ?? 0.0;
      openingBalance += (d - c);
    }

    // 5. Re-fetch full heavy string fields only for the viewport
    final windowIds = sortedRows
        .sublist(startIndex, endIndex + 1)
        .map((r) => r['id'])
        .toList();
    if (windowIds.isEmpty) {
      return {'transactions': [], 'openingBalance': openingBalance};
    }

    final fullRows = await db.query(
      'transactions',
      where: 'id IN (${windowIds.join(',')})',
    );

    // Re-verify ordering against window structure (IN clause loses sequence)
    final windowMap = {for (var row in fullRows) row['id'] as int: row};
    final orderedFullRows = windowIds
        .map((id) => windowMap[id])
        .whereType<Map<String, dynamic>>()
        .toList();

    return {'transactions': orderedFullRows, 'openingBalance': openingBalance};
  }

  Future<List<Map<String, dynamic>>> getTransactionsInRange(
    DateTime startDate,
    DateTime endDate,
  ) async {
    final db = await instance.database;
    final startStr = startDate.toIso8601String();
    final endStr = endDate.toIso8601String();

    return db.rawQuery(
      '''
      SELECT t.*, p.name as party_name 
      FROM transactions t
      JOIN parties p ON t.party_id = p.id
      WHERE (t.is_deleted = 0 OR t.is_deleted IS NULL) AND t.date BETWEEN ? AND ?
      ORDER BY t.date DESC
    ''',
      [startStr, endStr],
    );
  }

  // --- Pending Transactions Methods ---

  Future<List<Map<String, dynamic>>> getPendingTransactions() async {
    final db = await instance.database;
    // Join with parties to show names
    return db.rawQuery('''
      SELECT t.*, p.name as party_name 
      FROM transactions t
      JOIN parties p ON t.party_id = p.id
      WHERE t.is_pending = 1 AND (t.is_deleted = 0 OR t.is_deleted IS NULL)
      ORDER BY t.date DESC
    ''');
  }

  Future<int> flagTransactionAsPending(
    int transactionId, {
    List<String>? fields,
    int? color,
  }) async {
    final db = await instance.database;
    final Map<String, dynamic> row = {
      'is_pending': 1,
      'is_synced': 0, // Mark for sync
    };
    if (fields != null) {
      row['highlighted_fields'] = fields.join(',');
    }
    if (color != null) {
      row['highlight_color'] = color;
    }
    final res = await db.update(
      'transactions',
      row,
      where: 'id = ?',
      whereArgs: [transactionId],
    );
    notifyTransactionsChanged();
    CloudSyncService.uploadUnsynced();
    return res;
  }

  Future<void> resolvePendingTransaction(
    int transactionId, {
    List<String>? remainingFields,
  }) async {
    final db = await instance.database;
    if (remainingFields == null || remainingFields.isEmpty) {
      await db.update(
        'transactions',
        {'is_pending': 0, 'highlighted_fields': null, 'highlight_color': null},
        where: 'id = ?',
        whereArgs: [transactionId],
      );
      notifyTransactionsChanged();
    } else {
      await db.update(
        'transactions',
        {'highlighted_fields': remainingFields.join(',')},
        where: 'id = ?',
        whereArgs: [transactionId],
      );
      notifyTransactionsChanged();
    }
  }

  Future<Map<int, Map<String, double>>> getWeeklySummaryForParties(
    List<int> partyIds,
  ) async {
    final db = await instance.database;
    if (partyIds.isEmpty) return {};

    final endDate = DateTime.now();
    final startDate = endDate.subtract(const Duration(days: 6));

    final idList = partyIds.join(',');
    final results = await db.rawQuery(
      '''
      SELECT 
        party_id, 
        date, 
        SUM(total_debit - credit) as net_amount 
      FROM transactions 
      WHERE party_id IN ($idList) 
        AND date >= ? 
        AND date <= ?
        AND (is_deleted = 0 OR is_deleted IS NULL)
      GROUP BY party_id, date
    ''',
      [startDate.toIso8601String().split('T')[0], endDate.toIso8601String()],
    );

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
    await db.insert('drafts', {
      'id': id,
      'data': jsonEncode(data),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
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
    return db.query(
      'excel_drafts',
      columns: ['id', 'party_name', 'import_date', 'row_count', 'created_at'],
      orderBy: 'created_at DESC',
    );
  }

  Future<Map<String, dynamic>?> getExcelDraftById(int id) async {
    final db = await instance.database;
    final results = await db.query(
      'excel_drafts',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (results.isEmpty) return null;
    return results.first;
  }

  Future<int> saveExcelDraft({
    int? id,
    required String partyName,
    required String importDate,
    int? rowCount,
    required Map<String, dynamic> data,
  }) async {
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
      return db.insert('excel_drafts', row);
    }
  }

  Future<void> deleteExcelDraft(int id) async {
    final db = await instance.database;
    await db.delete('excel_drafts', where: 'id = ?', whereArgs: [id]);
  }

  // --- Party Notes Methods ---

  Future<void> savePartyNotes(
    int partyId, {
    String? excelData,
    String? wordData,
  }) async {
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

  // --- Cloud Sync Methods ---

  Future<List<Map<String, dynamic>>> getParties() async {
    final db = await instance.database;
    return db.query(
      'parties',
      where: 'is_deleted = 0 OR is_deleted IS NULL',
      orderBy: 'name ASC',
    );
  }

  Future<int?> getPartyIdByServerId(String serverId) async {
    final db = await instance.database;
    final res = await db.query(
      'parties',
      columns: ['id'],
      where: 'server_id = ?',
      whereArgs: [serverId],
    );
    if (res.isNotEmpty) return res.first['id'] as int;
    return null;
  }

  Future<Map<String, dynamic>?> getPartyById(int id) async {
    final db = await instance.database;
    final res = await db.query('parties', where: 'id = ?', whereArgs: [id]);
    return res.isNotEmpty ? res.first : null;
  }

  Future<List<Map<String, dynamic>>> getUnsyncedData(String table) async {
    final db = await instance.database;
    if (table == 'messages') {
      return db.query(table, where: 'status = 0');
    }
    return db.query(table, where: 'is_synced = 0');
  }

  Future<void> markAsSynced(String table, int id) async {
    final db = await instance.database;
    await db.update(table, {'is_synced': 1}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markMessageAsStatus(int id, int status, {String? time}) async {
    final db = await database;
    final Map<String, dynamic> data = {'status': status};
    if (status == 2) {
      data['delivered_at'] = time ?? DateTime.now().toIso8601String();
    }
    if (status == 3) data['read_at'] = time ?? DateTime.now().toIso8601String();

    await db.update('messages', data, where: 'id = ?', whereArgs: [id]);
    notifyTransactionsChanged();
  }

  Future<void> updateMessageFilePath(
    int id, {
    String? localPath,
    String? cloudUrl,
  }) async {
    final db = await instance.database;
    final map = <String, dynamic>{};
    if (localPath != null) map['local_file_path'] = localPath;
    if (cloudUrl != null) map['cloud_file_url'] = cloudUrl;
    if (map.isNotEmpty) {
      await db.update('messages', map, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> updateMessageServerId(int id, String serverId) async {
    final db = await instance.database;
    await db.update(
      'messages',
      {'server_id': serverId},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> insertDownloadedMessage({
    required int partyId,
    required String senderType,
    required String message,
    required String messageType,
    required String timestamp,
    String? localFilePath,
    String? cloudFileUrl,
    String? fileName,
    required String serverId,
    int? status,
    String? deliveredAt,
    String? readAt,
    int? isDeleted,
    String? replyToId,
    String? replyToMsg,
    bool notify = true,
  }) async {
    final db = await database;
    await db.insert('messages', {
      'party_id': partyId,
      'sender_type': senderType,
      'message': message,
      'message_type': messageType,
      'timestamp': timestamp,
      'local_file_path': localFilePath,
      'cloud_file_url': cloudFileUrl,
      'file_name': fileName,
      'server_id': serverId,
      'status': status ?? 1,
      'delivered_at': deliveredAt,
      'read_at': readAt,
      'is_deleted': isDeleted ?? 0,
      'reply_to_serverId': replyToId,
      'reply_to_message': replyToMsg,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (notify) notifyTransactionsChanged();
  }

  Future<void> deleteMessage(int id) async {
    final db = await database;
    await db.delete('messages', where: 'id = ?', whereArgs: [id]);
    notifyTransactionsChanged();
  }

  int _stableHash(String s) {
    int hash = 0;
    for (int i = 0; i < s.length; i++) {
      hash = (31 * hash + s.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    return hash;
  }

  Future<int> deleteBinEntry(int id, {bool notify = true}) async {
    final db = await database;
    try {
      final tx = await db.query(
        'transactions',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (tx.isNotEmpty) {
        await db.update(
          'transactions',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'id = ?',
          whereArgs: [id],
        );
        if (notify) notifyBinChanged();
        notifyTransactionsChanged();
        GlobalRefreshNotifier.instance.notifyRefresh(); // ✅ Instantly update UI
        CloudSyncService.uploadUnsynced();
        return 1;
      }

      final p = await db.query('parties', where: 'id = ?', whereArgs: [id]);
      if (p.isNotEmpty) {
        await db.update(
          'transactions',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'party_id = ?',
          whereArgs: [id],
        );
        await db.update(
          'parties',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'id = ?',
          whereArgs: [id],
        );
        if (notify) notifyBinChanged();
        notifyPartiesChanged();
        GlobalRefreshNotifier.instance.notifyRefresh(); // ✅ Instantly update UI
        CloudSyncService.uploadUnsynced();
        return 1;
      }
      return 0;
    } catch (e) {
      debugPrint('🚨 Error in deleteBinEntry: $e');
      return 0;
    }
  }

  Future<List<Map<String, dynamic>>> getBinEntriesFiltered(String type) =>
      getBinEntries(type);

  Future<List<Map<String, dynamic>>> getBinEntries(
    String type, {
    int limit = 1000000,
    int offset = 0,
  }) async {
    final db = await database;
    if (type == 'deleted_transaction') {
      final rows = await db.rawQuery(
        '''
        SELECT 
          t.*,
          p.name as party_name 
        FROM transactions t
        LEFT JOIN parties p ON t.party_id = p.id
        WHERE t.is_deleted = 1
        ORDER BY t.updated_at DESC
        LIMIT ? OFFSET ?
      ''',
        [limit, offset],
      );
      return rows.map((r) {
        return {
          'id': r['id'],
          'item_type': 'deleted_transaction',
          'party_name': r['party_name'] ?? 'Unknown',
          'old_data': jsonEncode(r), // Match legacy format for UI
          'timestamp': r['updated_at'] ?? DateTime.now().toIso8601String(),
          'deleted_by_name':
              r['last_modified_by'] ?? r['deleted_by_name'] ?? 'Unknown',
          'description': r['details'] ?? 'Transaction',
        };
      }).toList();
    } else if (type == 'deleted_party') {
      final rows = await db.query(
        'parties',
        where: 'is_deleted = 1',
        orderBy: 'updated_at DESC',
        limit: limit,
        offset: offset,
      );
      return rows.map((r) {
        return {
          'id': r['id'],
          'item_type': 'deleted_party',
          'party_name': r['name'] ?? 'Unknown',
          'old_data': jsonEncode({'party': r}),
          'timestamp': r['updated_at'] ?? DateTime.now().toIso8601String(),
          'deleted_by_name': r['last_modified_by'] ?? 'Unknown',
          'description': 'Deleted Party',
        };
      }).toList();
    }
    return [];
  }

  Future<void> bulkDeleteTransactionsSoft(List<int> ids) async {
    final db = await database;
    final prefs = await SharedPreferences.getInstance();
    final userName =
        prefs.getString('logged_in_user_name') ??
        prefs.getString('logged_in_user') ??
        'Unknown User';
    final timestamp = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in ids) {
        batch.update(
          'transactions',
          {
            'is_deleted': 1,
            'sync_status': 'PENDING_UPDATE',
            'last_modified_by': userName,
            'deleted_by_name': userName,
            'updated_at': timestamp,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });

    notifyTransactionsChanged();
    notifyPartiesChanged();
    notifyBinChanged(); // 🗑️ Mirror: bulk-deleted TXs instantly appear in Recycle Bin
    CloudSyncService.uploadUnsyncedFast();
  }

  Future<void> bulkDeleteTransactionsPermanently(List<int> ids) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var id in ids) {
        batch.update(
          'transactions',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'id = ?',
          whereArgs: [id],
        );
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
        batch.update(
          'transactions',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'party_id = ?',
          whereArgs: [id],
        );
        batch.update(
          'parties',
          {'sync_status': 'PENDING_HARD_DELETE', 'is_deleted': 2},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
    });
    notifyBinChanged();
    GlobalRefreshNotifier.instance.notifyRefresh();
    CloudSyncService.uploadUnsynced();
  }

  Future<int?> getLocalIdByServerId(String table, String serverId) async {
    final db = await database;
    final column = (table == 'transactions') ? 'app_sync_id' : 'server_id';
    final res = await db.query(
      table,
      columns: ['id'],
      where: '$column = ?',
      whereArgs: [serverId],
      limit: 1,
    );
    return res.isNotEmpty ? res.first['id'] as int : null;
  }

  Future<void> hardDeleteByServerId(String table, String serverId) async {
    final db = await database;
    final column = (table == 'transactions') ? 'app_sync_id' : 'server_id';

    // 🛡️ LOCAL TOMBSTONE: Mark as deleted locally to prevent pull-reinsertion
    if (table == 'transactions' || table == 'parties') {
      await db.insert('sync_tombstones', {
        'id': const Uuid().v4(),
        'deleted_record_id': serverId,
        'table_name': table,
        'deleted_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    await db.delete(table, where: '$column = ?', whereArgs: [serverId]);
  }

  Future<List<String>> getStoredServerIdsForParty(int partyId) async {
    final db = await database;
    final res = await db.query(
      'transactions',
      where: 'party_id = ? AND server_id IS NOT NULL',
      columns: ['server_id'],
      whereArgs: [partyId],
    );
    return res.map((r) => r['server_id'] as String).toList();
  }

  Future<int?> restoreFromBin(int id) async {
    final db = await database;

    // Attempt transaction restore
    final tx = await db.query(
      'transactions',
      where: 'id = ? AND is_deleted = 1',
      whereArgs: [id],
    );
    if (tx.isNotEmpty) {
      final updateRow = {
        'is_deleted': 0,
        'sync_status': 'PENDING_UPDATE',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      await db.update(
        'transactions',
        updateRow,
        where: 'id = ?',
        whereArgs: [id],
      );
      try {
        await db.insert('audit_logs', {
          'id': const Uuid().v4(),
          'table_name': 'transactions',
          'record_id': id.toString(),
          'action': 'RESTORE',
          'modified_by': 'Admin',
          'timestamp': updateRow['updated_at'],
          'sync_status': 'PENDING',
        });
      } catch (_) {}
      notifyTransactionsChanged();
      notifyBinChanged();
      GlobalRefreshNotifier.instance.notifyRefresh(); // ✅ Instantly update UI
      CloudSyncService.uploadUnsyncedFast();
      return id;
    }

    // Attempt party restore
    final party = await db.query(
      'parties',
      where: 'id = ? AND is_deleted = 1',
      whereArgs: [id],
    );
    if (party.isNotEmpty) {
      final updateRow = {
        'is_deleted': 0,
        'sync_status': 'PENDING_UPDATE',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      await db.update('parties', updateRow, where: 'id = ?', whereArgs: [id]);
      // Optionally restore all soft-deleted transactions of this party dynamically
      await db.update(
        'transactions',
        updateRow,
        where: 'party_id = ? AND is_deleted = 1',
        whereArgs: [id],
      );
      try {
        await db.insert('audit_logs', {
          'id': const Uuid().v4(),
          'table_name': 'parties',
          'record_id': id.toString(),
          'action': 'RESTORE',
          'modified_by': 'Admin',
          'timestamp': updateRow['updated_at'],
          'sync_status': 'PENDING',
        });
      } catch (_) {}
      notifyPartiesChanged();
      notifyTransactionsChanged();
      notifyBinChanged();
      GlobalRefreshNotifier.instance.notifyRefresh(); // ✅ Instantly update UI
      CloudSyncService.uploadUnsyncedFast();
      return id;
    }
    return null;
  }

  Future<void> deleteAllFromRecycleBin() async {
    debugPrint('🧹 [DEEP_CLEAN] Starting full Recycle Bin purge...');
    final db = await database;
    try {
      await db.transaction((txn) async {
        final batch = txn.batch();
        batch.update('transactions', {
          'sync_status': 'PENDING_HARD_DELETE',
          'is_deleted': 2,
        }, where: 'is_deleted = 1');
        batch.update('parties', {
          'sync_status': 'PENDING_HARD_DELETE',
          'is_deleted': 2,
        }, where: 'is_deleted = 1');
        await batch.commit(noResult: true);
      });
    } catch (e) {
      debugPrint('🧹 [DEEP_CLEAN] Error purging: $e');
    }
    notifyBinChanged();
    GlobalRefreshNotifier.instance.notifyRefresh();
    CloudSyncService.uploadUnsynced();
    debugPrint('🧹 [DEEP_CLEAN] Recycle Bin is now EMPTY.');
  }

  Future<void> deleteMessageByServerId(String serverId) async {
    final db = await database;
    await db.delete('messages', where: 'server_id = ?', whereArgs: [serverId]);
    notifyTransactionsChanged();
  }

  Future<void> editMessage(int id, String newMessage) async {
    final db = await database;
    await db.update(
      'messages',
      {'message': newMessage},
      where: 'id = ?',
      whereArgs: [id],
    );
    notifyTransactionsChanged();
  }

  Future<void> markMessageDeleted(String serverId) async {
    final db = await database;
    await db.update(
      'messages',
      {'is_deleted': 1},
      where: 'server_id = ?',
      whereArgs: [serverId],
    );
    notifyTransactionsChanged();
  }

  // --- Advanced Sync Engine Methods ---

  Future<List<Map<String, dynamic>>> getItemsBySyncStatus(
    String table,
    String status, {
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    return db.query(
      table,
      where: 'sync_status = ?',
      whereArgs: [status],
      limit: limit,
      offset: offset,
    );
  }

  Future<void> markSyncedByLocalId(
    String table,
    int localId, {
    required String expectedStatus,
    String? serverId,
  }) async {
    final db = await database;
    final Map<String, dynamic> update = {'sync_status': 'SYNCED'};
    if (serverId != null) update['server_id'] = serverId;
    await db.update(
      table,
      update,
      where: 'id = ? AND sync_status = ?',
      whereArgs: [localId, expectedStatus],
    );
  }

  Future<void> updatePartyInfo(
    int id, {
    String? name,
    String? mobile,
    String? email,
    String? password,
  }) async {
    final db = await database;
    final Map<String, dynamic> row = {
      'sync_status': 'PENDING_UPDATE',
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (name != null) row['name'] = name;
    if (mobile != null) row['mobile'] = mobile;
    if (email != null) row['email'] = email;
    if (password != null) row['password'] = password;

    await db.update('parties', row, where: 'id = ?', whereArgs: [id]);
    notifyPartiesChanged();
    CloudSyncService.uploadUnsynced();
  }

  Future<void> updatePartyLocally(
    int partyId,
    Map<String, dynamic> data, {
    bool notify = true,
  }) async {
    final db = await database;

    // 🛡️ GUARD: Do not overwrite local offline pending changes with cloud data
    final existing = await db.query(
      'parties',
      columns: ['sync_status'],
      where: 'id = ?',
      whereArgs: [partyId],
    );
    if (existing.isNotEmpty) {
      final syncStatus = existing.first['sync_status'] as String?;
      if (syncStatus == 'PENDING_UPDATE' ||
          syncStatus == 'PENDING_DELETE' ||
          syncStatus == 'PENDING_INSERT' ||
          syncStatus == 'PENDING_HARD_DELETE') {
        debugPrint(
          '🛡️ [GUARD] Keeping local pending change for party $partyId, discarding incoming cloud row.',
        );
        return;
      }
    }

    await db.update('parties', data, where: 'id = ?', whereArgs: [partyId]);
    if (notify) notifyPartiesChanged();
  }

  Future<void> updatePartyInCloudLocally(
    int localId,
    Map<String, dynamic> cloudData,
  ) async {
    final db = await instance.database;

    // 🛡️ GUARD: Do not overwrite local offline pending changes with cloud data
    final existing = await db.query(
      'parties',
      columns: ['sync_status'],
      where: 'id = ?',
      whereArgs: [localId],
    );
    if (existing.isNotEmpty) {
      final syncStatus = existing.first['sync_status'] as String?;
      if (syncStatus == 'PENDING_UPDATE' ||
          syncStatus == 'PENDING_DELETE' ||
          syncStatus == 'PENDING_INSERT' ||
          syncStatus == 'PENDING_HARD_DELETE') {
        debugPrint(
          '🛡️ [GUARD] Keeping local pending change for party $localId, discarding incoming cloud row.',
        );
        return;
      }
    }

    final Map<String, dynamic> update = {
      'name': cloudData['name'],
      'mobile': cloudData['mobile'],
      'email': cloudData['email'],
      'password': cloudData['password'],
      'is_active':
          (cloudData['is_active'] == true || cloudData['is_active'] == 1)
          ? 1
          : 0,
      'updated_at': cloudData['updated_at'],
      'is_synced': 1,
      'sync_status': 'SYNCED',
    };
    await db.update('parties', update, where: 'id = ?', whereArgs: [localId]);
    notifyPartiesChanged();
  }

  Future<void> deletePartyLocally(int partyId) async {
    final db = await database;
    // Physical delete locally for cloud-triggered delete
    await db.delete('parties', where: 'id = ?', whereArgs: [partyId]);
    await db.delete(
      'transactions',
      where: 'party_id = ?',
      whereArgs: [partyId],
    );
    notifyPartiesChanged();
  }

  Future<void> hardDeletePartyByServerId(String serverId) async {
    final db = await database;
    await db.delete('parties', where: 'server_id = ?', whereArgs: [serverId]);
    await db.delete(
      'transactions',
      where: 'server_id = ?',
      whereArgs: [serverId],
    ); // Purge orphaned transactions
    notifyPartiesChanged();
    notifyTransactionsChanged();
  }

  Future<void> deleteTransactionByServerId(
    String serverId, {
    bool notify = true,
    bool moveToBin = false,
  }) async {
    final db = await database;
    if (moveToBin) {
      // Logic to move to bin before deleting
      final existing = await db.query(
        'transactions',
        columns: ['id', 'sync_status', 'is_deleted', 'updated_at'],
        where: 'server_id = ? OR app_sync_id = ?',
        whereArgs: [serverId, serverId],
        limit: 1,
      );
      final txs = await db.query(
        'transactions',
        where: 'server_id = ? OR app_sync_id = ?',
        whereArgs: [serverId, serverId],
      );
      for (var tx in txs) {
        await db.insert('bin_entries', {
          'item_type': 'deleted_transaction',
          'original_id': tx['id'],
          'party_name': 'TX: ${tx['server_id']}',
          'old_data': jsonEncode(tx),
          'timestamp': DateTime.now().toIso8601String(),
        });
      }
    }
    // 🛡️ LOCAL TOMBSTONE: Mark as deleted locally to prevent pull-reinsertion
    await db.insert('sync_tombstones', {
      'id': const Uuid().v4(),
      'deleted_record_id': serverId,
      'table_name': 'transactions',
      'deleted_at': DateTime.now().toUtc().toIso8601String(),
    });

    await db.delete(
      'transactions',
      where: 'server_id = ? OR app_sync_id = ?',
      whereArgs: [serverId, serverId],
    );
    if (notify) notifyTransactionsChanged();
  }

  /// Called by realtime handler when cloud sends is_deleted=true signal.
  /// Marks transaction as soft-deleted locally WITHOUT hard-deleting it.
  Future<void> softDeleteTransactionByServerId(String serverId) async {
    final db = await database;

    // 🛡️ GUARD: Don't soft-delete if it's already PENDING_HARD_DELETE locally
    final existing = await db.query(
      'transactions',
      columns: ['sync_status'],
      where: 'server_id = ? OR app_sync_id = ?',
      whereArgs: [serverId, serverId],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final syncStatus = existing.first['sync_status'] as String?;
      if (syncStatus == 'PENDING_HARD_DELETE') {
        debugPrint(
          '🛡️ [GUARD] Keeping local PENDING_HARD_DELETE, ignoring cloud soft-delete for TX $serverId',
        );
        return;
      }
    }

    await db.update(
      'transactions',
      {
        'is_deleted': 1,
        'sync_status': 'SYNCED', // already in sync with cloud
      },
      where: 'server_id = ? OR app_sync_id = ?',
      whereArgs: [serverId, serverId],
    );
    notifyTransactionsChanged();
    notifyBinChanged(); // 🗑️ Mirror: realtime-deleted TX shows in Recycle Bin on receiving device
    debugPrint(
      '🗑️ [DB] Soft-deleted TX $serverId locally via realtime signal',
    );
  }

  Future<List<Map<String, dynamic>>> getAllTransactions() async {
    final db = await instance.database;
    // ⚠️ Only return ACTIVE transactions (is_deleted = 0)
    // is_deleted = 1 rows should only be in Bin, not in TX list
    return db.query(
      'transactions',
      where: 'is_deleted = 0 OR is_deleted IS NULL',
    );
  }

  Future<void> hardDeleteLocally(String table, dynamic id) async {
    final db = await database;
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getUnsyncedTransactions({
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    return db.query(
      'transactions',
      where: "sync_status != 'SYNCED'",
      limit: limit,
      offset: offset,
    );
  }

  Future<List<Map<String, dynamic>>> getUnsyncedParties({
    int? limit,
    int? offset,
  }) async {
    final db = await database;
    return db.query(
      'parties',
      where: "sync_status != 'SYNCED'",
      limit: limit,
      offset: offset,
    );
  }

  Future<bool> insertDeletedSyncIfAbsent(
    String serverId,
    int partyId,
    String data,
    String deletedAt, {
    String? deletedByName,
  }) async {
    final db = await database;

    // 1. Double-insert guard (Sync table)
    final res = await db.query(
      'deleted_transactions_sync',
      where: 'id = ?',
      whereArgs: [serverId],
    );
    if (res.isNotEmpty) return false;

    // 2. 🛡️ LOCAL BIN GUARD: If it's already in bin_entries, don't duplicate into sync table
    // This happens when the current device performed the delete and received its own echo.
    final localBin = await db.query(
      'bin_entries',
      where: "item_type = 'deleted_transaction'",
    );
    for (var entry in localBin) {
      try {
        final Map<String, dynamic> oldData = jsonDecode(
          entry['old_data'] as String,
        );
        final String? binSId =
            oldData['server_id']?.toString() ??
            oldData['app_sync_id']?.toString();
        if (binSId == serverId) {
          debugPrint(
            '🛡️ [BIN-GUARD] Ignoring duplicate cloud-delete for locally archived record: $serverId',
          );
          return false;
        }
      } catch (_) {}
    }

    await db.insert('deleted_transactions_sync', {
      'id': serverId,
      'party_id': partyId,
      'data': data,
      'deleted_at': deletedAt,
      'deleted_by_name': deletedByName,
    });
    return true;
  }

  Future<Set<String>> getSyncedDeletedSIds(int partyId) async {
    final db = await database;
    final res = await db.query(
      'deleted_transactions_sync',
      columns: ['id'],
      where: 'party_id = ?',
      whereArgs: [partyId],
    );
    return res.map((r) => r['id'] as String).toSet();
  }

  Future<void> removeSyncedDeleted(
    String serverId, {
    bool notify = true,
  }) async {
    final db = await database;

    // 1. Remove from cloud-synced bin (deleted_transactions_sync)
    await db.delete(
      'deleted_transactions_sync',
      where: 'id = ?',
      whereArgs: [serverId],
    );

    // 2. Remove from local bin_entries (in case device did the delete itself)
    final localBin = await db.query(
      'bin_entries',
      where: "item_type = 'deleted_transaction'",
    );
    for (var entry in localBin) {
      try {
        final oldData =
            jsonDecode(entry['old_data'] as String) as Map<String, dynamic>;
        final binSId =
            oldData['server_id']?.toString() ??
            oldData['app_sync_id']?.toString();
        if (binSId == serverId) {
          await db.delete(
            'bin_entries',
            where: 'id = ?',
            whereArgs: [entry['id']],
          );
          debugPrint('🔓 [RESTORE] Cleared bin_entries for $serverId');
        }
      } catch (_) {}
    }

    if (notify) notifyBinChanged();
  }

  Future<String?> getPartyServerId(int partyId) async {
    final db = await database;
    final res = await db.query(
      'parties',
      columns: ['server_id'],
      where: 'id = ?',
      whereArgs: [partyId],
    );
    return res.isNotEmpty ? res.first['server_id'] as String? : null;
  }

  /// 💀 Advanced Sync: Process a batch of tombstones from the cloud.
  /// This ensures that deletions on other devices are mirrored here AND blocked from re-insertion.
  Future<void> processTombstones(List<Map<String, dynamic>> tombstones) async {
    final db = await database;
    for (var tombstone in tombstones) {
      final sId =
          tombstone['deleted_record_id']?.toString() ??
          tombstone['id']?.toString();
      if (sId == null) continue;

      // 1. Remove from main transactions table
      await db.delete(
        'transactions',
        where: 'server_id = ? OR app_sync_id = ?',
        whereArgs: [sId, sId],
      );
      await db.delete('parties', where: 'server_id = ?', whereArgs: [sId]);

      // 2. 🗑️ PERMANENT DELETE: Clear from ALL bin sources
      await db.delete(
        'deleted_transactions_sync',
        where: 'id = ?',
        whereArgs: [sId],
      );
      final localBin = await db.query(
        'bin_entries',
        where: "item_type = 'deleted_transaction'",
      );
      for (var entry in localBin) {
        try {
          final oldData =
              jsonDecode(entry['old_data'] as String) as Map<String, dynamic>;
          final binSId =
              oldData['server_id']?.toString() ??
              oldData['app_sync_id']?.toString();
          if (binSId == sId) {
            await db.delete(
              'bin_entries',
              where: 'id = ?',
              whereArgs: [entry['id']],
            );
            debugPrint('💀 [TOMBSTONE] Purged from bin: $sId');
          }
        } catch (_) {}
      }

      // 3. 🛡️ Local tombstone guard
      final Map<String, dynamic> localTombstone = {
        'id': tombstone['id']?.toString() ?? const Uuid().v4(),
        'deleted_record_id': sId,
        'table_name': tombstone['table_name'] ?? 'transactions',
        'deleted_at':
            tombstone['deleted_at'] ?? DateTime.now().toUtc().toIso8601String(),
      };

      await db.insert(
        'sync_tombstones',
        localTombstone,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<String> getLocalIntegrityHash(String partySyncId) async {
    final db = await instance.database;
    final res = await db.rawQuery(
      '''
       SELECT count(*) as c, 
              coalesce(sum(case when type='CR' then amount else 0 end), 0) as cr,
              coalesce(sum(case when type='DR' then amount else 0 end), 0) as dr
       FROM transactions 
       WHERE party_id = (SELECT id FROM parties WHERE app_sync_id = ? LIMIT 1)
         AND (is_deleted = 0 OR is_deleted IS NULL)
    ''',
      [partySyncId],
    );
    if (res.isEmpty) return '0-0.0-0.0';
    final row = res.first;
    return "${row['c']}-${row['cr']}-${row['dr']}";
  }
} // Ensuring it closes the class

// Global cleanup called only once on app startup to prevent overhead
Future<void> runSystemMaintenance() async {
  try {
    debugPrint('🚀 [MAINTENANCE] Running Startup Deep Clean...');
    final db = await DatabaseHelper.instance.database;

    // Fix legacy stuck records: old sync_status='PENDING' or null
    // Upgrade to PENDING_INSERT so the sync engine picks them up.
    // Safely upgrade legacy records: mark them for sync
    // The sync engine will automatically assign UUIDs if missing during upload
    final updatedCount = await db.update(
      'transactions',
      {
        'sync_status': 'PENDING_INSERT',
        'is_synced': 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where:
          "sync_status = 'PENDING' OR (sync_status IS NULL AND is_synced = 0)",
    );

    if (updatedCount > 0) {
      debugPrint(
        '🔧 [MAINTENANCE] $updatedCount legacy records marked for sync.',
      );
    }
  } catch (e) {
    debugPrint('❌ [MAINTENANCE] Cleanup Error: $e');
  }
}
