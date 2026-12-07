import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/expense.dart';
import '../models/budget.dart';
import '../models/user_profile.dart';
import 'cloud_service.dart';
import 'event_bus.dart';
import 'category_service.dart';
import 'notification_service.dart';

class DBService {
  static Database? _db;
  static bool _columnsEnsured = false;

  /// Inject a pre-opened database — used in tests to supply an in-memory DB.
  /// Pass null to clear the injection (restores normal file-based behaviour).
  // ignore: invalid_use_of_visible_for_testing_member
  static void injectDatabase(Database? db) {
    _db = db;
    _columnsEnsured = db != null; // skip _ensureColumns for injected test DBs
  }

  static Future<Database> getDB() async {
    if (_db != null) {
      if (!_columnsEnsured) {
        await _ensureColumns(_db!);
        _columnsEnsured = true;
      }
      return _db!;
    }
    if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
    }
    _db = await openDatabase(
      join(await getDatabasesPath(), 'smartspend.db'),
      onCreate: (db, version) async {
        await _createTables(db);
        await _ensureColumns(db);
        _columnsEnsured = true;
      },
      onOpen: (db) async {
        await _ensureColumns(db);
        _columnsEnsured = true;
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
              "CREATE TABLE IF NOT EXISTS budgets(id INTEGER PRIMARY KEY AUTOINCREMENT, category TEXT UNIQUE, amount REAL)");
        }
        if (oldVersion < 3) {
          await db.execute(
              "CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT)");
        }
        if (oldVersion < 4) {
          // Migrate expenses table to new schema
          await db.execute("ALTER TABLE expenses ADD COLUMN item_name TEXT");
          await db.execute("ALTER TABLE expenses ADD COLUMN time TEXT");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN payment_method TEXT DEFAULT 'Cash'");
          await db.execute("ALTER TABLE expenses ADD COLUMN shop_name TEXT");
          await db.execute("ALTER TABLE expenses ADD COLUMN location TEXT");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN ai_generated INTEGER DEFAULT 1");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN confidence_score REAL DEFAULT 1.0");
          // Copy old 'note' to 'item_name'
          await db.execute(
              "UPDATE expenses SET item_name = note WHERE item_name IS NULL");
          // Chat history table
          await db.execute('''
            CREATE TABLE IF NOT EXISTS chat_history(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              role TEXT NOT NULL,
              message TEXT NOT NULL,
              timestamp TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 5) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS user_profile(
                uid TEXT PRIMARY KEY,
                first_name TEXT,
                last_name TEXT,
                middle_name TEXT,
                email TEXT,
                birthdate TEXT,
                address TEXT,
                photo_url TEXT
              )
            ''');
          } catch (_) {}
        }
        if (oldVersion < 6) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS savings_goals(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              target_amount REAL NOT NULL,
              current_amount REAL DEFAULT 0,
              deadline TEXT,
              icon TEXT DEFAULT 'savings',
              color INTEGER DEFAULT 4280391411,
              created_at TEXT NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS income(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              amount REAL NOT NULL,
              category TEXT DEFAULT 'Salary',
              date TEXT NOT NULL,
              is_recurring INTEGER DEFAULT 0,
              notes TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS recurring(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              amount REAL NOT NULL,
              category TEXT NOT NULL,
              frequency TEXT DEFAULT 'monthly',
              next_date TEXT NOT NULL,
              is_expense INTEGER DEFAULT 1,
              notes TEXT
            )
          ''');
        }
        if (oldVersion < 7) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS debts(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT NOT NULL,
              person TEXT NOT NULL,
              amount REAL NOT NULL,
              paid_amount REAL DEFAULT 0,
              type TEXT DEFAULT 'owe',
              due_date TEXT,
              notes TEXT,
              created_at TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 8) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS score_history(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              score INTEGER NOT NULL,
              date TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 9) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS scan_history(
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              barcode TEXT NOT NULL,
              scanned_at TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 10) {
          // Add missing columns that may not exist on older installs
          try {
            await db.execute("ALTER TABLE expenses ADD COLUMN notes TEXT");
          } catch (_) {}
          try {
            await db.execute("ALTER TABLE expenses ADD COLUMN shop_name TEXT");
          } catch (_) {}
          try {
            await db.execute("ALTER TABLE expenses ADD COLUMN location TEXT");
          } catch (_) {}
          try {
            await db.execute("ALTER TABLE expenses ADD COLUMN time TEXT");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE expenses ADD COLUMN payment_method TEXT DEFAULT 'Cash'");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE expenses ADD COLUMN ai_generated INTEGER DEFAULT 1");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE expenses ADD COLUMN confidence_score REAL DEFAULT 1.0");
          } catch (_) {}
        }
        if (oldVersion < 11) {
          // v11 — all new columns in one block
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS custom_categories(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                icon TEXT
              )
            ''');
          } catch (_) {}
          try {
            await db.execute("ALTER TABLE expenses ADD COLUMN photo_path TEXT");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE expenses ADD COLUMN is_want INTEGER DEFAULT 0");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE budgets ADD COLUMN is_percentage INTEGER DEFAULT 0");
          } catch (_) {}
          try {
            await db.execute(
                "ALTER TABLE budgets ADD COLUMN percentage_value REAL DEFAULT 0");
          } catch (_) {}
        }
        if (oldVersion < 12) {
          // v12 — wallet balance change history
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS wallet_history(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                wallet_id INTEGER NOT NULL,
                wallet_name TEXT NOT NULL,
                old_balance REAL NOT NULL,
                new_balance REAL NOT NULL,
                delta REAL NOT NULL,
                reason TEXT,
                source TEXT DEFAULT 'manual',
                timestamp TEXT NOT NULL
              )
            ''');
          } catch (_) {}
        }
        if (oldVersion < 13) {
          // v13 — budget, goal-contribution, income, and score-reason history
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS budget_history(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                category TEXT NOT NULL,
                old_amount REAL,
                new_amount REAL,
                action TEXT DEFAULT 'set',
                source TEXT DEFAULT 'manual',
                timestamp TEXT NOT NULL
              )
            ''');
          } catch (_) {}
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS goal_contribution_history(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                goal_id INTEGER NOT NULL,
                goal_name TEXT NOT NULL,
                old_amount REAL NOT NULL,
                new_amount REAL NOT NULL,
                delta REAL NOT NULL,
                source TEXT DEFAULT 'manual',
                timestamp TEXT NOT NULL
              )
            ''');
          } catch (_) {}
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS income_history(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                old_amount REAL NOT NULL,
                new_amount REAL NOT NULL,
                delta REAL NOT NULL,
                source TEXT DEFAULT 'manual',
                timestamp TEXT NOT NULL
              )
            ''');
          } catch (_) {}
          try {
            await db
                .execute('ALTER TABLE score_history ADD COLUMN reason TEXT');
          } catch (_) {}
        }
        if (oldVersion < 14) {
          // v14 — chat sessions for wayback/archiving
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS chat_sessions(
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                title       TEXT,
                created_at  TEXT NOT NULL,
                archived_at TEXT,
                is_current  INTEGER DEFAULT 0
              )
            ''');
          } catch (_) {}
          try {
            await db.execute(
                'ALTER TABLE chat_history ADD COLUMN session_id INTEGER');
          } catch (_) {}
          // Migrate all existing messages to a legacy "Previous chats" session
          try {
            final legacyId = await db.insert('chat_sessions', {
              'title': 'Previous chats',
              'created_at': DateTime.now().toIso8601String(),
              'is_current': 0,
            });
            await db.execute(
              'UPDATE chat_history SET session_id = ? WHERE session_id IS NULL',
              [legacyId],
            );
          } catch (_) {}
        }
        if (oldVersion < 15) {
          // v15 — investment portfolio tracker
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS investments(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                type TEXT NOT NULL,
                ticker TEXT,
                shares_or_units REAL NOT NULL DEFAULT 0,
                buy_price REAL NOT NULL DEFAULT 0,
                current_price REAL NOT NULL DEFAULT 0,
                buy_date TEXT,
                notes TEXT
              )
            ''');
          } catch (_) {}
        }
        if (oldVersion < 16) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS net_worth_assets(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                value REAL NOT NULL,
                category TEXT NOT NULL,
                date TEXT NOT NULL
              )
            ''');
          } catch (_) {}
        }
        if (oldVersion < 17) {
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS price_cache(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                source TEXT NOT NULL,
                commodity TEXT NOT NULL,
                price_min REAL NOT NULL,
                price_max REAL NOT NULL,
                unit TEXT DEFAULT 'per liter',
                fetched_at TEXT NOT NULL,
                period_label TEXT
              )
            ''');
          } catch (_) {}
        }
      },
      version: 17,
    );
    return _db!;
  }

  /// Safely add any missing columns — runs on every app open, idempotent
  static Future<void> _ensureColumns(Database db) async {
    final cols = [
      "ALTER TABLE expenses ADD COLUMN notes TEXT",
      "ALTER TABLE expenses ADD COLUMN shop_name TEXT",
      "ALTER TABLE expenses ADD COLUMN location TEXT",
      "ALTER TABLE expenses ADD COLUMN time TEXT",
      "ALTER TABLE expenses ADD COLUMN payment_method TEXT DEFAULT 'Cash'",
      "ALTER TABLE expenses ADD COLUMN ai_generated INTEGER DEFAULT 1",
      "ALTER TABLE expenses ADD COLUMN confidence_score REAL DEFAULT 1.0",
      "ALTER TABLE expenses ADD COLUMN item_name TEXT",
      "ALTER TABLE expenses ADD COLUMN updated_at TEXT",
      "ALTER TABLE expenses ADD COLUMN photo_path TEXT",
      "ALTER TABLE expenses ADD COLUMN is_want INTEGER DEFAULT 0",
      "ALTER TABLE expenses ADD COLUMN tags TEXT",
      "ALTER TABLE expenses ADD COLUMN split_with TEXT",
      "ALTER TABLE savings_goals ADD COLUMN start_date TEXT",
      "ALTER TABLE savings_goals ADD COLUMN purpose TEXT",
      // G-2: monthly contribution target and auto-reminder
      "ALTER TABLE savings_goals ADD COLUMN monthly_target REAL DEFAULT 0",
      "ALTER TABLE savings_goals ADD COLUMN auto_remind INTEGER DEFAULT 0",
      "ALTER TABLE recurring ADD COLUMN start_date TEXT",
      "ALTER TABLE user_profile ADD COLUMN phone TEXT",
      "ALTER TABLE debts ADD COLUMN interest_rate REAL",
      "ALTER TABLE budgets ADD COLUMN is_percentage INTEGER DEFAULT 0",
      "ALTER TABLE budgets ADD COLUMN percentage_value REAL DEFAULT 0",
      "ALTER TABLE income ADD COLUMN is_windfall INTEGER DEFAULT 0",
      // v14 — session_id on chat_history
      "ALTER TABLE chat_history ADD COLUMN session_id INTEGER",
      // Feature A — installment schedule columns
      "ALTER TABLE installment_plans ADD COLUMN credit_balance REAL NOT NULL DEFAULT 0",
      // Feature A-2 — rebate tracking columns
      "ALTER TABLE installment_plans ADD COLUMN rebate_amount REAL DEFAULT 0",
      "ALTER TABLE installment_plans ADD COLUMN rebate_note TEXT",
      // Feature B — wallet audit recovery columns
      "ALTER TABLE wallets ADD COLUMN last_verified_balance REAL",
      "ALTER TABLE wallets ADD COLUMN last_verified_at TEXT",
      // v17 — round-up reversal on expense delete
      "ALTER TABLE expenses ADD COLUMN round_up_goal_id INTEGER",
      "ALTER TABLE expenses ADD COLUMN round_up_amount REAL DEFAULT 0",
      // v17 — wallet allocations on income entries
      "ALTER TABLE income ADD COLUMN wallet_allocations TEXT",
      // E-1 — expense soft-delete
      "ALTER TABLE expenses ADD COLUMN deleted_at TEXT",
      // D-1 — variable payment schedule override
      "ALTER TABLE installment_plans ADD COLUMN payment_schedule_json TEXT",
      // R-1 — recurring skip/pause per period
      "ALTER TABLE recurring ADD COLUMN paused_until TEXT",
      "ALTER TABLE recurring ADD COLUMN skip_count INTEGER DEFAULT 0",
      "ALTER TABLE recurring ADD COLUMN every_n_days_interval INTEGER DEFAULT 1",
      // B-1 — budget period flexibility
      "ALTER TABLE budgets ADD COLUMN period TEXT DEFAULT 'monthly'",
      // PAL-1 — paluwagan per-member variable contributions
      "ALTER TABLE paluwagan ADD COLUMN members_json TEXT",
      // price-exchange — stored PHP equivalent for remittance tracking
      "ALTER TABLE remittances ADD COLUMN amount_php REAL DEFAULT 0",
      // smart-alerts — paluwagan date/payout columns (FIX D)
      "ALTER TABLE paluwagan ADD COLUMN next_contribution_date TEXT",
      "ALTER TABLE paluwagan ADD COLUMN payout_round INTEGER DEFAULT 0",
      // smart-alerts — credit limit on installment plans (FIX F2)
      "ALTER TABLE installment_plans ADD COLUMN credit_limit REAL DEFAULT 0",
      // smart-alerts — savings goals monthly target (FIX G, verify/add)
      "ALTER TABLE savings_goals ADD COLUMN monthly_target REAL DEFAULT 0",
    ];
    for (final sql in cols) {
      try {
        await db.execute(sql);
      } catch (_) {} // ignore if already exists
    }
    // Ensure custom_categories table exists
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS custom_categories(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          icon TEXT
        )
      ''');
    } catch (_) {}
    // Ensure chat_sessions table exists (v14)
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS chat_sessions(
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          title       TEXT,
          created_at  TEXT NOT NULL,
          archived_at TEXT,
          is_current  INTEGER DEFAULT 0
        )
      ''');
    } catch (_) {}
    // Ensure installments table exists (created on-demand in older versions)
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS installments(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          total_amount REAL NOT NULL,
          monthly_payment REAL NOT NULL,
          months_total INTEGER NOT NULL,
          months_paid INTEGER DEFAULT 0,
          interest_rate REAL DEFAULT 0,
          start_date TEXT NOT NULL,
          notes TEXT
        )
      ''');
    } catch (_) {}
    // Ensure category_rules table exists — user-defined auto-categorization rules
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS category_rules(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          keyword TEXT NOT NULL,
          category TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}
    // Ensure mood_log table exists — daily mood check-ins for behavioral correlation
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS mood_log(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          date TEXT NOT NULL UNIQUE,
          mood_score INTEGER NOT NULL,
          note TEXT
        )
      ''');
    } catch (_) {}

    // Data correction: fix any recurring entries that are expense categories
    // but were accidentally saved as is_expense = 0 (income)
    // This fixes entries like "Converge - Bida Internet" (Bills) marked as income
    try {
      await db.execute("""
        UPDATE recurring
        SET is_expense = 1
        WHERE category IN ('Bills','Food','Transportation','Education',
                           'Health','Shopping','Entertainment','Others')
        AND is_expense = 0
      """);
    } catch (_) {}

    // Ensure installment_plans table exists — for ShopeePayLater, GCash GLoan, etc.
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS installment_plans(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL,
          provider TEXT,
          total_amount REAL NOT NULL,
          monthly_payment REAL NOT NULL,
          months_total INTEGER NOT NULL,
          months_paid INTEGER DEFAULT 0,
          due_day INTEGER NOT NULL DEFAULT 5,
          interest_rate REAL,
          start_date TEXT NOT NULL,
          category TEXT DEFAULT 'Bills',
          notes TEXT,
          created_at TEXT,
          payment_schedule_json TEXT
        )
      ''');
    } catch (_) {}

    // Ensure installment_schedule table — per-period payment schedule
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS installment_schedule(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          plan_id INTEGER NOT NULL,
          period_index INTEGER NOT NULL,
          due_date TEXT NOT NULL,
          amount_due REAL NOT NULL,
          amount_paid REAL NOT NULL DEFAULT 0,
          credit_applied REAL NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'pending',
          updated_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    // Ensure installment_payments table — individual payment ledger
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS installment_payments(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          plan_id INTEGER NOT NULL,
          schedule_id INTEGER NOT NULL,
          amount REAL NOT NULL,
          payment_date TEXT NOT NULL,
          payment_method TEXT,
          notes TEXT,
          expense_id INTEGER,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    // Ensure recurring_candidates table — auto-detected subscription patterns
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS recurring_candidates(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          description TEXT NOT NULL,
          category TEXT NOT NULL,
          avg_amount REAL NOT NULL,
          frequency TEXT NOT NULL,
          last_seen TEXT NOT NULL,
          dismissed INTEGER DEFAULT 0,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    // Ensure conversation_summaries table — for token-efficient chat history
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS conversation_summaries(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          summary TEXT NOT NULL,
          message_count_at_summary INTEGER NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    // Ensure investments table — portfolio tracker (v15)
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS investments(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          ticker TEXT,
          shares_or_units REAL NOT NULL DEFAULT 0,
          buy_price REAL NOT NULL DEFAULT 0,
          current_price REAL NOT NULL DEFAULT 0,
          buy_date TEXT,
          notes TEXT
        )
      ''');
    } catch (_) {}

    // Ensure wallets table — cash on hand, GCash, Maya, bank balances
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS wallets(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          type TEXT NOT NULL DEFAULT 'cash',
          balance REAL NOT NULL DEFAULT 0,
          icon TEXT DEFAULT '💵',
          updated_at TEXT NOT NULL
        )
      ''');
      // Seed default wallets only on a truly fresh install (no user profile yet).
      // After logout, wallets are deleted and restored from Firestore on next
      // login — so we must NOT re-seed here or we'd overwrite the restored data.
      final existing = await db.query('wallets');
      final hasUser = await db.query('user_profile');
      if (existing.isEmpty && hasUser.isEmpty) {
        final now = DateTime.now().toIso8601String();
        await db.insert('wallets', {
          'name': 'Cash on Hand',
          'type': 'cash',
          'balance': 0.0,
          'icon': '💵',
          'updated_at': now
        });
        await db.insert('wallets', {
          'name': 'GCash',
          'type': 'ewallet',
          'balance': 0.0,
          'icon': '📱',
          'updated_at': now
        });
      }
    } catch (_) {}

    // One-time migration: set is_want=1 for Entertainment and Shopping expenses
    try {
      final wantMigrated = await db
          .query('settings', where: 'key = ?', whereArgs: ['is_want_migrated']);
      if (wantMigrated.isEmpty) {
        await db.execute("""
          UPDATE expenses
          SET is_want = 1
          WHERE category IN ('Entertainment', 'Shopping', 'Gaming', 'Clothing', 'Gifts', 'Travel')
          AND is_want = 0
        """);
        // Ensure Education is always Need — fix any wrongly tagged entries
        await db.execute("""
          UPDATE expenses
          SET is_want = 0
          WHERE category = 'Education'
        """);
        await db.insert(
            'settings', {'key': 'is_want_migrated', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}

    // One-time migration: strip generic AI item name prefixes
    // Cleans up names like "your jeepney fare for" → "Jeepney fare"
    // Runs once, gated by 'item_name_sanitized' flag.
    try {
      final sanitized = await db.query('settings',
          where: 'key = ?', whereArgs: ['item_name_sanitized']);
      if (sanitized.isEmpty) {
        // Strip leading: "your ", "my ", "the ", "a ", "an "
        // Strip trailing: " for [anything]"
        // Using SQLite CASE + SUBSTR — covers the most common patterns
        // Pattern 1: starts with "your "
        await db.execute("""
          UPDATE expenses
          SET item_name = TRIM(SUBSTR(item_name, 6))
          WHERE LOWER(SUBSTR(item_name, 1, 5)) = 'your '
        """);
        // Pattern 2: starts with "my "
        await db.execute("""
          UPDATE expenses
          SET item_name = TRIM(SUBSTR(item_name, 4))
          WHERE LOWER(SUBSTR(item_name, 1, 3)) = 'my '
        """);
        // Pattern 3: starts with "the "
        await db.execute("""
          UPDATE expenses
          SET item_name = TRIM(SUBSTR(item_name, 5))
          WHERE LOWER(SUBSTR(item_name, 1, 4)) = 'the '
        """);
        // Pattern 4: ends with " for" (trailing suffix)
        await db.execute("""
          UPDATE expenses
          SET item_name = TRIM(SUBSTR(item_name, 1, LENGTH(item_name) - 4))
          WHERE LOWER(SUBSTR(item_name, LENGTH(item_name) - 3)) = ' for'
        """);
        // Title-case first letter (SQLite: UPPER first char + rest)
        await db.execute("""
          UPDATE expenses
          SET item_name = UPPER(SUBSTR(item_name, 1, 1)) || SUBSTR(item_name, 2)
          WHERE LENGTH(item_name) > 0
            AND item_name != UPPER(SUBSTR(item_name, 1, 1)) || SUBSTR(item_name, 2)
        """);
        await db.insert(
            'settings', {'key': 'item_name_sanitized', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}
    // One-time fix: ensure Education expenses are always is_want=0 (Need)
    try {
      final eduFixed = await db.query('settings',
          where: 'key = ?', whereArgs: ['education_need_fixed']);
      if (eduFixed.isEmpty) {
        await db.execute("""
          UPDATE expenses SET is_want = 0 WHERE category = 'Education'
        """);
        await db.insert(
            'settings', {'key': 'education_need_fixed', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}
    try {
      final migrated = await db.query('settings',
          where: 'key = ?', whereArgs: ['installments_migrated']);
      if (migrated.isEmpty) {
        final oldItems = await db.query('installments');
        for (final item in oldItems) {
          final existing = await db.query('installment_plans',
              where: 'title = ? AND total_amount = ?',
              whereArgs: [item['name'], item['total_amount']],
              limit: 1);
          if (existing.isEmpty) {
            await db.insert('installment_plans', {
              'title': item['name'],
              'provider': null,
              'total_amount': item['total_amount'],
              'monthly_payment': item['monthly_payment'],
              'months_total': item['months_total'],
              'months_paid': item['months_paid'] ?? 0,
              'due_day': 5,
              'interest_rate': item['interest_rate'],
              'start_date': item['start_date'],
              'category': 'Bills',
              'notes': item['notes'],
              'created_at': DateTime.now().toIso8601String(),
            });
          }
        }
        await db.insert(
            'settings', {'key': 'installments_migrated', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}

    // Ensure insurance_policies table — insurance & government contributions tracker
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS insurance_policies(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          provider TEXT,
          type TEXT DEFAULT 'other',
          premium_amount REAL NOT NULL,
          frequency TEXT DEFAULT 'monthly',
          next_due_date TEXT,
          last_paid_date TEXT,
          notes TEXT,
          created_at TEXT
        )
      ''');
    } catch (_) {}

    // D-2: Ensure debt_payments table — individual payment history per debt
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS debt_payments(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          debt_id INTEGER NOT NULL,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          notes TEXT,
          expense_id INTEGER,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}

    // One-time cleanup: remove pre-fix duplicate expense entries.
    //
    // Before v2.9.38 the cross-session duplicate guard was too strict and
    // allowed the same item to be logged twice — once via AI chat and once
    // via screenshot import.  The strategy is: for each (item_name, amount,
    // date) group with exactly 2 rows where one is ai_generated=1 (chat) and
    // one is ai_generated=1 with notes LIKE 'Imported from%' (screenshot), keep
    // the imported one and delete the chat-logged duplicate.
    //
    // Also rounds any fractional recurring amounts (e.g. ₱68.538...) to 2dp
    // in the recurring table.
    try {
      final dupCleaned = await db.query('settings',
          where: 'key = ?', whereArgs: ['dup_cleanup_v2938']);
      if (dupCleaned.isEmpty) {
        // Find duplicate pairs: same item_name + amount + date, both ai_generated
        final dups = await db.rawQuery('''
          SELECT a.id AS chat_id
          FROM expenses a
          JOIN expenses b
            ON LOWER(a.item_name) = LOWER(b.item_name)
           AND ABS(a.amount - b.amount) < 0.01
           AND a.date = b.date
           AND a.id != b.id
          WHERE a.ai_generated = 1
            AND (a.notes = 'Logged via AI chat' OR a.notes IS NULL)
            AND b.ai_generated = 1
            AND b.notes LIKE 'Imported from%'
            AND a.deleted_at IS NULL
            AND b.deleted_at IS NULL
        ''');
        for (final row in dups) {
          final chatId = row['chat_id'] as int?;
          if (chatId != null) {
            await db.delete('expenses', where: 'id = ?', whereArgs: [chatId]);
          }
        }
        // Round fractional amounts in recurring table (e.g. 68.538461...)
        await db.execute('''
          UPDATE recurring
          SET amount = ROUND(amount, 2)
          WHERE amount != ROUND(amount, 2)
        ''');
        await db.insert(
            'settings', {'key': 'dup_cleanup_v2938', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}

    // v2.9.66 — second dedup pass: remove exact duplicates where same item,
    // amount, and date appear more than once regardless of source.
    // Keeps the entry with the highest id (most recent import wins).
    try {
      final dup2Done = await db.query('settings',
          where: 'key = ?', whereArgs: ['dup_cleanup_v2966']);
      if (dup2Done.isEmpty) {
        final dups2 = await db.rawQuery('''
          SELECT MIN(id) as old_id
          FROM expenses
          WHERE deleted_at IS NULL
          GROUP BY LOWER(item_name), ROUND(amount, 0), date
          HAVING COUNT(*) > 1
        ''');
        for (final row in dups2) {
          final oldId = row['old_id'] as int?;
          if (oldId != null) {
            await db.delete('expenses', where: 'id = ?', whereArgs: [oldId]);
          }
        }
        await db.insert(
            'settings', {'key': 'dup_cleanup_v2966', 'value': 'true'},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    } catch (_) {}

    // Ensure lto_vehicles table — LTO vehicle compliance & renewal tracking
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS lto_vehicles (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          nickname TEXT NOT NULL,
          plate_number TEXT NOT NULL,
          vehicle_type TEXT NOT NULL DEFAULT 'Car',
          weight_kg REAL NOT NULL DEFAULT 0,
          year_model INTEGER,
          notes TEXT,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}
    // Ensure net_worth_assets table — manual assets and liabilities for net worth tracker (v16)
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS net_worth_assets(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          value REAL NOT NULL,
          category TEXT NOT NULL,
          date TEXT NOT NULL
        )
      ''');
    } catch (_) {}
    // wallet_id / wallet_deducted -- link each expense to the wallet deduction
    // that occurred when it was logged (v17)
    await _addColumnIfMissing(db, 'expenses', 'wallet_id', 'INTEGER');
    await _addColumnIfMissing(
        db, 'expenses', 'wallet_deducted', 'REAL DEFAULT 0');
    // Ensure income_entry_history table -- audit log for individual income inserts/deletes (v17)
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS income_entry_history(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          income_id INTEGER,
          action TEXT NOT NULL,
          title TEXT,
          amount REAL,
          category TEXT,
          date TEXT,
          timestamp TEXT NOT NULL
        )
      ''');
    } catch (_) {}
    // Ensure tax_filings table -- records of filed BIR returns
    // Key is composite (deadline_date, period_label) so that two distinct BIR
    // forms that share a calendar date (e.g. Q1 2551Q and Annual ITR, both
    // Apr 15) each keep their own row without overwriting each other.
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tax_filings(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          period_label TEXT NOT NULL,
          deadline_date TEXT NOT NULL,
          filed_date TEXT,
          amount_paid REAL,
          reference_number TEXT,
          notes TEXT,
          UNIQUE(deadline_date, period_label)
        )
      ''');
    } catch (_) {}
    // Drop the old date-only unique index that caused same-date collisions and
    // replace it with the composite one.  Both operations are wrapped in try/catch
    // so they are no-ops when the index does not exist or already has the right form.
    try {
      await db.execute('DROP INDEX IF EXISTS idx_tax_filings_deadline');
    } catch (_) {}
    try {
      await db.execute('''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_tax_filings_date_label
        ON tax_filings(deadline_date, period_label)
      ''');
    } catch (_) {}
    // R-2 — recurring execution history log
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS recurring_log(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          recurring_id INTEGER NOT NULL,
          logged_date TEXT NOT NULL,
          amount REAL NOT NULL,
          expense_id INTEGER,
          skipped INTEGER DEFAULT 0,
          created_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}
    // N-3 — asset value history
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS asset_value_history(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          asset_id INTEGER NOT NULL,
          old_value REAL NOT NULL,
          new_value REAL NOT NULL,
          changed_at TEXT NOT NULL
        )
      ''');
    } catch (_) {}
  }

  /// Adds a column to [table] if it does not already exist.
  /// SQLite throws when you ALTER a table to add a column that is already
  /// present -- this helper swallows that specific error so callers stay safe.
  static Future<void> _addColumnIfMissing(
      Database db, String table, String column, String type) async {
    try {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
    } catch (_) {} // ignore: column already exists
  }

  static Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE expenses(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_name TEXT NOT NULL,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        time TEXT,
        payment_method TEXT DEFAULT 'Cash',
        shop_name TEXT,
        location TEXT,
        notes TEXT,
        ai_generated INTEGER DEFAULT 1,
        confidence_score REAL DEFAULT 1.0,
        updated_at TEXT,
        photo_path TEXT,
        is_want INTEGER DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE budgets(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category TEXT UNIQUE,
        amount REAL,
        is_percentage INTEGER DEFAULT 0,
        percentage_value REAL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE settings(
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE chat_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        role TEXT NOT NULL,
        message TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        session_id INTEGER
      )
    ''');
    await db.execute('''
      CREATE TABLE chat_sessions(
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        title       TEXT,
        created_at  TEXT NOT NULL,
        archived_at TEXT,
        is_current  INTEGER DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE user_profile(
        uid TEXT PRIMARY KEY,
        first_name TEXT,
        last_name TEXT,
        middle_name TEXT,
        email TEXT,
        birthdate TEXT,
        address TEXT,
        photo_url TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE savings_goals(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        target_amount REAL NOT NULL,
        current_amount REAL DEFAULT 0,
        start_date TEXT,
        deadline TEXT,
        icon TEXT DEFAULT 'savings',
        color INTEGER DEFAULT 4280391411,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE income(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        category TEXT DEFAULT 'Salary',
        date TEXT NOT NULL,
        is_recurring INTEGER DEFAULT 0,
        is_windfall INTEGER DEFAULT 0,
        notes TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE recurring(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        category TEXT NOT NULL,
        frequency TEXT DEFAULT 'monthly',
        next_date TEXT NOT NULL,
        is_expense INTEGER DEFAULT 1,
        notes TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE debts(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        person TEXT NOT NULL,
        amount REAL NOT NULL,
        paid_amount REAL DEFAULT 0,
        type TEXT DEFAULT 'owe',
        due_date TEXT,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE score_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        score INTEGER NOT NULL,
        date TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE scan_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        barcode TEXT NOT NULL,
        scanned_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE custom_categories(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        icon TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS wallet_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        wallet_id INTEGER NOT NULL,
        wallet_name TEXT NOT NULL,
        old_balance REAL NOT NULL,
        new_balance REAL NOT NULL,
        delta REAL NOT NULL,
        reason TEXT,
        source TEXT DEFAULT 'manual',
        timestamp TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS budget_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category TEXT NOT NULL,
        old_amount REAL,
        new_amount REAL,
        action TEXT DEFAULT 'set',
        source TEXT DEFAULT 'manual',
        timestamp TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS goal_contribution_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        goal_id INTEGER NOT NULL,
        goal_name TEXT NOT NULL,
        old_amount REAL NOT NULL,
        new_amount REAL NOT NULL,
        delta REAL NOT NULL,
        source TEXT DEFAULT 'manual',
        timestamp TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS income_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        old_amount REAL NOT NULL,
        new_amount REAL NOT NULL,
        delta REAL NOT NULL,
        source TEXT DEFAULT 'manual',
        timestamp TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS installments(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        total_amount REAL NOT NULL,
        monthly_payment REAL NOT NULL,
        months_total INTEGER NOT NULL,
        months_paid INTEGER DEFAULT 0,
        interest_rate REAL DEFAULT 0,
        start_date TEXT NOT NULL,
        notes TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS prices(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_name TEXT NOT NULL,
        store_name TEXT,
        price REAL NOT NULL,
        date TEXT NOT NULL,
        category TEXT,
        expense_id INTEGER,
        created_at TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS investments(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        ticker TEXT,
        shares_or_units REAL NOT NULL DEFAULT 0,
        buy_price REAL NOT NULL DEFAULT 0,
        current_price REAL NOT NULL DEFAULT 0,
        buy_date TEXT,
        notes TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS price_cache(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source TEXT NOT NULL,
        commodity TEXT NOT NULL,
        price_min REAL NOT NULL,
        price_max REAL NOT NULL,
        unit TEXT DEFAULT 'per liter',
        fetched_at TEXT NOT NULL,
        period_label TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tax_filings(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        period_label TEXT NOT NULL,
        deadline_date TEXT NOT NULL,
        filed_date TEXT,
        amount_paid REAL,
        reference_number TEXT,
        notes TEXT,
        UNIQUE(deadline_date, period_label)
      )
    ''');
    // E-3 — expense field-level edit audit trail
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_edit_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_id INTEGER NOT NULL,
        field_name TEXT NOT NULL,
        old_value TEXT,
        new_value TEXT,
        changed_by TEXT DEFAULT 'user',
        timestamp TEXT NOT NULL
      )
    ''');
    // E-2 — expense splits
    await db.execute('''
      CREATE TABLE IF NOT EXISTS expense_splits(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_id INTEGER NOT NULL,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        payment_method TEXT,
        notes TEXT
      )
    ''');
    // INV-1 — investment price history
    await db.execute('''
      CREATE TABLE IF NOT EXISTS investment_price_history(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        investment_id INTEGER NOT NULL,
        price REAL NOT NULL,
        recorded_at TEXT NOT NULL,
        source TEXT DEFAULT 'manual'
      )
    ''');
  }

  // ── EXPENSES ──────────────────────────────────────────────

  static Future<int> insertExpense(Map<String, dynamic> data) async {
    final db = await getDB();
    final toInsert = Map<String, dynamic>.from(data)..remove('id');

    // Validation
    if (!toInsert.containsKey('item_name') ||
        toInsert['item_name'] == null ||
        (toInsert['item_name'] as String).trim().isEmpty) {
      toInsert['item_name'] = toInsert['note'] ?? 'Expense';
    }
    final amount = (toInsert['amount'] as num?)?.toDouble() ?? 0;
    if (amount <= 0) throw Exception("Amount must be greater than zero.");

    // Category validation — allow any non-empty string (custom categories supported)
    if (toInsert['category'] == null ||
        (toInsert['category'] as String).trim().isEmpty) {
      toInsert['category'] = 'Others';
    }

    // Duplicate detection — prevents double-taps and re-imports
    // For AI/manual: same item+amount+date within same minute
    // For imports (CSV/bank): same amount+date+category (descriptions may vary slightly)
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final nowTime = DateTime.now().toIso8601String().substring(11, 19);
    final insertTime = toInsert['time'] as String? ?? nowTime;
    final isImport =
        (toInsert['notes'] as String? ?? '').startsWith('Imported from');

    if (isImport) {
      // For imports: block exact same amount+date+category (prevents re-importing same file)
      final existing = await db.rawQuery(
        "SELECT id FROM expenses WHERE amount = ? AND date = ? AND category = ? AND notes LIKE 'Imported from%' AND deleted_at IS NULL",
        [amount, toInsert['date'] ?? today, toInsert['category']],
      );
      if (existing.isNotEmpty) {
        return -1; // Duplicate import row — skip silently
      }
    } else {
      // For AI/manual: same item+amount+date within same minute
      final isAI = (toInsert['ai_generated'] as int? ?? 0) == 1;
      final compareLen = isAI ? 8 : 5;
      final checkTime = insertTime.length >= compareLen
          ? insertTime.substring(0, compareLen)
          : insertTime;
      final existing = await db.rawQuery(
        "SELECT id FROM expenses WHERE item_name = ? AND amount = ? AND date = ? AND substr(time, 1, $compareLen) = ? AND deleted_at IS NULL",
        [toInsert['item_name'], amount, toInsert['date'] ?? today, checkTime],
      );
      if (existing.isNotEmpty) {
        return -1; // True duplicate — skip silently
      }
    }

    // Always stamp updated_at on insert so the 90-second duplicate guard can
    // query it reliably in the AI action executor.
    toInsert['updated_at'] ??= DateTime.now().toIso8601String();

    final insertedId = await db.insert('expenses', toInsert,
        conflictAlgorithm: ConflictAlgorithm.replace);
    try {
      await CloudService.saveExpense(toInsert);
    } catch (_) {}

    // Round-Up Savings: auto-save spare change to first savings goal.
    // Only applies to today's expenses — backdated historical entries should
    // not affect the current savings goal balance.
    try {
      final roundUpEnabled = await getSetting('round_up_savings');
      final expDate = toInsert['date'] as String? ?? '';
      final todayDate = DateTime.now().toIso8601String().substring(0, 10);
      final isToday = expDate.startsWith(todayDate);
      if (roundUpEnabled != 'false' && isToday) {
        final roundTo = 10.0; // Round to nearest ₱10
        final remainder = amount % roundTo;
        if (remainder > 0) {
          final roundUp = roundTo - remainder;
          // Add to first active savings goal
          final goals = await getGoals();
          final activeGoal = goals
              .where((g) =>
                  (g['current_amount'] as num) < (g['target_amount'] as num))
              .firstOrNull;
          if (activeGoal != null) {
            final newAmount =
                ((activeGoal['current_amount'] as num).toDouble() + roundUp)
                    .clamp(
                        0.0, (activeGoal['target_amount'] as num).toDouble());
            await updateGoal({...activeGoal, 'current_amount': newAmount});
            // Store round-up info on the expense row using the returned ID directly
            try {
              await db.update(
                'expenses',
                {
                  'round_up_goal_id': activeGoal['id'],
                  'round_up_amount': roundUp,
                },
                where: 'id = ?',
                whereArgs: [insertedId],
              );
            } catch (_) {}
          }
        }
      }
    } catch (_) {}

    // P-2: Check for price spike vs last recorded price for this item
    try {
      final itemName = (toInsert['item_name'] as String? ?? '').trim();
      final newAmount = (toInsert['amount'] as num?)?.toDouble() ?? 0;
      final qty = (toInsert['quantity'] as num?)?.toDouble() ?? 1;
      final newUnitPrice = qty > 0 ? newAmount / qty : newAmount;
      if (itemName.isNotEmpty && newUnitPrice > 0 && !kIsWeb) {
        // Find last recorded expense with the same item name (excluding current)
        final prior = await db.rawQuery(
          "SELECT amount, quantity FROM expenses WHERE item_name = ? AND deleted_at IS NULL ORDER BY date DESC, id DESC LIMIT 1",
          [itemName],
        );
        if (prior.isNotEmpty) {
          final priorAmount = (prior.first['amount'] as num?)?.toDouble() ?? 0;
          final priorQty = (prior.first['quantity'] as num?)?.toDouble() ?? 1;
          final priorUnitPrice =
              priorQty > 0 ? priorAmount / priorQty : priorAmount;
          if (priorUnitPrice > 0 && newUnitPrice > priorUnitPrice) {
            final pct = (newUnitPrice - priorUnitPrice) / priorUnitPrice * 100;
            final thresholdStr = await getSetting('price_alert_threshold');
            final threshold = double.tryParse(thresholdStr ?? '') ?? 15.0;
            if (pct >= threshold) {
              try {
                await NotificationService.showPriceSpikeAlert(
                  itemName: itemName,
                  oldPrice: priorUnitPrice,
                  newPrice: newUnitPrice,
                  pctIncrease: pct,
                );
              } catch (_) {}
            }
          }
        }
      }
    } catch (_) {}

    fireEvent(AppEvent.expenseChanged);
    return insertedId;
  }

  static Future<void> updateExpense(Expense expense) async {
    final db = await getDB();
    // E-3: compare each tracked field to current value and log changes
    final trackedFields = [
      'item_name',
      'amount',
      'category',
      'date',
      'payment_method',
      'notes'
    ];
    try {
      final existing = await db.query('expenses',
          where: 'id = ?', whereArgs: [expense.id], limit: 1);
      if (existing.isNotEmpty) {
        final old = existing.first;
        final newMap = expense.toMap();
        final now = DateTime.now().toIso8601String();
        for (final field in trackedFields) {
          final oldVal = old[field]?.toString();
          final newVal = newMap[field]?.toString();
          if (oldVal != newVal) {
            await db.insert('expense_edit_history', {
              'expense_id': expense.id,
              'field_name': field,
              'old_value': oldVal,
              'new_value': newVal,
              'changed_by': 'user',
              'timestamp': now,
            });
          }
        }
      }
    } catch (_) {}
    final data = expense.toMap()
      ..['updated_at'] = DateTime.now().toIso8601String();
    await db.update('expenses', data, where: 'id = ?', whereArgs: [expense.id]);
    CloudService.pushDoc('expenses', data);
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<void> deleteExpense(int id) async {
    final db = await getDB();
    // Check if this expense had a wallet deduction and reverse it
    final rows = await db.query('expenses', where: 'id = ?', whereArgs: [id]);
    if (rows.isNotEmpty) {
      final walletId = rows.first['wallet_id'] as int?;
      final deducted = (rows.first['wallet_deducted'] as num?)?.toDouble() ?? 0;
      if (walletId != null && deducted > 0) {
        final wallets =
            await db.query('wallets', where: 'id = ?', whereArgs: [walletId]);
        if (wallets.isNotEmpty) {
          final currentBalance = (wallets.first['balance'] as num).toDouble();
          final itemName = rows.first['item_name'] as String? ?? 'expense';
          await setWalletBalance(walletId, currentBalance + deducted,
              reason: 'Expense deleted: $itemName', source: 'delete_reversal');
        }
      }
      // Reverse round-up contribution if this expense triggered one
      try {
        final goalId = rows.first['round_up_goal_id'] as int?;
        final roundUpAmt =
            (rows.first['round_up_amount'] as num?)?.toDouble() ?? 0.0;
        if (goalId != null && roundUpAmt > 0) {
          final goalRows = await db.query('savings_goals',
              where: 'id = ?', whereArgs: [goalId], limit: 1);
          if (goalRows.isNotEmpty) {
            final currentAmt =
                (goalRows.first['current_amount'] as num).toDouble();
            final reversedAmt =
                (currentAmt - roundUpAmt).clamp(0.0, double.maxFinite);
            await updateGoal({...goalRows.first, 'current_amount': reversedAmt},
                source: 'reversal');
          }
        }
      } catch (_) {}
    }
    // Soft-delete: mark deleted_at instead of physical removal.
    // Cloud delete is deferred to purgeExpense so a restore can re-push.
    await db.rawUpdate(
        "UPDATE expenses SET deleted_at = datetime('now') WHERE id = ?", [id]);
    // Delete orphaned edit-history and split rows immediately (no restore needed)
    try {
      await db.delete('expense_edit_history',
          where: 'expense_id = ?', whereArgs: [id]);
    } catch (_) {}
    try {
      await db
          .delete('expense_splits', where: 'expense_id = ?', whereArgs: [id]);
    } catch (_) {}
    fireEvent(AppEvent.expenseChanged);
  }

  /// Records that [expenseId] caused a deduction of [deductedAmount] from
  /// [walletId].  Stored in the new wallet_id / wallet_deducted columns so
  /// deleteExpense() can reverse the deduction automatically.
  static Future<void> linkExpenseToWallet(
      int expenseId, int walletId, double deductedAmount) async {
    final db = await getDB();
    await db.update(
        'expenses', {'wallet_id': walletId, 'wallet_deducted': deductedAmount},
        where: 'id = ?', whereArgs: [expenseId]);
  }

  /// Physically deletes a soft-deleted expense row (Recycle Bin "Purge").
  /// Also fires the cloud delete here, now that the row is truly gone.
  static Future<void> purgeExpense(int id) async {
    final db = await getDB();
    await db.delete('expenses',
        where: 'id = ? AND deleted_at IS NOT NULL', whereArgs: [id]);
    CloudService.deleteDoc('expenses', id);
    fireEvent(AppEvent.expenseChanged);
  }

  /// Restores a soft-deleted expense (sets deleted_at = NULL).
  /// Re-applies wallet deduction and round-up contribution so that a
  /// delete–restore cycle leaves financial state intact.
  /// Re-pushes to cloud so other devices regain the record.
  static Future<void> restoreExpense(int id) async {
    final db = await getDB();
    await db
        .rawUpdate("UPDATE expenses SET deleted_at = NULL WHERE id = ?", [id]);
    final rows =
        await db.query('expenses', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isNotEmpty) {
      // Re-apply wallet deduction
      final walletId = rows.first['wallet_id'] as int?;
      final deducted = (rows.first['wallet_deducted'] as num?)?.toDouble() ?? 0;
      if (walletId != null && deducted > 0) {
        final wallets =
            await db.query('wallets', where: 'id = ?', whereArgs: [walletId]);
        if (wallets.isNotEmpty) {
          final currentBalance = (wallets.first['balance'] as num).toDouble();
          final itemName = rows.first['item_name'] as String? ?? 'expense';
          await setWalletBalance(walletId, currentBalance - deducted,
              reason: 'Expense restored: $itemName', source: 'restore_redebit');
        }
      }
      // Re-apply round-up contribution
      try {
        final goalId = rows.first['round_up_goal_id'] as int?;
        final roundUpAmt =
            (rows.first['round_up_amount'] as num?)?.toDouble() ?? 0.0;
        if (goalId != null && roundUpAmt > 0) {
          final goalRows = await db.query('savings_goals',
              where: 'id = ?', whereArgs: [goalId], limit: 1);
          if (goalRows.isNotEmpty) {
            final currentAmt =
                (goalRows.first['current_amount'] as num).toDouble();
            final target = (goalRows.first['target_amount'] as num).toDouble();
            final restoredAmt = (currentAmt + roundUpAmt).clamp(0.0, target);
            await updateGoal({...goalRows.first, 'current_amount': restoredAmt},
                source: 'restore_roundup');
          }
        }
      } catch (_) {}
      CloudService.pushDoc('expenses', rows.first);
    }
    fireEvent(AppEvent.expenseChanged);
  }

  /// Returns soft-deleted expenses (recycle bin contents).
  static Future<List<Expense>> getDeletedExpenses() async {
    final db = await getDB();
    final maps = await db.query('expenses',
        where: 'deleted_at IS NOT NULL', orderBy: 'deleted_at DESC');
    return maps.map((m) => Expense.fromMap(m)).toList();
  }

  /// Auto-purge entries deleted more than 30 days ago (called on startup).
  static Future<void> purgeExpiredDeletedExpenses() async {
    final db = await getDB();
    // Fetch IDs before deleting so we can tombstone them in the cloud
    final rows = await db.rawQuery(
        "SELECT id FROM expenses WHERE deleted_at IS NOT NULL AND deleted_at < datetime('now', '-30 days')");
    for (final row in rows) {
      final id = row['id'] as int;
      await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
      CloudService.deleteDoc('expenses', id);
    }
  }

  static Future<List<Expense>> getExpenses(
      {String? month, String? startDate, String? endDate}) async {
    final db = await getDB();
    List<Map<String, dynamic>> maps;
    if (month != null) {
      maps = await db.query('expenses',
          where: "date LIKE ? AND deleted_at IS NULL",
          whereArgs: ['$month%'],
          orderBy: 'date DESC, COALESCE(updated_at, date) DESC, id DESC');
    } else if (startDate != null && endDate != null) {
      maps = await db.query('expenses',
          where: "date >= ? AND date <= ? AND deleted_at IS NULL",
          whereArgs: [startDate, endDate],
          orderBy: 'date DESC, COALESCE(updated_at, date) DESC, id DESC');
    } else if (startDate != null) {
      maps = await db.query('expenses',
          where: "date >= ? AND deleted_at IS NULL",
          whereArgs: [startDate],
          orderBy: 'date DESC, COALESCE(updated_at, date) DESC, id DESC');
    } else {
      maps = await db.query('expenses',
          where: 'deleted_at IS NULL',
          orderBy: 'date DESC, COALESCE(updated_at, date) DESC, id DESC');
    }
    return maps.map((m) => Expense.fromMap(m)).toList();
  }

  static Future<double> getTotalSpent({String? month}) async {
    final expenses = await getExpenses(month: month);
    return expenses.fold<double>(0.0, (sum, e) => sum + e.amount);
  }

  /// Feature #3: Get consecutive days with logged expenses (streak counter)
  /// Returns the current streak starting from today backwards
  static Future<int> getLoggingStreak() async {
    final expenses = await getExpenses();
    if (expenses.isEmpty) return 0;

    final now = DateTime.now();
    final uniqueDates =
        expenses.map((e) => e.date.substring(0, 10)).toSet().toList();

    int streak = 0;
    for (int dayOffset = 0; dayOffset < 365; dayOffset++) {
      final checkDate = DateTime(now.year, now.month, now.day - dayOffset)
          .toIso8601String()
          .substring(0, 10);
      if (uniqueDates.contains(checkDate)) {
        streak++;
      } else {
        break; // streak broken
      }
    }
    return streak;
  }

  /// Returns the number of distinct expense records for a given YYYY-MM month.
  /// Used to guard velocity/comparison alerts so a near-empty month (< 5 expenses)
  /// doesn't produce a misleading spike percentage.
  static Future<int> getExpenseCountForMonth(String month) async {
    final db = await getDB();
    final result = await db.rawQuery(
        'SELECT COUNT(*) as c FROM expenses WHERE date LIKE ? AND deleted_at IS NULL',
        ['$month%']);
    return (result.first['c'] as int? ?? 0);
  }

  /// Returns the historically most-frequent category for a given item name.
  /// Used by the auto-categorization evidence threshold: if an item has been
  /// logged ≥[minCount] times and one category accounts for ≥[minRatio] of
  /// those entries, return that category so the AI's suggestion can be
  /// overridden with the user's established pattern.
  ///
  /// Returns null if there is insufficient evidence (fewer entries or no
  /// dominant category), leaving the AI's own suggestion in place.
  static Future<String?> getMostFrequentCategoryForItem(
    String itemName, {
    int minCount = 3,
    double minRatio = 0.60,
  }) async {
    if (itemName.trim().isEmpty) return null;
    final db = await getDB();
    // Count occurrences per category for this item name (case-insensitive)
    final rows = await db.rawQuery('''
      SELECT category, COUNT(*) AS cnt
      FROM expenses
      WHERE LOWER(item_name) = LOWER(?)
        AND item_name IS NOT NULL AND item_name != ''
        AND deleted_at IS NULL
      GROUP BY category
      ORDER BY cnt DESC
      LIMIT 5
    ''', [itemName.trim()]);
    if (rows.isEmpty) return null;
    final total = rows.fold<int>(0, (s, r) => s + (r['cnt'] as int));
    if (total < minCount) return null;
    final topCat = rows.first['category'] as String?;
    final topCnt = rows.first['cnt'] as int;
    if (topCat == null || topCat.isEmpty) return null;
    if (topCnt / total < minRatio) return null;
    return topCat;
  }

  /// Returns up to [limit] autocomplete suggestions matching the given prefix.
  ///
  /// Each result contains the most-recent values for that item:  ///   { 'item_name', 'amount', 'category', 'payment_method', 'shop_name', 'is_want', 'count' }
  ///
  /// Sorted by frequency (most-logged first), then alphabetically.
  /// Used by the manual entry form to suggest past items as the user types.
  static Future<List<Map<String, dynamic>>> getSuggestionsForItem(
    String prefix, {
    int limit = 5,
  }) async {
    if (prefix.trim().isEmpty) return [];
    final db = await getDB();
    // Group by item_name (case-insensitive), pick the most recent row's details,
    // and sort by how often it's been logged (frequency = most useful first).
    final results = await db.rawQuery('''
      SELECT
        item_name,
        amount,
        category,
        payment_method,
        shop_name,
        is_want,
        COUNT(*) as freq
      FROM expenses
      WHERE LOWER(item_name) LIKE LOWER(?)
        AND item_name IS NOT NULL
        AND item_name != ''
        AND deleted_at IS NULL
      GROUP BY LOWER(item_name)
      ORDER BY freq DESC, item_name ASC
      LIMIT ?
    ''', ['${prefix.trim()}%', limit]);
    // Also do a contains-match for items that don't start with the prefix
    // but contain it (e.g. typing "pork" suggests "Sinigang sa Pork")
    if (results.length < limit) {
      final contains = await db.rawQuery('''
        SELECT
          item_name,
          amount,
          category,
          payment_method,
          shop_name,
          is_want,
          COUNT(*) as freq
        FROM expenses
        WHERE LOWER(item_name) LIKE LOWER(?)
          AND LOWER(item_name) NOT LIKE LOWER(?)
          AND item_name IS NOT NULL
          AND item_name != ''
          AND deleted_at IS NULL
        GROUP BY LOWER(item_name)
        ORDER BY freq DESC, item_name ASC
        LIMIT ?
      ''', ['%${prefix.trim()}%', '${prefix.trim()}%', limit - results.length]);
      return [...results, ...contains];
    }
    return results;
  }

  /// Returns up to [limit] distinct shop names matching [prefix] — used for
  /// shop name autocomplete in the manual expense entry form.
  static Future<List<String>> getDistinctShopNames(String prefix,
      {int limit = 5}) async {
    if (prefix.trim().isEmpty) return [];
    final db = await getDB();
    final results = await db.rawQuery('''
      SELECT DISTINCT shop_name
      FROM expenses
      WHERE LOWER(shop_name) LIKE LOWER(?)
        AND shop_name IS NOT NULL
        AND shop_name != ''
        AND deleted_at IS NULL
      ORDER BY shop_name ASC
      LIMIT ?
    ''', ['${prefix.trim()}%', limit]);
    return results.map((r) => r['shop_name'] as String).toList();
  }

  static Future<int> getExpenseCount() async {
    final db = await getDB();
    final result = await db.rawQuery(
        'SELECT COUNT(*) as count FROM expenses WHERE deleted_at IS NULL');
    return (result.first['count'] as int?) ?? 0;
  }

  static Future<List<Expense>> getExpensesByCategory(String category,
      {String? month}) async {
    final db = await getDB();
    final maps = month != null
        ? await db.query('expenses',
            where: 'category = ? AND date LIKE ? AND deleted_at IS NULL',
            whereArgs: [category, '$month%'],
            orderBy: 'date DESC')
        : await db.query('expenses',
            where: 'category = ? AND deleted_at IS NULL',
            whereArgs: [category],
            orderBy: 'date DESC');
    return maps.map((m) => Expense.fromMap(m)).toList();
  }

  // ── BUDGETS ───────────────────────────────────────────────

  static Future<void> setBudget(String category, double amount,
      {bool isPercentage = false,
      double percentageValue = 0,
      String source = 'manual',
      String period = 'monthly'}) async {
    // Allow any non-empty category (custom categories supported)
    final validCategory = category.trim().isEmpty ? 'Others' : category.trim();
    final db = await getDB();

    // Read old budget before replacing (for history log)
    final before = await db.query('budgets',
        where: 'category = ?', whereArgs: [validCategory], limit: 1);
    final oldAmount =
        before.isNotEmpty ? (before.first['amount'] as num?)?.toDouble() : null;

    await db.insert(
        'budgets',
        {
          'category': validCategory,
          'amount': amount,
          'is_percentage': isPercentage ? 1 : 0,
          'percentage_value': percentageValue,
          'period': period,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);

    // Log to budget_history
    try {
      await db.insert('budget_history', {
        'category': validCategory,
        'old_amount': oldAmount,
        'new_amount': amount,
        'action': 'set',
        'source': source,
        'timestamp': DateTime.now().toIso8601String(),
      });
    } catch (_) {}

    final rows = await db
        .query('budgets', where: 'category = ?', whereArgs: [validCategory]);
    if (rows.isNotEmpty) CloudService.pushDoc('budgets', rows.first);
    fireEvent(AppEvent.budgetChanged);
  }

  static Future<List<Budget>> getBudgets() async {
    final db = await getDB();
    final maps = await db.query('budgets');
    return maps.map((m) => Budget.fromMap(m)).toList();
  }

  // ── BUDGET ROLLOVER ────────────────────────────────────────────────────────

  /// Returns the rollover setting for a category (true = carry underspend forward).
  static Future<bool> getBudgetRollover(String category) async {
    final val = await getSetting('budget_rollover_${category.toLowerCase()}');
    return val == 'true';
  }

  static Future<void> setBudgetRollover(String category, bool enabled) async {
    await setSetting('budget_rollover_${category.toLowerCase()}',
        enabled ? 'true' : 'false');
  }

  /// Returns the rollover credit for a category (underspent from last month).
  static Future<double> getBudgetRolloverCredit(String category) async {
    final val =
        await getSetting('budget_rollover_credit_${category.toLowerCase()}');
    return double.tryParse(val ?? '') ?? 0.0;
  }

  static Future<void> setBudgetRolloverCredit(
      String category, double credit) async {
    await setSetting('budget_rollover_credit_${category.toLowerCase()}',
        credit.toStringAsFixed(2));
  }

  /// Called at the start of a new month — applies rollover credits for categories
  /// where rollover is enabled. Adds underspent amount to effective budget for
  /// the new month by storing it as a credit in settings.
  static Future<void> applyMonthlyRollover(String previousMonth) async {
    try {
      final budgets = await getBudgets();
      final db = await getDB();
      for (final b in budgets) {
        final enabled = await getBudgetRollover(b.category);
        if (!enabled || b.amount <= 0) continue;
        // Sum expenses in previous month for this category
        final result = await db.rawQuery(
          '''SELECT COALESCE(SUM(amount),0) as total FROM expenses
             WHERE category = ? AND date LIKE ? AND deleted_at IS NULL''',
          [b.category, '$previousMonth%'],
        );
        final spent = (result.first['total'] as num?)?.toDouble() ?? 0.0;
        final underspent = b.amount - spent;
        if (underspent > 0) {
          // Add to existing rollover credit (can accumulate over months)
          final existing = await getBudgetRolloverCredit(b.category);
          await setBudgetRolloverCredit(b.category, existing + underspent);
        } else {
          // Overspent — clear any accumulated credit
          await setBudgetRolloverCredit(b.category, 0);
        }
      }
      // Record that rollover was applied for this month
      await setSetting('rollover_applied_month', previousMonth);
    } catch (_) {}
  }

  static Future<void> deleteBudget(String category) async {
    final db = await getDB();
    final rows =
        await db.query('budgets', where: 'category = ?', whereArgs: [category]);
    if (rows.isNotEmpty)
      CloudService.deleteDoc('budgets', rows.first['id'] as int);
    // Log deletion to budget_history
    try {
      final oldAmount =
          rows.isNotEmpty ? (rows.first['amount'] as num?)?.toDouble() : null;
      await db.insert('budget_history', {
        'category': category,
        'old_amount': oldAmount,
        'new_amount': null,
        'action': 'delete',
        'source': 'manual',
        'timestamp': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
    await db.delete('budgets', where: 'category = ?', whereArgs: [category]);
    fireEvent(AppEvent.budgetChanged);
  }

  // ── CUSTOM CATEGORIES ─────────────────────────────────────

  static Future<void> insertCustomCategory(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('custom_categories', data,
        conflictAlgorithm: ConflictAlgorithm.ignore);
    if (id > 0) CloudService.pushDoc('custom_categories', {...data, 'id': id});
    CategoryService.invalidate();
  }

  static Future<void> updateCustomCategory(int id, String newName) async {
    final db = await getDB();
    await db.update('custom_categories', {'name': newName},
        where: 'id = ?', whereArgs: [id]);
    CloudService.pushDoc('custom_categories', {'id': id, 'name': newName});
    CategoryService.invalidate();
  }

  static Future<void> deleteCustomCategory(int id) async {
    final db = await getDB();
    await db.delete('custom_categories', where: 'id = ?', whereArgs: [id]);
    CloudService.deleteDoc('custom_categories', id);
    CategoryService.invalidate();
  }

  static Future<List<Map<String, dynamic>>> getCustomCategories() async {
    final db = await getDB();
    return db.query('custom_categories', orderBy: 'name ASC');
  }

  /// Rename all expenses in a category (used when renaming/deleting custom cats)
  static Future<void> renameExpenseCategory(
      String oldName, String newName) async {
    final db = await getDB();
    await db.update('expenses', {'category': newName},
        where: 'category = ?', whereArgs: [oldName]);
    // Push all affected expenses to Firestore
    try {
      final affected = await db
          .query('expenses', where: 'category = ?', whereArgs: [newName]);
      for (final e in affected) {
        CloudService.pushDoc('expenses', e);
      }
    } catch (_) {}
    fireEvent(AppEvent.expenseChanged);
  }

  // ── CATEGORY RULES ────────────────────────────────────────

  /// Insert a new keyword → category rule.
  static Future<void> insertCategoryRule(
      String keyword, String category) async {
    final db = await getDB();
    final id = await db.insert(
      'category_rules',
      {
        'keyword': keyword.trim().toLowerCase(),
        'category': category,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (id > 0) {
      try {
        CloudService.pushDoc('category_rules', {
          'id': id,
          'keyword': keyword.trim().toLowerCase(),
          'category': category,
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (_) {}
    }
  }

  static Future<void> deleteCategoryRule(int id) async {
    final db = await getDB();
    await db.delete('category_rules', where: 'id = ?', whereArgs: [id]);
    try {
      CloudService.deleteDoc('category_rules', id);
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> getCategoryRules() async {
    final db = await getDB();
    return db.query('category_rules', orderBy: 'keyword ASC');
  }

  /// Apply user-defined rules to a raw description/item name.
  /// Returns the matched category, or null if no rule matches.
  static Future<String?> applyRules(String text) async {
    final rules = await getCategoryRules();
    if (rules.isEmpty) return null;
    final lower = text.toLowerCase();
    for (final r in rules) {
      final kw = (r['keyword'] as String).toLowerCase();
      if (lower.contains(kw)) return r['category'] as String;
    }
    return null;
  }

  // ── MOOD LOG ──────────────────────────────────────────────

  /// Save or update today's mood score (1–5). One entry per day.
  static Future<void> saveMood(int score, {String? note}) async {
    final db = await getDB();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    await db.insert(
      'mood_log',
      {'date': today, 'mood_score': score, 'note': note},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Get today's mood entry, or null if not logged yet.
  static Future<Map<String, dynamic>?> getTodayMood() async {
    final db = await getDB();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final rows = await db.query('mood_log',
        where: 'date = ?', whereArgs: [today], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// Get mood log for the last N days.
  static Future<List<Map<String, dynamic>>> getMoodHistory(
      {int days = 30}) async {
    final db = await getDB();
    final since = DateTime.now()
        .subtract(Duration(days: days))
        .toIso8601String()
        .substring(0, 10);
    return db.query('mood_log',
        where: 'date >= ?', whereArgs: [since], orderBy: 'date ASC');
  }

  // ── SETTINGS ──────────────────────────────────────────────

  static Future<void> setSetting(String key, String value) async {
    final db = await getDB();
    await db.insert('settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Alias for [setSetting] — preferred name in feature modules.
  static Future<void> saveSetting(String key, String value) =>
      setSetting(key, value);

  static Future<String?> getSetting(String key) async {
    final db = await getDB();
    final maps = await db.query('settings', where: 'key = ?', whereArgs: [key]);
    if (maps.isEmpty) return null;
    return maps.first['value'] as String?;
  }

  static Future<double> getMonthlyIncome() async {
    final val = await getSetting('monthly_income');
    return double.tryParse(val ?? '') ?? 0.0;
  }

  /// Set monthly income and log the change to income_history.
  static Future<void> setMonthlyIncome(double newAmount,
      {String source = 'manual'}) async {
    final oldAmount = await getMonthlyIncome();
    await setSetting('monthly_income', newAmount.toString());
    final delta = newAmount - oldAmount;
    if (delta != 0) {
      try {
        final db = await getDB();
        await db.insert('income_history', {
          'old_amount': oldAmount,
          'new_amount': newAmount,
          'delta': delta,
          'source': source,
          'timestamp': DateTime.now().toIso8601String(),
        });
      } catch (_) {}
    }
    fireEvent(AppEvent.incomeChanged);
  }

  static Future<double> getDailyLimit() async {
    final val = await getSetting('daily_limit');
    return double.tryParse(val ?? '') ?? 0.0;
  }

  static Future<void> setDailyLimit(double limit) async {
    await setSetting('daily_limit', limit.toString());
  }

  // ── SPENDING LIMITS (multi-period, unified) ──────────────────────────────
  // Keys: limit_daily, limit_weekly, limit_monthly, limit_yearly
  // 0 or null = not set (disabled). Each period is independently optional.
  // Migrates legacy 'daily_limit', 'spending_challenge', 'spending_limit_amount'.

  static const _limitPeriods = ['daily', 'weekly', 'monthly', 'yearly'];

  static Future<double> getLimitForPeriod(String period) async {
    if (period == 'daily') {
      final newVal = await getSetting('limit_daily');
      if (newVal == null) {
        final legacy =
            double.tryParse(await getSetting('daily_limit') ?? '') ?? 0;
        await setSetting('limit_daily', legacy.toString());
        return legacy;
      }
      return double.tryParse(newVal) ?? 0;
    }
    if (period == 'monthly') {
      final newVal = await getSetting('limit_monthly');
      if (newVal == null) {
        final challenge =
            double.tryParse(await getSetting('spending_challenge') ?? '') ?? 0;
        final limitAmt =
            double.tryParse(await getSetting('spending_limit_amount') ?? '') ??
                0;
        final v = challenge > 0 ? challenge : limitAmt;
        await setSetting('limit_monthly', v.toString());
        return v;
      }
      return double.tryParse(newVal) ?? 0;
    }
    return double.tryParse(await getSetting('limit_$period') ?? '') ?? 0;
  }

  static Future<void> setLimitForPeriod(String period, double amount) async {
    await setSetting('limit_$period', amount.toString());
  }

  static Future<Map<String, double>> getAllLimits() async {
    final results = <String, double>{};
    for (final p in _limitPeriods) {
      results[p] = await getLimitForPeriod(p);
    }
    return results;
  }

  // Keep legacy getters so existing call sites compile during migration
  static Future<double> getSpendingLimit() => getLimitForPeriod('monthly');
  static Future<void> setSpendingLimit(double v) =>
      setLimitForPeriod('monthly', v);
  static Future<String> getSpendingLimitPeriod() async => 'monthly';
  static Future<void> setSpendingLimitPeriod(String p) async {}

  /// Returns total spent within a given period window.
  static Future<double> getSpentInPeriod(String period) async {
    final db = await getDB();
    final now = DateTime.now();
    String whereClause;
    switch (period) {
      case 'daily':
        final today = now.toIso8601String().substring(0, 10);
        whereClause = "date = '$today'";
        break;
      case 'weekly':
        final weekStart = now
            .subtract(Duration(days: now.weekday - 1))
            .toIso8601String()
            .substring(0, 10);
        whereClause = "date >= '$weekStart'";
        break;
      case 'yearly':
        whereClause = "date LIKE '${now.year}%'";
        break;
      case 'monthly':
      default:
        final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
        whereClause = "date LIKE '$monthKey%'";
        break;
    }
    final result = await db.rawQuery(
        'SELECT COALESCE(SUM(amount), 0) as total FROM expenses WHERE $whereClause AND deleted_at IS NULL');
    return (result.first['total'] as num?)?.toDouble() ?? 0.0;
  }

  static Future<Map<String, double>> getAllSpent() async {
    final results = <String, double>{};
    for (final p in _limitPeriods) {
      results[p] = await getSpentInPeriod(p);
    }
    return results;
  }

  /// Returns the "tightest" active spending limit across all periods —
  /// the one that constrains the user the most relative to elapsed time.
  /// Used for FHS lightweight Spending Restraint component.
  ///
  /// Priority: daily (most constrained) → weekly → monthly → yearly
  /// Returns 0 if no limits are set.
  static Future<Map<String, dynamic>> getTightestLimit() async {
    final limits = await getAllLimits();
    for (final period in ['daily', 'weekly', 'monthly', 'yearly']) {
      final lim = limits[period] ?? 0;
      if (lim > 0) {
        final spent = await getSpentInPeriod(period);
        return {'limit': lim, 'spent': spent, 'period': period};
      }
    }
    return {'limit': 0.0, 'spent': 0.0, 'period': 'monthly'};
  }

  /// Default: true for existing users (backward-compatible), false for new users.
  static Future<bool> getIncomeWalletMode() async {
    final val = await getSetting('income_wallet_mode');
    if (val == null) {
      // Auto-detect: if user has any income records or non-zero wallets, default on
      final incomeCount =
          await _db?.rawQuery('SELECT COUNT(*) as c FROM income') ?? [];
      final count =
          incomeCount.isNotEmpty ? (incomeCount.first['c'] as int? ?? 0) : 0;
      return count > 0;
    }
    return val == 'true';
  }

  static Future<void> setIncomeWalletMode(bool enabled) async {
    await setSetting('income_wallet_mode', enabled ? 'true' : 'false');
  }

  /// Returns total remaining balance across all installments
  static Future<double> getInstallmentsRemainingTotal() async {
    try {
      final db = await getDB();
      final rows = await db.query('installments');
      double total = 0;
      for (final r in rows) {
        final monthsTotal = (r['months_total'] as int? ?? 0);
        final monthsPaid = (r['months_paid'] as int? ?? 0);
        final monthlyPayment = (r['monthly_payment'] as num? ?? 0).toDouble();
        final remaining = (monthsTotal - monthsPaid).clamp(0, monthsTotal);
        total += remaining * monthlyPayment;
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  // ── CHAT HISTORY ──────────────────────────────────────────

  static Future<void> saveChatMessage({
    required String role,
    required String message,
    int? sessionId,
  }) async {
    final db = await getDB();
    // Resolve session_id — use provided, or look up current session
    int? resolvedSessionId = sessionId;
    if (resolvedSessionId == null) {
      try {
        final current =
            await db.query('chat_sessions', where: 'is_current = 1', limit: 1);
        if (current.isNotEmpty) {
          resolvedSessionId = current.first['id'] as int?;
        } else {
          // No current session — create one
          resolvedSessionId = await _createSession(db);
        }
      } catch (_) {}
    }
    await db.insert('chat_history', {
      'role': role,
      'message': message,
      'timestamp': DateTime.now().toIso8601String(),
      if (resolvedSessionId != null) 'session_id': resolvedSessionId,
    });
  }

  /// Create a new active chat session, marking all others as not current.
  /// Returns the new session's id.
  static Future<int> createNewChatSession({String? title}) async {
    final db = await getDB();
    return _createSession(db, title: title);
  }

  static Future<int> _createSession(Database db, {String? title}) async {
    // Mark all existing sessions as not current
    await db.update('chat_sessions', {'is_current': 0});
    final id = await db.insert('chat_sessions', {
      'title': title,
      'created_at': DateTime.now().toIso8601String(),
      'is_current': 1,
    });
    return id;
  }

  /// Returns the current active session id, creating one if needed.
  static Future<int> getCurrentSessionId() async {
    final db = await getDB();
    try {
      final rows =
          await db.query('chat_sessions', where: 'is_current = 1', limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as int;
      // No current session — create one
      return await _createSession(db);
    } catch (_) {
      return -1;
    }
  }

  /// Returns all sessions ordered by created_at DESC.
  static Future<List<Map<String, dynamic>>> getChatSessions() async {
    final db = await getDB();
    try {
      // Get sessions with message count
      return await db.rawQuery('''
        SELECT s.*,
               (SELECT COUNT(*) FROM chat_history h WHERE h.session_id = s.id) AS message_count,
               (SELECT h.message FROM chat_history h WHERE h.session_id = s.id
                AND h.role = 'user' ORDER BY h.id ASC LIMIT 1) AS first_user_message
        FROM chat_sessions s
        ORDER BY s.created_at DESC
      ''');
    } catch (_) {
      return [];
    }
  }

  /// Auto-title a session from its first user message.
  static Future<void> autoTitleSession(int sessionId) async {
    final db = await getDB();
    try {
      final rows = await db.rawQuery(
        'SELECT message FROM chat_history WHERE session_id = ? AND role = ? ORDER BY id ASC LIMIT 1',
        [sessionId, 'user'],
      );
      if (rows.isEmpty) return;
      final msg = rows.first['message'] as String? ?? '';
      final title = msg.length > 40 ? '${msg.substring(0, 40)}…' : msg;
      await db.update('chat_sessions', {'title': title},
          where: 'id = ?', whereArgs: [sessionId]);
    } catch (_) {}
  }

  /// Rename a session.
  static Future<void> renameChatSession(int sessionId, String title) async {
    final db = await getDB();
    await db.update('chat_sessions', {'title': title},
        where: 'id = ?', whereArgs: [sessionId]);
  }

  /// Archive a session (sets archived_at, clears is_current).
  static Future<void> archiveChatSession(int sessionId) async {
    final db = await getDB();
    await db.update(
        'chat_sessions',
        {
          'archived_at': DateTime.now().toIso8601String(),
          'is_current': 0,
        },
        where: 'id = ?',
        whereArgs: [sessionId]);
  }

  /// Delete a session and all its messages.
  static Future<void> deleteChatSession(int sessionId) async {
    final db = await getDB();
    await db.delete('chat_history',
        where: 'session_id = ?', whereArgs: [sessionId]);
    await db.delete('chat_sessions', where: 'id = ?', whereArgs: [sessionId]);
  }

  /// Returns messages for a specific session, oldest first.
  static Future<List<Map<String, dynamic>>> getChatHistoryBySession(
      int sessionId,
      {int limit = 200}) async {
    final db = await getDB();
    final maps = await db.query(
      'chat_history',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'id ASC',
      limit: limit,
    );
    return maps;
  }

  static Future<List<Map<String, dynamic>>> getChatHistory(
      {int limit = 100}) async {
    final db = await getDB();
    // Get the LATEST N messages (DESC), then reverse so they display oldest-first
    final maps =
        await db.query('chat_history', orderBy: 'timestamp DESC', limit: limit);
    return maps.reversed.toList();
  }

  static Future<void> clearChatHistory() async {
    final db = await getDB();
    await db.delete('chat_history');
  }

  // ── USER PROFILE ──────────────────────────────────────────

  static Future<void> saveProfile(UserProfile profile) async {
    final db = await getDB();
    // If photo is a local file path, upload to Firebase Storage first
    UserProfile toSave = profile;
    if (profile.photoUrl != null &&
        profile.photoUrl!.startsWith('/') &&
        !profile.photoUrl!.startsWith('https://')) {
      final url = await CloudService.uploadProfilePhoto(profile.photoUrl!);
      if (url != null) {
        toSave = profile.copyWith(photoUrl: url);
      }
    }
    await db.insert('user_profile', toSave.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    try {
      await CloudService.saveProfile(toSave);
    } catch (_) {}
  }

  static Future<UserProfile?> getProfile(String uid) async {
    final db = await getDB();
    final maps =
        await db.query('user_profile', where: 'uid = ?', whereArgs: [uid]);
    if (maps.isEmpty) return null;
    return UserProfile.fromMap(maps.first);
  }

  // ── SAVINGS GOALS ─────────────────────────────────────────

  static Future<void> insertGoal(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('savings_goals', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
    CloudService.pushDoc('goals', {...data, 'id': id});
    fireEvent(AppEvent.goalChanged);
  }

  static Future<void> updateGoal(Map<String, dynamic> data,
      {String source = 'manual'}) async {
    final db = await getDB();

    // Read old current_amount before updating (for contribution history)
    final before = await db.query('savings_goals',
        where: 'id = ?', whereArgs: [data['id']], limit: 1);
    final oldAmount = before.isNotEmpty
        ? (before.first['current_amount'] as num?)?.toDouble() ?? 0.0
        : 0.0;
    final newAmount = (data['current_amount'] as num?)?.toDouble() ?? oldAmount;

    await db.update('savings_goals', data,
        where: 'id = ?', whereArgs: [data['id']]);
    CloudService.pushDoc('goals', data);

    // Log contribution if current_amount changed
    final delta = newAmount - oldAmount;
    if (delta != 0) {
      try {
        await db.insert('goal_contribution_history', {
          'goal_id': data['id'],
          'goal_name': data['name'] as String? ??
              (before.isNotEmpty ? before.first['name'] as String? ?? '' : ''),
          'old_amount': oldAmount,
          'new_amount': newAmount,
          'delta': delta,
          'source': source,
          'timestamp': DateTime.now().toIso8601String(),
        });
      } catch (_) {}
    }

    fireEvent(AppEvent.goalChanged);
  }

  static Future<void> deleteGoal(int id) async {
    final db = await getDB();
    await db.delete('savings_goals', where: 'id = ?', whereArgs: [id]);
    CloudService.deleteDoc('goals', id);
    fireEvent(AppEvent.goalChanged);
  }

  static Future<List<Map<String, dynamic>>> getGoals() async {
    final db = await getDB();
    return db.query('savings_goals', orderBy: 'created_at DESC');
  }

  // ── INCOME ────────────────────────────────────────────────

  static Future<void> insertIncome(Map<String, dynamic> data) async {
    final db = await getDB();
    // Duplicate detection: same title + amount + date within same day
    final today = (data['date'] as String?) ??
        DateTime.now().toIso8601String().substring(0, 10);
    final existing = await db.query('income',
        where: 'title = ? AND amount = ? AND date = ?',
        whereArgs: [data['title'], data['amount'], today],
        limit: 1);
    if (existing.isNotEmpty) return; // duplicate — skip silently

    final id = await db.insert('income', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
    CloudService.pushDoc('income', {...data, 'id': id});

    // Log to income_entry_history
    try {
      await db.insert('income_entry_history', {
        'income_id': id,
        'action': 'insert',
        'title': data['title'],
        'amount': data['amount'],
        'category': data['category'],
        'date': data['date'] ?? today,
        'timestamp': DateTime.now().toIso8601String(),
      });
    } catch (_) {}

    // Apply wallet allocations if provided
    final allocationsJson = data['wallet_allocations'] as String?;
    if (allocationsJson != null && allocationsJson.isNotEmpty) {
      try {
        final allocations =
            (jsonDecode(allocationsJson) as List).cast<Map<String, dynamic>>();
        for (final alloc in allocations) {
          final walletId = alloc['wallet_id'] as int?;
          final allocAmount = (alloc['amount'] as num?)?.toDouble() ?? 0.0;
          if (walletId != null && allocAmount > 0) {
            final walletRows = await db.query('wallets',
                where: 'id = ?', whereArgs: [walletId], limit: 1);
            if (walletRows.isNotEmpty) {
              final currentBalance =
                  (walletRows.first['balance'] as num).toDouble();
              await setWalletBalance(
                walletId,
                currentBalance + allocAmount,
                reason: 'Income: ${data['title']}',
                source: 'income',
              );
            }
          }
        }
      } catch (_) {}
    }

    fireEvent(AppEvent.incomeChanged);
  }

  static Future<void> deleteIncome(int id) async {
    final db = await getDB();
    // Log to income_entry_history before deleting
    try {
      final rows =
          await db.query('income', where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isNotEmpty) {
        await db.insert('income_entry_history', {
          'income_id': id,
          'action': 'delete',
          'title': rows.first['title'],
          'amount': rows.first['amount'],
          'category': rows.first['category'],
          'date': rows.first['date'],
          'timestamp': DateTime.now().toIso8601String(),
        });
      }
    } catch (_) {}
    await db.delete('income', where: 'id = ?', whereArgs: [id]);
    CloudService.deleteDoc('income', id);
    fireEvent(AppEvent.incomeChanged);
  }

  static Future<void> updateIncome(Map<String, dynamic> income) async {
    final db = await getDB();
    final id = income['id'] as int;
    final data = Map<String, dynamic>.from(income)..remove('id');
    await db.update('income', data, where: 'id = ?', whereArgs: [id]);
    CloudService.pushDoc('income', income);
    fireEvent(AppEvent.incomeChanged);
  }

  static Future<List<Map<String, dynamic>>> getIncome({String? month}) async {
    final db = await getDB();
    if (month != null) {
      return db.query('income',
          where: "date LIKE ?", whereArgs: ['$month%'], orderBy: 'date DESC');
    }
    return db.query('income', orderBy: 'date DESC');
  }

  static Future<double> getTotalIncome({String? month}) async {
    final records = await getIncome(month: month);
    return records.fold<double>(0.0, (s, r) => s + (r['amount'] as num));
  }

  // ── RECURRING ─────────────────────────────────────────────

  static Future<void> insertRecurring(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('recurring', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
    CloudService.pushDoc('recurring', {...data, 'id': id});
    fireEvent(AppEvent.expenseChanged); // recurring affects expense projections
  }

  static Future<void> updateRecurring(Map<String, dynamic> data) async {
    final db = await getDB();
    await db
        .update('recurring', data, where: 'id = ?', whereArgs: [data['id']]);
    CloudService.pushDoc('recurring', data);
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<void> deleteRecurring(int id) async {
    final db = await getDB();
    await db.delete('recurring', where: 'id = ?', whereArgs: [id]);
    CloudService.deleteDoc('recurring', id);
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<List<Map<String, dynamic>>> getRecurring() async {
    final db = await getDB();
    return db.query('recurring', orderBy: 'next_date ASC');
  }

  // ── RECURRING LOG ──────────────────────────────────────────

  static Future<void> insertRecurringLog(Map<String, dynamic> data) async {
    final db = await getDB();
    await db.insert('recurring_log', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<List<Map<String, dynamic>>> getRecurringLog(
      int recurringId) async {
    final db = await getDB();
    return db.query('recurring_log',
        where: 'recurring_id = ?',
        whereArgs: [recurringId],
        orderBy: 'logged_date DESC');
  }

  // ── DEBTS ─────────────────────────────────────────────────

  static Future<void> insertDebt(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('debts', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
    CloudService.pushDoc('debts', {...data, 'id': id});
    fireEvent(AppEvent.expenseChanged); // debts affect net worth + home banners
  }

  static Future<void> updateDebt(Map<String, dynamic> data) async {
    final db = await getDB();
    await db.update('debts', data, where: 'id = ?', whereArgs: [data['id']]);
    CloudService.pushDoc('debts', data);
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<void> deleteDebt(int id) async {
    final db = await getDB();
    await db.delete('debts', where: 'id = ?', whereArgs: [id]);
    CloudService.deleteDoc('debts', id);
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<List<Map<String, dynamic>>> getDebts({String? type}) async {
    final db = await getDB();
    if (type != null) {
      return db.query('debts',
          where: 'type = ?', whereArgs: [type], orderBy: 'created_at DESC');
    }
    return db.query('debts', orderBy: 'created_at DESC');
  }

  // D-2: Debt payment history
  static Future<void> insertDebtPayment({
    required int debtId,
    required double amount,
    required String date,
    String? notes,
    int? expenseId,
  }) async {
    final db = await getDB();
    await db.insert('debt_payments', {
      'debt_id': debtId,
      'amount': amount,
      'date': date,
      'notes': notes,
      'expense_id': expenseId,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  static Future<List<Map<String, dynamic>>> getDebtPayments(int debtId) async {
    final db = await getDB();
    return db.query(
      'debt_payments',
      where: 'debt_id = ?',
      whereArgs: [debtId],
      orderBy: 'date DESC, id DESC',
    );
  }

  /// Returns upcoming obligations (recurring bills, debts, goals) due between now and the given date
  /// Used by cash flow forecast to identify future financial commitments
  static Future<List<Map<String, dynamic>>> getUpcomingObligations(
      DateTime until) async {
    final obligations = <Map<String, dynamic>>[];
    final now = DateTime.now();
    final untilStr = until.toIso8601String().substring(0, 10);

    // Get recurring expenses due in the window
    final recurring = await getRecurring();
    for (final r in recurring) {
      final nextDate = r['next_date'] as String?;
      if (nextDate == null) continue;
      final isExpense = (r['is_expense'] as int? ?? 1) == 1;
      if (isExpense && nextDate.compareTo(untilStr) <= 0) {
        obligations.add({
          'type': 'recurring',
          'title': r['title'],
          'amount': r['amount'],
          'date': nextDate,
          'frequency': r['frequency'],
        });
      }
    }

    // Get debts due in the window
    final debts = await getDebts();
    for (final d in debts) {
      final dueDate = d['due_date'] as String?;
      if (dueDate == null) continue;
      if (dueDate.compareTo(untilStr) <= 0) {
        final remaining = (d['amount'] as num) - (d['paid_amount'] as num);
        if (remaining > 0) {
          obligations.add({
            'type': 'debt',
            'title': d['title'],
            'amount': remaining,
            'date': dueDate,
            'person': d['person'],
          });
        }
      }
    }

    // Get savings goals with deadlines in the window
    final goals = await getGoals();
    for (final g in goals) {
      final deadline = g['deadline'] as String?;
      if (deadline == null || deadline.isEmpty) continue;
      if (deadline.compareTo(untilStr) <= 0) {
        final remaining =
            (g['target_amount'] as num) - (g['current_amount'] as num);
        if (remaining > 0) {
          obligations.add({
            'type': 'goal',
            'title': g['name'],
            'amount': remaining,
            'date': deadline,
          });
        }
      }
    }

    // Sort by date
    obligations
        .sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
    return obligations;
  }

  // ── CLOUD SYNC ────────────────────────────────────────────

  /// Pull all data from Firestore and merge into local SQLite.
  /// Called once after login. Skips records that already exist locally (by id).
  static Future<int> syncFromCloud() async {
    int count = 0;
    try {
      final syncData = await CloudService.pullAll();
      if (syncData.isEmpty) return 0;

      final db = await getDB();

      // Merge expenses — last-write-wins based on updated_at timestamp
      for (final e in syncData.expenses) {
        final id = e['id'];
        if (id == null) continue;
        final clean = Map<String, dynamic>.from(e)..remove('firestore_doc_id');
        final existing = await db.query('expenses',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          try {
            await db.insert('expenses', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        } else {
          // Last-write-wins: overwrite local if cloud record is newer
          final localUpdated = existing.first['updated_at'] as String? ?? '';
          final cloudUpdated = e['updated_at'] as String? ?? '';
          if (cloudUpdated.isNotEmpty &&
              cloudUpdated.compareTo(localUpdated) > 0) {
            try {
              await db
                  .update('expenses', clean, where: 'id = ?', whereArgs: [id]);
              count++;
            } catch (_) {}
          }
        }
      }

      // Merge budgets
      for (final b in syncData.budgets) {
        final category = b['category'] as String?;
        if (category == null) continue;
        final existing = await db.query('budgets',
            where: 'category = ?', whereArgs: [category], limit: 1);
        if (existing.isEmpty) {
          try {
            await db.insert(
                'budgets', {'category': category, 'amount': b['amount']},
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge goals
      for (final g in syncData.goals) {
        final id = g['id'];
        if (id == null) continue;
        final existing = await db.query('savings_goals',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(g)
            ..remove('firestore_doc_id');
          try {
            await db.insert('savings_goals', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge income
      for (final i in syncData.income) {
        final id = i['id'];
        if (id == null) continue;
        final existing = await db.query('income',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(i)
            ..remove('firestore_doc_id');
          try {
            await db.insert('income', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge recurring
      for (final r in syncData.recurring) {
        final id = r['id'];
        if (id == null) continue;
        final existing = await db.query('recurring',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(r)
            ..remove('firestore_doc_id');
          try {
            await db.insert('recurring', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge debts
      for (final d in syncData.debts) {
        final id = d['id'];
        if (id == null) continue;
        final existing =
            await db.query('debts', where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(d)
            ..remove('firestore_doc_id');
          try {
            await db.insert('debts', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge custom categories
      for (final c in syncData.customCategories) {
        final name = c['name'] as String?;
        if (name == null || name.isEmpty) continue;
        try {
          await db.insert(
              'custom_categories', {'name': name, 'icon': c['icon']},
              conflictAlgorithm: ConflictAlgorithm.ignore);
        } catch (_) {}
      }
      CategoryService.invalidate(); // refresh category cache after sync

      // Merge category_rules — user-defined auto-categorization rules
      for (final r in syncData.categoryRules) {
        final id = r['id'];
        final keyword = r['keyword'] as String?;
        if (keyword == null || keyword.isEmpty) continue;
        final existing = id != null
            ? await db.query('category_rules',
                where: 'id = ?', whereArgs: [id], limit: 1)
            : await db.query('category_rules',
                where: 'keyword = ?', whereArgs: [keyword], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(r)
            ..remove('firestore_doc_id');
          try {
            await db.insert('category_rules', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge installments
      for (final inst in syncData.installments) {
        final id = inst['id'];
        if (id == null) continue;
        final existing = await db.query('installments',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(inst)
            ..remove('firestore_doc_id');
          try {
            await db.insert('installments', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge installment_plans (Payment Plans tab)
      for (final plan in syncData.installmentPlans) {
        final id = plan['id'];
        if (id == null) continue;
        final existing = await db.query('installment_plans',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          final clean = Map<String, dynamic>.from(plan)
            ..remove('firestore_doc_id');
          try {
            await db.insert('installment_plans', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        }
      }

      // Merge wallets — restore balances from cloud; update existing by id
      for (final w in syncData.wallets) {
        final id = w['id'];
        if (id == null) continue;
        final clean = Map<String, dynamic>.from(w)..remove('firestore_doc_id');
        final existing = await db.query('wallets',
            where: 'id = ?', whereArgs: [id], limit: 1);
        if (existing.isEmpty) {
          try {
            await db.insert('wallets', clean,
                conflictAlgorithm: ConflictAlgorithm.ignore);
            count++;
          } catch (_) {}
        } else {
          // Always restore cloud balance — wallet balances are the source of truth
          try {
            await db.update(
                'wallets',
                {
                  'balance': clean['balance'],
                  'updated_at': clean['updated_at']
                },
                where: 'id = ?',
                whereArgs: [id]);
          } catch (_) {}
        }
      }
      // If no wallets came from cloud (brand new account), seed defaults
      final walletCount =
          await db.rawQuery('SELECT COUNT(*) as c FROM wallets');
      if ((walletCount.first['c'] as int? ?? 0) == 0) {
        final now = DateTime.now().toIso8601String();
        await db.insert('wallets', {
          'name': 'Cash on Hand',
          'type': 'cash',
          'balance': 0.0,
          'icon': '💵',
          'updated_at': now
        });
        await db.insert('wallets', {
          'name': 'GCash',
          'type': 'ewallet',
          'balance': 0.0,
          'icon': '📱',
          'updated_at': now
        });
      }

      // Sync profile photo if it's a remote URL
      if (syncData.profile?.photoUrl != null &&
          syncData.profile!.photoUrl!.startsWith('https://')) {
        final localPath = await CloudService.downloadProfilePhoto(
            syncData.profile!.photoUrl!);
        if (localPath != null && syncData.profile != null) {
          final updated = syncData.profile!.copyWith(photoUrl: localPath);
          await saveProfile(updated);
        }
      }

      // Notify all screens that data has changed after sync
      if (count > 0) {
        fireEvent(AppEvent.expenseChanged);
        fireEvent(AppEvent.budgetChanged);
        fireEvent(AppEvent.incomeChanged);
        fireEvent(AppEvent.goalChanged);
      }

      // Restore key settings from Firestore (income, account type, currency)
      // Only restore if local value is missing (was cleared on logout)
      final cloudSettings = await CloudService.fetchSettings();
      for (final entry in cloudSettings.entries) {
        final localVal = await getSetting(entry.key);
        if (localVal == null || localVal.isEmpty) {
          await setSetting(entry.key, entry.value);
        }
      }
      if (cloudSettings.containsKey('monthly_income') ||
          cloudSettings.containsKey('account_type')) {
        fireEvent(AppEvent.incomeChanged);
      }
    } catch (_) {}
    return count;
  }

  /// Push all local data to Firestore (called after login to ensure cloud is current).
  static Future<void> pushAllToCloud() async {
    try {
      final expenses = await getExpenses();
      final budgets = await getBudgets();
      final goals = await getGoals();
      final income = await getIncome();
      final recurring = await getRecurring();
      final debts = await getDebts();
      final customCategories = await getCustomCategories();
      final db = await getDB();
      List<Map<String, dynamic>> installments = [];
      try {
        installments = await db.query('installments');
      } catch (_) {}
      // Also push installment_plans (Payment Plans tab)
      List<Map<String, dynamic>> installmentPlans = [];
      try {
        installmentPlans = await db.query('installment_plans');
      } catch (_) {}

      // Also push wallets
      List<Map<String, dynamic>> wallets = [];
      try {
        wallets = await getWallets();
      } catch (_) {}
      // Also push category_rules
      List<Map<String, dynamic>> categoryRules = [];
      try {
        categoryRules = await getCategoryRules();
      } catch (_) {}

      await CloudService.pushAll(
        expenses: expenses.map((e) => e.toMap()).toList(),
        budgets: budgets.map((b) => b.toMap()).toList(),
        goals: goals,
        income: income,
        recurring: recurring,
        debts: debts,
        customCategories: customCategories,
        installments: installments,
        installmentPlans: installmentPlans,
        wallets: wallets,
        categoryRules: categoryRules,
      );

      // Push key settings so they survive logout/login
      final settingsToSync = <String, String>{};
      for (final key in [
        'monthly_income',
        'account_type',
        'income_frequency',
        'currency',
        'setup_done',
        'daily_limit',
        'payday_date',
        'manual_assets',
      ]) {
        final val = await getSetting(key);
        if (val != null) settingsToSync[key] = val;
      }
      if (settingsToSync.isNotEmpty) {
        await CloudService.pushSettings(settingsToSync);
      }
    } catch (_) {}
  }

  // ── LOCAL DATA MANAGEMENT ─────────────────────────────────

  /// Clears all financial data from local SQLite.
  /// Keeps: settings, user_profile.
  /// Chat history is cleared on logout — each account's conversations are private.
  /// Call this on logout so the next account starts with a clean slate.
  /// Data is safe as long as it was pushed to Firestore before calling this.
  static Future<void> clearLocalData() async {
    final db = await getDB();
    await db.delete('expenses');
    await db.delete('budgets');
    await db.delete('savings_goals');
    await db.delete('income');
    await db.delete('recurring');
    await db.delete('debts');
    await db.delete('score_history');
    await db.delete('scan_history');
    await db.delete('chat_history'); // Clear on logout — chat is per-account
    try {
      await db.delete('chat_sessions');
    } catch (_) {}
    await db.delete('mood_log'); // Clear on logout — mood is per-account
    try {
      await db
          .delete('conversation_summaries'); // Clear on logout — per-account
    } catch (_) {}
    try {
      await db.delete('custom_categories');
    } catch (_) {}
    // Note: category_rules are kept across accounts (user preference, like themes)
    CategoryService.invalidate();
    // Reset monthly income to default so next account starts fresh
    await db
        .delete('settings', where: 'key = ?', whereArgs: ['monthly_income']);
    // Reset account type to default
    await db.delete('settings', where: 'key = ?', whereArgs: ['account_type']);
    // Reset payday date so next account sets their own
    await db.delete('settings', where: 'key = ?', whereArgs: ['payday_date']);
    // Reset spending challenge so next account starts without a target
    await db.delete('settings',
        where: 'key = ?', whereArgs: ['spending_challenge']);
    // Reset setup flag so next account goes through onboarding
    await db.delete('settings', where: 'key = ?', whereArgs: ['setup_done']);
    // Reset income frequency — per-account preference
    await db
        .delete('settings', where: 'key = ?', whereArgs: ['income_frequency']);
    // Reset manual assets — per-account net worth data
    await db.delete('settings', where: 'key = ?', whereArgs: ['manual_assets']);
    // Reset quiz challenge — per-account onboarding answer
    await db
        .delete('settings', where: 'key = ?', whereArgs: ['quiz_challenge']);
    // Reset impulse decline counter — per-account badge progress
    await db
        .delete('settings', where: 'key = ?', whereArgs: ['impulse_declines']);
    // Reset level-up milestones — per-account so next user gets their own notifications
    for (final t in [60, 70, 80, 90]) {
      await db.delete('settings', where: 'key = ?', whereArgs: ['level_up_$t']);
    }
    // Reset score decay state — per-account
    await db.delete('settings',
        where: 'key = ?', whereArgs: ['warning_decay_days']);
    await db
        .delete('settings', where: 'key = ?', whereArgs: ['last_decay_check']);
    // Reset done_spending_today — per-account toggle
    await db.delete('settings',
        where: 'key = ?', whereArgs: ['done_spending_today']);
    // Reset weekly challenge dismiss — per-account
    await db.delete('settings',
        where: 'key = ?', whereArgs: ['weekly_challenge_dismissed']);
    // Reset recurring candidate detection date — per-account so new account
    // gets fresh subscription detection on first use
    await db.delete('settings',
        where: 'key = ?', whereArgs: ['last_recurring_check']);
    // Reset notification throttle keys — per-account so new account gets
    // their first-day/week/month notifications without waiting for the cycle
    for (final key in [
      'last_weekly_notif',
      'last_anomaly_check',
      'last_velocity_check',
      'last_want_alert',
      'last_daily_briefing',
    ]) {
      await db.delete('settings', where: 'key = ?', whereArgs: [key]);
    }
    // Clear installment_plans — per-account financial data
    try {
      await db.delete('installment_plans');
    } catch (_) {}
    // Clear old installments table — per-account financial data
    try {
      await db.delete('installments');
    } catch (_) {}
    // Clear recurring_candidates — derived from this account's expense patterns
    try {
      await db.delete('recurring_candidates');
    } catch (_) {}
    // Clear wallets — per-account balances. Rows are deleted so they restore
    // cleanly from Firestore on next login (avoids stale zero-balance rows).
    try {
      await db.delete('wallets');
    } catch (_) {}
    // Reset AI daily request counter — per-account so next user gets their own limit
    // (ai_chat_count and ai_chat_date are in SharedPreferences, not SQLite)
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('ai_chat_count');
      await prefs.remove('ai_chat_date');
    } catch (_) {}
  }

  static Future<void> saveScoreSnapshot(int score, {String? reason}) async {
    final db = await getDB();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final existing =
        await db.query('score_history', where: 'date = ?', whereArgs: [today]);
    if (existing.isEmpty) {
      await db.insert(
          'score_history', {'score': score, 'date': today, 'reason': reason});
    } else {
      await db.update('score_history',
          {'score': score, if (reason != null) 'reason': reason},
          where: 'date = ?', whereArgs: [today]);
    }
  }

  static Future<List<Map<String, dynamic>>> getScoreHistory(
      {int days = 30}) async {
    final db = await getDB();
    final since = DateTime.now()
        .subtract(Duration(days: days))
        .toIso8601String()
        .substring(0, 10);
    return db.query('score_history',
        where: 'date >= ?', whereArgs: [since], orderBy: 'date ASC');
  }

  // ── SCAN HISTORY ──────────────────────────────────────────

  // ── INSTALLMENT PLANS ─────────────────────────────────────

  static Future<int> insertInstallmentPlan(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('installment_plans', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
    // Sync to Firestore immediately
    try {
      CloudService.pushDoc('installment_plans', {...data, 'id': id});
    } catch (_) {}
    fireEvent(AppEvent.expenseChanged);
    return id;
  }

  static Future<void> updateInstallmentPlan(Map<String, dynamic> data) async {
    final db = await getDB();
    await db.update('installment_plans', data,
        where: 'id = ?', whereArgs: [data['id']]);
    // Sync to Firestore immediately
    try {
      CloudService.pushDoc('installment_plans', data);
    } catch (_) {}
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<void> deleteInstallmentPlan(int id) async {
    final db = await getDB();
    await db.delete('installment_plans', where: 'id = ?', whereArgs: [id]);
    // Remove from Firestore
    try {
      CloudService.deleteDoc('installment_plans', id);
    } catch (_) {}
    fireEvent(AppEvent.expenseChanged);
  }

  static Future<List<Map<String, dynamic>>> getInstallmentPlans() async {
    final db = await getDB();
    return db.query('installment_plans', orderBy: 'created_at DESC');
  }

  // ── INSTALLMENT SCHEDULE ──────────────────────────────────

  /// Generate per-period schedule rows for a plan.
  /// Computes `due_date` from `start_date` + `due_day` for each period.
  /// Safe to call multiple times — skips generation when rows already exist.
  static Future<void> generateScheduleForPlan(Map<String, dynamic> plan) async {
    final db = await getDB();
    final planId = plan['id'] as int;
    final existing = await db.query('installment_schedule',
        where: 'plan_id = ?', whereArgs: [planId], limit: 1);
    if (existing.isNotEmpty) return; // already generated

    final monthsTotal = (plan['months_total'] as int? ?? 1);
    final monthly = (plan['monthly_payment'] as num).toDouble();
    final dueDay = (plan['due_day'] as int? ?? 5);
    final startDate = DateTime.tryParse(plan['start_date'] as String? ?? '') ??
        DateTime.now();
    final now = DateTime.now().toIso8601String();

    for (int i = 1; i <= monthsTotal; i++) {
      // Compute the due date for period i: start month + (i-1) months, using due_day
      final dueMonth = startDate.month + (i - 1);
      final dueYear = startDate.year + (dueMonth - 1) ~/ 12;
      final adjustedMonth = ((dueMonth - 1) % 12) + 1;
      // Clamp day to valid range for the month (e.g. 31st in February → 28th)
      final lastDay =
          DateTime(dueYear, adjustedMonth + 1, 0).day; // day 0 of next month
      final clampedDay = dueDay.clamp(1, lastDay);
      final dueDateStr = DateTime(dueYear, adjustedMonth, clampedDay)
          .toIso8601String()
          .substring(0, 10);
      await db.insert('installment_schedule', {
        'plan_id': planId,
        'period_index': i,
        'due_date': dueDateStr,
        'amount_due': monthly,
        'amount_paid': 0.0,
        'credit_applied': 0.0,
        'status': 'pending',
        'updated_at': now,
      });
    }
  }

  /// Returns all schedule rows for a plan ordered by period.
  static Future<List<Map<String, dynamic>>> getScheduleForPlan(
      int planId) async {
    final db = await getDB();
    return db.query('installment_schedule',
        where: 'plan_id = ?', whereArgs: [planId], orderBy: 'period_index ASC');
  }

  /// Returns the first pending or partial period for a plan.
  static Future<Map<String, dynamic>?> getPendingPeriod(int planId) async {
    final db = await getDB();
    final rows = await db.query(
      'installment_schedule',
      where: "plan_id = ? AND status IN ('pending', 'partial')",
      whereArgs: [planId],
      orderBy: 'period_index ASC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Returns the exact remaining balance for a plan by summing
  /// (amount_due - credit_applied - amount_paid) over pending/partial
  /// schedule rows. Returns null when the plan has no pending rows.
  static Future<double?> getRemainingScheduleBalance(int planId) async {
    final db = await getDB();
    final rows = await db.query(
      'installment_schedule',
      where: "plan_id = ? AND status IN ('pending', 'partial')",
      whereArgs: [planId],
    );
    if (rows.isEmpty) return null;
    double total = 0;
    for (final r in rows) {
      final due = (r['amount_due'] as num? ?? 0).toDouble();
      final credit = (r['credit_applied'] as num? ?? 0).toDouble();
      final paid = (r['amount_paid'] as num? ?? 0).toDouble();
      total += (due - credit - paid).clamp(0.0, due);
    }
    return total;
  }

  /// Record a payment against a schedule period.
  ///
  /// - Inserts into `installment_payments`.
  /// - Updates `installment_schedule.amount_paid` and `status`.
  /// - Carries surplus into `installment_plans.credit_balance`.
  /// - Applies credit to the next pending period.
  /// - Inserts an expense row (category: 'Bills').
  static Future<void> recordPayment(
    int planId,
    int scheduleId,
    double amount, {
    String? paymentMethod,
    String? notes,
  }) async {
    final db = await getDB();
    final now = DateTime.now();
    final nowStr = now.toIso8601String();
    final todayStr = nowStr.substring(0, 10);

    // Fetch the target period row
    final rows = await db.query('installment_schedule',
        where: 'id = ?', whereArgs: [scheduleId], limit: 1);
    if (rows.isEmpty) return;
    final period = Map<String, dynamic>.from(rows.first);

    final amountDue = (period['amount_due'] as num).toDouble();
    final creditApplied = (period['credit_applied'] as num).toDouble();
    final prevPaid = (period['amount_paid'] as num).toDouble();
    final effectiveDue = (amountDue - creditApplied).clamp(0.0, amountDue);
    final newAmountPaid = prevPaid + amount;

    // Determine new status and surplus
    final String newStatus;
    double surplus = 0.0;
    if (newAmountPaid >= effectiveDue) {
      newStatus = 'paid';
      surplus = newAmountPaid - effectiveDue;
    } else {
      newStatus = 'partial';
    }

    // Update the schedule period
    await db.update(
      'installment_schedule',
      {
        'amount_paid': newAmountPaid,
        'status': newStatus,
        'updated_at': nowStr,
      },
      where: 'id = ?',
      whereArgs: [scheduleId],
    );

    // Apply surplus to credit_balance on the plan
    if (surplus > 0) {
      final planRows = await db.query('installment_plans',
          where: 'id = ?', whereArgs: [planId], limit: 1);
      if (planRows.isNotEmpty) {
        final plan = planRows.first;
        final title = plan['title'] as String? ?? 'Payment Plan';
        final provider = plan['provider'] as String?;
        double creditBalance =
            ((plan['credit_balance'] as num?) ?? 0).toDouble() + surplus;

        // Apply credit to subsequent pending periods until exhausted
        while (creditBalance > 0) {
          final nextPeriod = await getPendingPeriod(planId);
          if (nextPeriod == null) break;
          final nextAmountDue = (nextPeriod['amount_due'] as num).toDouble();
          final creditToApply = creditBalance.clamp(0.0, nextAmountDue);
          if (creditToApply <= 0) break;
          final fullyCovers = creditToApply >= nextAmountDue;
          await db.update(
            'installment_schedule',
            {
              'credit_applied': creditToApply,
              if (fullyCovers) 'status': 'paid',
              'updated_at': nowStr,
            },
            where: 'id = ?',
            whereArgs: [nextPeriod['id']],
          );
          creditBalance -= creditToApply;
        }

        // Also advance months_paid count
        final paidPeriods = await db.rawQuery(
          "SELECT COUNT(*) as c FROM installment_schedule WHERE plan_id = ? AND status = 'paid'",
          [planId],
        );
        final paidCount = (paidPeriods.first['c'] as int? ?? 0);
        final monthsTotal = (plan['months_total'] as int? ?? 1);

        await db.update(
          'installment_plans',
          {
            'credit_balance': creditBalance,
            'months_paid': paidCount.clamp(0, monthsTotal),
          },
          where: 'id = ?',
          whereArgs: [planId],
        );

        // Insert expense record
        final label = provider != null ? '$title ($provider)' : title;
        final expenseId = await insertExpenseAndReturnId({
          'item_name': '$label payment',
          'category': 'Bills',
          'amount': amount,
          'date': todayStr,
          'time': nowStr.substring(11, 16),
          'payment_method': paymentMethod ?? 'Cash',
          'notes': notes ?? 'Payment plan installment',
          'ai_generated': 0,
          'confidence_score': 1.0,
        });

        // Insert payment record
        await db.insert('installment_payments', {
          'plan_id': planId,
          'schedule_id': scheduleId,
          'amount': amount,
          'payment_date': todayStr,
          'payment_method': paymentMethod,
          'notes': notes,
          'expense_id': expenseId,
          'created_at': nowStr,
        });
      }
    } else {
      // No surplus path — still insert expense and payment
      final planRows = await db.query('installment_plans',
          where: 'id = ?', whereArgs: [planId], limit: 1);
      if (planRows.isNotEmpty) {
        final plan = planRows.first;
        final title = plan['title'] as String? ?? 'Payment Plan';
        final provider = plan['provider'] as String?;
        final label = provider != null ? '$title ($provider)' : title;

        final paidPeriods = await db.rawQuery(
          "SELECT COUNT(*) as c FROM installment_schedule WHERE plan_id = ? AND status = 'paid'",
          [planId],
        );
        final paidCount = (paidPeriods.first['c'] as int? ?? 0);
        final monthsTotal = (plan['months_total'] as int? ?? 1);
        await db.update(
          'installment_plans',
          {'months_paid': paidCount.clamp(0, monthsTotal)},
          where: 'id = ?',
          whereArgs: [planId],
        );

        final expenseId = await insertExpenseAndReturnId({
          'item_name': '$label payment',
          'category': 'Bills',
          'amount': amount,
          'date': todayStr,
          'time': nowStr.substring(11, 16),
          'payment_method': paymentMethod ?? 'Cash',
          'notes': notes ?? 'Payment plan installment',
          'ai_generated': 0,
          'confidence_score': 1.0,
        });

        await db.insert('installment_payments', {
          'plan_id': planId,
          'schedule_id': scheduleId,
          'amount': amount,
          'payment_date': todayStr,
          'payment_method': paymentMethod,
          'notes': notes,
          'expense_id': expenseId,
          'created_at': nowStr,
        });
      }
    }
    fireEvent(AppEvent.expenseChanged);
    // Cancel installment due reminders for the paid schedule row
    NotificationService.cancelInstallmentReminders(scheduleId);
  }

  static Future<int?> insertExpenseAndReturnId(
      Map<String, dynamic> data) async {
    final db = await getDB();
    final toInsert = Map<String, dynamic>.from(data)..remove('id');
    if (!toInsert.containsKey('item_name') ||
        toInsert['item_name'] == null ||
        (toInsert['item_name'] as String).trim().isEmpty) {
      toInsert['item_name'] = 'Expense';
    }
    toInsert['updated_at'] ??= DateTime.now().toIso8601String();
    final id = await db.insert('expenses', toInsert,
        conflictAlgorithm: ConflictAlgorithm.replace);
    return id;
  }

  /// Update `amount_due` for a specific period row.
  static Future<void> updateSchedulePeriodAmount(
      int scheduleId, double newAmountDue) async {
    final db = await getDB();
    await db.update(
      'installment_schedule',
      {
        'amount_due': newAmountDue,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [scheduleId],
    );
  }

  // ── SCAN HISTORY ──────────────────────────────────────────

  static Future<void> insertScan(String barcode) async {
    final db = await getDB();
    await db.insert('scan_history', {
      'barcode': barcode,
      'scanned_at': DateTime.now().toIso8601String(),
    });
  }

  static Future<List<Map<String, dynamic>>> getScanHistory(
      {int limit = 200}) async {
    final db = await getDB();
    return db.query('scan_history', orderBy: 'scanned_at DESC', limit: limit);
  }

  static Future<void> deleteScan(int id) async {
    final db = await getDB();
    await db.delete('scan_history', where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> clearScanHistory() async {
    final db = await getDB();
    await db.delete('scan_history');
  }

  // ── RECURRING CANDIDATES (subscription auto-detection) ────

  /// Detect recurring expense patterns from history.
  /// Looks for expenses with similar descriptions appearing 2+ times
  /// at roughly monthly or weekly intervals.
  /// Returns candidates not yet dismissed by the user.
  static Future<List<Map<String, dynamic>>> detectRecurringCandidates() async {
    final db = await getDB();

    // Only run once per day
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final lastCheck = await getSetting('last_recurring_check');
    if (lastCheck == today) {
      // Return existing undismissed candidates
      return db.query('recurring_candidates',
          where: 'dismissed = 0', orderBy: 'avg_amount DESC');
    }
    await setSetting('last_recurring_check', today);

    // Get all expenses from last 400 days (extended from 90 to catch quarterly/yearly patterns)
    final since = DateTime.now()
        .subtract(const Duration(days: 400))
        .toIso8601String()
        .substring(0, 10);
    final expenses = await db.query('expenses',
        where: 'date >= ? AND deleted_at IS NULL',
        whereArgs: [since],
        orderBy: 'date ASC');

    if (expenses.length < 4) return [];

    // Group by normalized description (lowercase, strip common words)
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final e in expenses) {
      final raw = (e['item_name'] as String? ?? '').toLowerCase().trim();
      // Normalize: remove amounts, dates, "logged via", "imported from"
      final normalized = raw
          .replaceAll(RegExp(r'\d+'), '')
          .replaceAll(RegExp(r'logged via.*'), '')
          .replaceAll(RegExp(r'imported from.*'), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (normalized.length < 3) continue;
      groups.putIfAbsent(normalized, () => []).add(e);
    }

    // Find groups with 2+ occurrences and roughly consistent intervals
    final candidates = <Map<String, dynamic>>[];
    for (final entry in groups.entries) {
      final items = entry.value;
      if (items.length < 2) continue;

      // Check interval consistency
      final dates = items
          .map((e) => DateTime.tryParse(e['date'] as String? ?? ''))
          .whereType<DateTime>()
          .toList()
        ..sort();
      if (dates.length < 2) continue;

      final intervals = <int>[];
      for (int i = 1; i < dates.length; i++) {
        intervals.add(dates[i].difference(dates[i - 1]).inDays);
      }
      final avgInterval = intervals.reduce((a, b) => a + b) / intervals.length;

      // Classify frequency
      String? frequency;
      if (avgInterval >= 25 && avgInterval <= 35) {
        frequency = 'monthly';
      } else if (avgInterval >= 6 && avgInterval <= 8) {
        frequency = 'weekly';
      } else if (avgInterval >= 13 && avgInterval <= 16) {
        frequency = 'biweekly';
      } else if (avgInterval >= 85 && avgInterval <= 95) {
        frequency = 'quarterly'; // every ~3 months
      } else if (avgInterval >= 120 && avgInterval <= 135) {
        frequency =
            'semester'; // every ~4 months (school semester / trimestral)
      } else if (avgInterval >= 175 && avgInterval <= 195) {
        frequency = 'semi-annual'; // every ~6 months
      } else if (avgInterval >= 350 && avgInterval <= 380) {
        frequency = 'yearly'; // annual e.g. insurance renewal
      }
      if (frequency == null) continue;

      // Check if already in recurring table (don't suggest what's already tracked)
      final existing = await db.query('recurring',
          where: 'LOWER(title) LIKE ?',
          whereArgs: [
            '%${entry.key.substring(0, entry.key.length.clamp(0, 10))}%'
          ]);
      if (existing.isNotEmpty) continue;

      // Check if already a candidate — use LOWER() for case-insensitive match
      // because entry.key is lowercase-normalized but description stores original casing
      final alreadyCandidate = await db.rawQuery(
          'SELECT id FROM recurring_candidates WHERE LOWER(description) = LOWER(?)',
          [entry.key]);
      if (alreadyCandidate.isNotEmpty) continue;

      final amounts =
          items.map((e) => (e['amount'] as num).toDouble()).toList();
      // Round to 2 decimal places so ₱68.538... doesn't display in the UI
      final avgAmount = double.parse(
          (amounts.reduce((a, b) => a + b) / amounts.length)
              .toStringAsFixed(2));
      final category = items.last['category'] as String? ?? 'Others';
      final lastSeen = (items.last['date'] as String).substring(0, 10);

      // Auto-detect insurance/contribution keywords → override category to Bills
      // and flag for insurance tracker suggestion
      final descLower =
          (items.last['item_name'] as String? ?? '').toLowerCase();
      final isInsurance = descLower.contains('sss') ||
          descLower.contains('philhealth') ||
          descLower.contains('pagibig') ||
          descLower.contains('pag-ibig') ||
          descLower.contains('insurance') ||
          descLower.contains('premium') ||
          descLower.contains('contribution') ||
          descLower.contains('hmo');
      final effectiveCategory = isInsurance ? 'Bills' : category;

      candidates.add({
        // Use the original item_name from the most recent occurrence to preserve
        // proper casing — entry.key is lowercase-normalized for grouping only.
        'description': items.last['item_name'] as String? ?? entry.key,
        'category': effectiveCategory,
        'avg_amount': avgAmount,
        'frequency': frequency,
        'last_seen': lastSeen,
        'dismissed': 0,
        'created_at': DateTime.now().toIso8601String(),
      });
    }

    // Insert new candidates
    for (final c in candidates) {
      try {
        await db.insert('recurring_candidates', c,
            conflictAlgorithm: ConflictAlgorithm.ignore);
      } catch (_) {}
    }

    return db.query('recurring_candidates',
        where: 'dismissed = 0', orderBy: 'avg_amount DESC');
  }

  static Future<void> dismissRecurringCandidate(int id) async {
    final db = await getDB();
    await db.update('recurring_candidates', {'dismissed': 1},
        where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> clearRecurringCandidates() async {
    final db = await getDB();
    await db.delete('recurring_candidates');
  }

  // ── CONVERSATION SUMMARIES ────────────────────────────────

  static Future<void> saveConversationSummary(
      String summary, int messageCount) async {
    final db = await getDB();
    await db.insert('conversation_summaries', {
      'summary': summary,
      'message_count_at_summary': messageCount,
      'created_at': DateTime.now().toIso8601String(),
    });
    // Keep only the latest 3 summaries to avoid bloat
    final all = await db.query('conversation_summaries',
        orderBy: 'id DESC', limit: 100);
    if (all.length > 3) {
      final toDelete = all.skip(3).map((r) => r['id'] as int).toList();
      for (final id in toDelete) {
        await db
            .delete('conversation_summaries', where: 'id = ?', whereArgs: [id]);
      }
    }
  }

  static Future<String?> getLatestConversationSummary() async {
    final db = await getDB();
    final rows =
        await db.query('conversation_summaries', orderBy: 'id DESC', limit: 1);
    return rows.isEmpty ? null : rows.first['summary'] as String?;
  }

  static Future<void> clearConversationSummaries() async {
    final db = await getDB();
    await db.delete('conversation_summaries');
  }

  // ── NET WORTH ASSETS ─────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getNetWorthAssets() async {
    final db = await getDB();
    return db.query('net_worth_assets', orderBy: 'date DESC');
  }

  static Future<int> insertNetWorthAsset(Map<String, dynamic> asset) async {
    final db = await getDB();
    return db.insert('net_worth_assets', asset);
  }

  static Future<void> deleteNetWorthAsset(int id) async {
    final db = await getDB();
    await db.delete('net_worth_assets', where: 'id = ?', whereArgs: [id]);
  }

  /// Update a manual asset/liability; writes to asset_value_history when value changes.
  static Future<void> updateNetWorthAsset(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = data['id'] as int;
    // Record value change before saving
    final rows =
        await db.query('net_worth_assets', where: 'id = ?', whereArgs: [id]);
    if (rows.isNotEmpty) {
      final oldValue = (rows.first['value'] as num).toDouble();
      final newValue = (data['value'] as num).toDouble();
      if (oldValue != newValue) {
        await db.insert('asset_value_history', {
          'asset_id': id,
          'old_value': oldValue,
          'new_value': newValue,
          'changed_at': DateTime.now().toIso8601String(),
        });
      }
    }
    final toUpdate = Map<String, dynamic>.from(data)..remove('id');
    await db
        .update('net_worth_assets', toUpdate, where: 'id = ?', whereArgs: [id]);
  }

  static Future<List<Map<String, dynamic>>> getAssetValueHistory(
      int assetId) async {
    final db = await getDB();
    return db.query('asset_value_history',
        where: 'asset_id = ?',
        whereArgs: [assetId],
        orderBy: 'changed_at DESC',
        limit: 6);
  }

  // ── WALLETS ───────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getWallets() async {
    final db = await getDB();
    return db.query('wallets', orderBy: 'id ASC');
  }

  static Future<double> getTotalWalletBalance() async {
    final wallets = await getWallets();
    return wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
  }

  static Future<void> setWalletBalance(int id, double balance,
      {String? reason, String source = 'manual'}) async {
    final db = await getDB();
    // Clamp to 0 — wallet balance should never go negative
    final clampedBalance = balance < 0 ? 0.0 : balance;
    final now = DateTime.now().toIso8601String();

    // Read old balance + name before updating (for history log)
    final before =
        await db.query('wallets', where: 'id = ?', whereArgs: [id], limit: 1);
    final oldBalance =
        before.isNotEmpty ? (before.first['balance'] as num).toDouble() : 0.0;
    final walletName =
        before.isNotEmpty ? (before.first['name'] as String? ?? '') : '';

    final updated = {
      'balance': clampedBalance,
      'updated_at': now,
    };
    await db.update('wallets', updated, where: 'id = ?', whereArgs: [id]);

    // Write to wallet_history
    final delta = clampedBalance - oldBalance;
    if (delta != 0 || reason != null) {
      try {
        await db.insert('wallet_history', {
          'wallet_id': id,
          'wallet_name': walletName,
          'old_balance': oldBalance,
          'new_balance': clampedBalance,
          'delta': delta,
          'reason': reason,
          'source': source,
          'timestamp': now,
        });
      } catch (_) {}
    }

    // Sync to Firestore immediately
    final rows =
        await db.query('wallets', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isNotEmpty) {
      try {
        CloudService.pushDoc('wallets', rows.first);
      } catch (_) {}
    }
    fireEvent(AppEvent.incomeChanged); // refresh profile/net worth
  }

  /// Transfer money between two wallets (e.g., Cash → GCash)
  /// Returns true if successful, false if source has insufficient balance
  static Future<bool> transferBetweenWallets(
      int fromId, int toId, double amount) async {
    if (amount <= 0) return false;
    final db = await getDB();
    final fromRows = await db.query('wallets',
        where: 'id = ?', whereArgs: [fromId], limit: 1);
    final toRows =
        await db.query('wallets', where: 'id = ?', whereArgs: [toId], limit: 1);
    if (fromRows.isEmpty || toRows.isEmpty) return false;

    final fromBalance = (fromRows.first['balance'] as num).toDouble();
    if (fromBalance < amount) return false; // insufficient balance

    final now = DateTime.now().toIso8601String();
    // Wrap both updates in a transaction — if the app is killed or an error
    // occurs between them, SQLite rolls back both so no balance disappears.
    await db.transaction((txn) async {
      await txn.update(
          'wallets', {'balance': fromBalance - amount, 'updated_at': now},
          where: 'id = ?', whereArgs: [fromId]);
      final toBalance = (toRows.first['balance'] as num).toDouble();
      await txn.update(
          'wallets', {'balance': toBalance + amount, 'updated_at': now},
          where: 'id = ?', whereArgs: [toId]);
    });

    // Log both sides of the transfer to wallet_history
    try {
      final fromName = fromRows.first['name'] as String? ?? '';
      final toName = toRows.first['name'] as String? ?? '';
      final toBalance = (toRows.first['balance'] as num).toDouble();
      await db.insert('wallet_history', {
        'wallet_id': fromId,
        'wallet_name': fromName,
        'old_balance': fromBalance,
        'new_balance': fromBalance - amount,
        'delta': -amount,
        'reason': 'Transfer to $toName',
        'source': 'transfer',
        'timestamp': now,
      });
      await db.insert('wallet_history', {
        'wallet_id': toId,
        'wallet_name': toName,
        'old_balance': toBalance,
        'new_balance': toBalance + amount,
        'delta': amount,
        'reason': 'Transfer from $fromName',
        'source': 'transfer',
        'timestamp': now,
      });
    } catch (_) {}

    // Sync both to Firestore (best-effort, outside the transaction)
    try {
      final updatedFrom = await db.query('wallets',
          where: 'id = ?', whereArgs: [fromId], limit: 1);
      final updatedTo = await db.query('wallets',
          where: 'id = ?', whereArgs: [toId], limit: 1);
      if (updatedFrom.isNotEmpty)
        CloudService.pushDoc('wallets', updatedFrom.first);
      if (updatedTo.isNotEmpty)
        CloudService.pushDoc('wallets', updatedTo.first);
    } catch (_) {}

    fireEvent(AppEvent.incomeChanged);
    return true;
  }

  static Future<int> insertWallet(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('wallets', {
      ...data,
      'updated_at': DateTime.now().toIso8601String(),
    });
    // Sync to Firestore immediately
    try {
      CloudService.pushDoc('wallets',
          {...data, 'id': id, 'updated_at': DateTime.now().toIso8601String()});
    } catch (_) {}
    fireEvent(AppEvent.incomeChanged);
    return id;
  }

  static Future<void> deleteWallet(int id) async {
    final db = await getDB();
    await db.delete('wallets', where: 'id = ?', whereArgs: [id]);
    // Remove from Firestore
    try {
      CloudService.deleteDoc('wallets', id);
    } catch (_) {}
    fireEvent(AppEvent.incomeChanged);
  }

  /// Get balance change history for a specific wallet, newest first
  static Future<List<Map<String, dynamic>>> getWalletHistory(int walletId,
      {int limit = 200}) async {
    final db = await getDB();
    try {
      return await db.query(
        'wallet_history',
        where: 'wallet_id = ?',
        whereArgs: [walletId],
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Get history for all wallets (for export/debug), newest first
  static Future<List<Map<String, dynamic>>> getAllWalletHistory(
      {int limit = 200}) async {
    final db = await getDB();
    try {
      return await db.query(
        'wallet_history',
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Get budget change history for a category, newest first
  static Future<List<Map<String, dynamic>>> getBudgetHistory(String category,
      {int limit = 200}) async {
    final db = await getDB();
    try {
      return await db.query(
        'budget_history',
        where: 'category = ?',
        whereArgs: [category],
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Get goal contribution history for a specific goal, newest first
  static Future<List<Map<String, dynamic>>> getGoalContributionHistory(
      int goalId,
      {int limit = 200}) async {
    final db = await getDB();
    try {
      return await db.query(
        'goal_contribution_history',
        where: 'goal_id = ?',
        whereArgs: [goalId],
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Returns the total amount auto-saved to a goal via round-up savings.
  static Future<double> getRoundUpTotalForGoal(int goalId) async {
    final db = await getDB();
    try {
      final result = await db.rawQuery(
        'SELECT COALESCE(SUM(round_up_amount), 0) as total FROM expenses '
        'WHERE round_up_goal_id = ? AND deleted_at IS NULL',
        [goalId],
      );
      return (result.first['total'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {
      return 0.0;
    }
  }

  /// Returns round-up totals for every goal in a single SQL query.
  /// The returned map is keyed by goal_id; goals with no round-ups are absent
  /// (callers should use `?? 0.0` when looking up a specific id).
  static Future<Map<int, double>> getRoundUpTotalsForAllGoals() async {
    final db = await getDB();
    try {
      final rows = await db.rawQuery(
        'SELECT round_up_goal_id, COALESCE(SUM(round_up_amount), 0) as total '
        'FROM expenses '
        'WHERE round_up_goal_id IS NOT NULL AND deleted_at IS NULL '
        'GROUP BY round_up_goal_id',
      );
      return {
        for (final r in rows)
          (r['round_up_goal_id'] as int): (r['total'] as num).toDouble()
      };
    } catch (_) {
      return {};
    }
  }

  /// Get monthly income change history, newest first
  static Future<List<Map<String, dynamic>>> getIncomeHistory(
      {int limit = 200}) async {
    final db = await getDB();
    try {
      return await db.query(
        'income_history',
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> getIncomeEntryHistory(
      {int limit = 100}) async {
    final db = await getDB();
    try {
      return await db.query(
        'income_entry_history',
        orderBy: 'timestamp DESC',
        limit: limit,
      );
    } catch (_) {
      return [];
    }
  }

  /// Find wallet by name (case-insensitive partial match) — used by AI action
  static Future<Map<String, dynamic>?> findWalletByName(String name) async {
    final wallets = await getWallets();
    final lower = name.toLowerCase();
    // Exact match first
    for (final w in wallets) {
      if ((w['name'] as String).toLowerCase() == lower) return w;
    }
    // Partial match
    for (final w in wallets) {
      if ((w['name'] as String).toLowerCase().contains(lower) ||
          lower.contains((w['name'] as String).toLowerCase())) return w;
    }
    return null;
  }

  // ── SAFE-TO-SPEND CALCULATION ─────────────────────────────────────────────

  /// Returns the sum of unpaid recurring bills (is_expense=1) due within the next [daysAhead] days.
  /// Used for Safe-to-Spend calculation to reserve money for upcoming bills.
  static Future<double> getUpcomingBills({int daysAhead = 30}) async {
    final db = await getDB();
    final recurring = await getRecurring();
    final now = DateTime.now();
    final windowEnd = now.add(Duration(days: daysAhead));

    double total = 0;
    for (final r in recurring) {
      // Skip non-expense entries (income)
      if ((r['is_expense'] as int? ?? 1) != 1) continue;

      try {
        final nextDate = DateTime.parse(r['next_date'] as String);
        // Include bills due within the window
        if (!nextDate.isAfter(windowEnd)) {
          total += (r['amount'] as num).toDouble();
        }
      } catch (_) {
        // Skip entries with invalid dates
      }
    }
    return total;
  }

  /// Returns the estimated goal contributions needed within the next [daysAhead] days.
  /// Pro-rates monthly contribution based on goal deadline and remaining amount.
  /// Used for Safe-to-Spend calculation to reserve money for savings goals.
  static Future<double> getUpcomingGoalContributions(
      {int daysAhead = 30}) async {
    final goals = await getGoals();
    final now = DateTime.now();

    double total = 0;
    for (final g in goals) {
      final target = (g['target_amount'] as num).toDouble();
      final current = (g['current_amount'] as num).toDouble();

      // Skip completed goals
      if (current >= target) continue;

      final remaining = target - current;

      // Calculate monthly contribution based on deadline
      final deadline = g['deadline'] as String?;
      double monthlyContrib;

      if (deadline != null && deadline.isNotEmpty) {
        try {
          final due = DateTime.parse(deadline);
          final months = due.difference(now).inDays / 30.0;
          if (months > 0) {
            // Spread remaining amount over remaining months
            monthlyContrib = remaining / months;
          } else {
            // Overdue goal - entire remaining amount is due
            monthlyContrib = remaining;
          }
        } catch (_) {
          // Invalid date - default to 6 month plan
          monthlyContrib = remaining / 6;
        }
      } else {
        // No deadline set - conservative 6 month default
        monthlyContrib = remaining / 6;
      }

      // Pro-rate to the specified window (e.g., 30 days)
      final windowContrib =
          (monthlyContrib * daysAhead / 30).clamp(0.0, remaining);
      total += windowContrib;
    }
    return total;
  }

  /// Returns the sum of overdue debt payments (type='owe') due within the next [daysAhead] days.
  /// Only includes unpaid portion of debts with due dates.
  /// Used for Safe-to-Spend calculation to reserve money for debt obligations.
  static Future<double> getUpcomingDebtPayments({int daysAhead = 30}) async {
    final debts = await getDebts();
    final now = DateTime.now();
    final windowEnd = now.add(Duration(days: daysAhead));

    double total = 0;
    for (final d in debts) {
      // Only count money we owe (not money owed to us)
      if (d['type'] != 'owe') continue;

      final totalAmount = (d['amount'] as num).toDouble();
      final paidAmount = (d['paid_amount'] as num?)?.toDouble() ?? 0;
      final remaining = totalAmount - paidAmount;

      // Skip fully paid debts
      if (remaining <= 0) continue;

      // Check if due date falls within window
      final dueDate = d['due_date'] as String?;
      if (dueDate != null && dueDate.isNotEmpty) {
        try {
          final due = DateTime.parse(dueDate);
          // Include debts due within the window
          if (!due.isAfter(windowEnd)) {
            total += remaining;
          }
        } catch (_) {
          // Skip entries with invalid due dates
        }
      }
    }
    return total;
  }

  /// Calculates Safe-to-Spend amount using the formula:
  /// Safe-to-Spend = wallet_balance - (upcoming_bills + goal_contributions + debt_payments)
  ///
  /// This represents the amount of money that can be freely spent without affecting
  /// upcoming financial obligations within the next 30 days.
  ///
  /// Returns a map containing:
  /// - 'safeToSpend': The calculated safe-to-spend amount (can be negative if obligations exceed balance)
  /// - 'walletBalance': Total balance across all wallets
  /// - 'upcomingBills': Sum of bills due in next 30 days
  /// - 'goalContributions': Estimated goal contributions needed in next 30 days
  /// - 'debtPayments': Sum of debt payments due in next 30 days
  static Future<Map<String, double>> calculateSafeToSpend(
      {int daysAhead = 30}) async {
    // Get total wallet balance
    final walletBalance = await getTotalWalletBalance();

    // Get upcoming obligations
    final upcomingBills = await getUpcomingBills(daysAhead: daysAhead);
    final goalContributions =
        await getUpcomingGoalContributions(daysAhead: daysAhead);
    final debtPayments = await getUpcomingDebtPayments(daysAhead: daysAhead);

    // Calculate safe-to-spend: balance minus all obligations
    final safeToSpend =
        walletBalance - (upcomingBills + goalContributions + debtPayments);

    return {
      'safeToSpend': safeToSpend,
      'walletBalance': walletBalance,
      'upcomingBills': upcomingBills,
      'goalContributions': goalContributions,
      'debtPayments': debtPayments,
    };
  }

  // ─── INSURANCE POLICIES ─────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getInsurancePolicies() async {
    final db = await getDB();
    return db.query('insurance_policies', orderBy: 'next_due_date ASC');
  }

  static Future<int> insertInsurancePolicy(Map<String, dynamic> data) async {
    final db = await getDB();
    final id = await db.insert('insurance_policies', data);
    try {
      CloudService.pushDoc('insurance_policies', {...data, 'id': id});
    } catch (_) {}
    return id;
  }

  static Future<void> updateInsurancePolicy(Map<String, dynamic> data) async {
    final db = await getDB();
    await db.update('insurance_policies', data,
        where: 'id = ?', whereArgs: [data['id']]);
    try {
      CloudService.pushDoc('insurance_policies', data);
    } catch (_) {}
  }

  static Future<void> deleteInsurancePolicy(int id) async {
    final db = await getDB();
    await db.delete('insurance_policies', where: 'id = ?', whereArgs: [id]);
    try {
      CloudService.deleteDoc('insurance_policies', id);
    } catch (_) {}
  }

  // ── PALUWAGAN ─────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getPalawaganGroups() async {
    final db = await getDB();
    try {
      return db.query('paluwagan', orderBy: 'created_at DESC');
    } catch (_) {
      // Table may not exist on older installs — create it and return empty
      await db.execute('''
        CREATE TABLE IF NOT EXISTS paluwagan(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          contribution_amount REAL NOT NULL,
          members TEXT DEFAULT '',
          current_round INTEGER DEFAULT 1,
          created_at TEXT NOT NULL
        )
      ''');
      return [];
    }
  }

  static Future<void> insertPalawagan(Map<String, dynamic> data) async {
    final db = await getDB();
    await db.execute('''
      CREATE TABLE IF NOT EXISTS paluwagan(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        contribution_amount REAL NOT NULL,
        members TEXT DEFAULT '',
        current_round INTEGER DEFAULT 1,
        created_at TEXT NOT NULL
      )
    ''');
    await db.insert('paluwagan', data);
  }

  static Future<void> updatePalawagan(Map<String, dynamic> data) async {
    final db = await getDB();
    await db
        .update('paluwagan', data, where: 'id = ?', whereArgs: [data['id']]);
  }

  static Future<void> deletePalawagan(int id) async {
    final db = await getDB();
    await db.delete('paluwagan', where: 'id = ?', whereArgs: [id]);
  }

  // ── INVESTMENTS ───────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getInvestments() async {
    final db = await getDB();
    return db.query('investments', orderBy: 'id DESC');
  }

  static Future<int> insertInvestment(Map<String, dynamic> data) async {
    final db = await getDB();
    return db.insert('investments', data);
  }

  static Future<void> updateInvestment(
      int id, Map<String, dynamic> data) async {
    final db = await getDB();
    // INV-1: If current_price is being updated, record the new price in history
    if (data.containsKey('current_price')) {
      final newPrice = (data['current_price'] as num?)?.toDouble();
      if (newPrice != null && newPrice > 0) {
        final source = data['_price_source'] as String? ?? 'manual';
        await db.insert('investment_price_history', {
          'investment_id': id,
          'price': newPrice,
          'recorded_at': DateTime.now().toIso8601String(),
          'source': source,
        });
      }
    }
    // Remove internal metadata before saving to investments table
    final toSave = Map<String, dynamic>.from(data)..remove('_price_source');
    await db.update('investments', toSave, where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> deleteInvestment(int id) async {
    final db = await getDB();
    await db.delete('investments', where: 'id = ?', whereArgs: [id]);
  }

  // ── E-3: EXPENSE EDIT HISTORY ─────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getExpenseEditHistory(
      int expenseId) async {
    final db = await getDB();
    return db.query(
      'expense_edit_history',
      where: 'expense_id = ?',
      whereArgs: [expenseId],
      orderBy: 'timestamp DESC',
    );
  }

  // ── E-2: EXPENSE SPLITS ───────────────────────────────────────────────────

  static Future<void> insertExpenseSplits(
      int expenseId, List<Map<String, dynamic>> splits) async {
    final db = await getDB();
    // Remove old splits for this expense first
    await db.delete('expense_splits',
        where: 'expense_id = ?', whereArgs: [expenseId]);
    for (final s in splits) {
      await db.insert('expense_splits', {
        'expense_id': expenseId,
        'category': s['category'],
        'amount': s['amount'],
        'payment_method': s['payment_method'],
        'notes': s['notes'],
      });
    }
  }

  static Future<List<Map<String, dynamic>>> getExpenseSplits(
      int expenseId) async {
    final db = await getDB();
    return db.query('expense_splits',
        where: 'expense_id = ?', whereArgs: [expenseId]);
  }

  /// Returns all splits for a given list of expense IDs, grouped by expense_id.
  /// Used to batch-load splits for a list of displayed expenses in a single query.
  static Future<Map<int, List<Map<String, dynamic>>>> getSplitsForExpenses(
      List<int> expenseIds) async {
    if (expenseIds.isEmpty) return {};
    final db = await getDB();
    final placeholders = expenseIds.map((_) => '?').join(',');
    final rows = await db.rawQuery(
      'SELECT * FROM expense_splits WHERE expense_id IN ($placeholders)',
      expenseIds,
    );
    final result = <int, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final id = row['expense_id'] as int;
      result.putIfAbsent(id, () => []).add(row);
    }
    return result;
  }

  // ── INV-1: INVESTMENT PRICE HISTORY ──────────────────────────────────────

  static Future<void> recordInvestmentPrice(int investmentId, double price,
      {String source = 'manual'}) async {
    final db = await getDB();
    await db.insert('investment_price_history', {
      'investment_id': investmentId,
      'price': price,
      'recorded_at': DateTime.now().toIso8601String(),
      'source': source,
    });
  }

  static Future<List<Map<String, dynamic>>> getInvestmentPriceHistory(
      int investmentId) async {
    final db = await getDB();
    return db.query(
      'investment_price_history',
      where: 'investment_id = ?',
      whereArgs: [investmentId],
      orderBy: 'recorded_at ASC',
    );
  }

  // -- WALLET AUDIT RECOVERY --
  /// Restore a wallet's balance to what it was at a specific history snapshot.
  static Future<double?> restoreWalletToSnapshot(
      int walletId, int historyId) async {
    final db = await getDB();
    final rows = await db.query(
      'wallet_history',
      where: 'id = ? AND wallet_id = ?',
      whereArgs: [historyId, walletId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final restoredBalance = (rows.first['new_balance'] as num).toDouble();
    await setWalletBalance(
      walletId,
      restoredBalance,
      reason: 'Restored to snapshot #$historyId',
      source: 'restore_snapshot',
    );
    return restoredBalance;
  }

  /// Mark the wallet's current balance as verified (user confirmed it is correct).
  static Future<void> markWalletVerified(int walletId) async {
    final db = await getDB();
    final rows = await db.query(
      'wallets',
      where: 'id = ?',
      whereArgs: [walletId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final currentBalance = (rows.first['balance'] as num).toDouble();
    final now = DateTime.now().toIso8601String();
    await db.update(
      'wallets',
      {
        'last_verified_balance': currentBalance,
        'last_verified_at': now,
      },
      where: 'id = ?',
      whereArgs: [walletId],
    );
  }

  // -- TAX FILINGS --
  static Future<int> insertTaxFiling(Map<String, dynamic> data) async {
    final db = await getDB();
    // The UNIQUE constraint is on (deadline_date, period_label).
    // ConflictAlgorithm.replace updates the row when the same form on the same
    // date is re-filed, while different forms that share a calendar date each
    // keep their own row.
    return db.insert('tax_filings', data,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<List<Map<String, dynamic>>> getTaxFilings() async {
    final db = await getDB();
    return db.query('tax_filings', orderBy: 'filed_date DESC');
  }

  static Future<List<Map<String, dynamic>>> getTaxFilingsByDeadline(
      String deadlineDate) async {
    final db = await getDB();
    return db.query('tax_filings',
        where: 'deadline_date = ?', whereArgs: [deadlineDate]);
  }
}
