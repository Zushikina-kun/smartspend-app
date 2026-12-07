import 'package:shared_preferences/shared_preferences.dart';
import '../models/remittance.dart';
import 'db_service.dart';

class RemittanceService {
  /// Fallback rates (PHP per 1 unit of foreign currency).
  /// Used only when the CurrencyService cache has never been populated.
  static const Map<String, double> _fallbackRates = {
    'USD': 56.0,
    'SAR': 15.0,
    'AED': 15.0,
    'SGD': 42.0,
    'HKD': 7.0,
    'JPY': 0.38,
    'GBP': 71.0,
    'EUR': 61.0,
    'KRW': 0.042,
    'QAR': 15.4,
  };

  /// Returns PHP per 1 unit of [currency].
  /// Reads the live-cached rate from SharedPreferences key
  /// `exchange_rate_<CODE>` (stored as foreign units per 1 PHP).
  /// Falls back to [_fallbackRates] when the cache entry is absent.
  static Future<double> getPhpPerUnit(String currency) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('exchange_rate_$currency');
      if (raw != null) {
        final rate = double.tryParse(raw);
        // rate = foreign per 1 PHP  →  PHP per foreign = 1 / rate
        if (rate != null && rate > 0) return 1.0 / rate;
      }
    } catch (_) {}
    return _fallbackRates[currency] ?? 1.0;
  }

  /// Converts [amount] in [currency] to PHP using the live cached rate.
  static Future<double> toPHPAsync(double amount, String currency) async {
    final phpPerUnit = await getPhpPerUnit(currency);
    return amount * phpPerUnit;
  }

  /// Synchronous fallback used in the UI preview line.
  /// Prefer [toPHPAsync] when async is possible.
  static double toPHP(double amount, String currency) {
    return amount * (_fallbackRates[currency] ?? 1.0);
  }

  static Future<void> ensureTable() async {
    final db = await DBService.getDB();
    await db.execute('''
      CREATE TABLE IF NOT EXISTS remittances(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL,
        recipient_name TEXT NOT NULL,
        platform TEXT NOT NULL,
        fee REAL DEFAULT 0,
        notes TEXT DEFAULT '',
        amount_php REAL DEFAULT 0
      )
    ''');
  }

  static Future<List<Remittance>> getAll() async {
    await ensureTable();
    final db = await DBService.getDB();
    final rows = await db.query('remittances', orderBy: 'date DESC');
    return rows.map((r) => Remittance.fromMap(r)).toList();
  }

  static Future<int> insert(Remittance r) async {
    await ensureTable();
    final db = await DBService.getDB();
    // Compute amountPHP at save time using live cached rate
    final phpPerUnit = await getPhpPerUnit(r.currency);
    final amountPhp = r.amount * phpPerUnit;
    final map = r.toMap();
    map['amount_php'] = amountPhp;
    return db.insert('remittances', map);
  }

  static Future<void> update(Remittance r) async {
    await ensureTable();
    final db = await DBService.getDB();
    final phpPerUnit = await getPhpPerUnit(r.currency);
    final amountPhp = r.amount * phpPerUnit;
    final map = r.toMap();
    map['amount_php'] = amountPhp;
    await db.update('remittances', map, where: 'id = ?', whereArgs: [r.id]);
  }

  static Future<void> delete(int id) async {
    await ensureTable();
    final db = await DBService.getDB();
    await db.delete('remittances', where: 'id = ?', whereArgs: [id]);
  }

  /// Sum of amountPHP for entries in the current calendar month (yyyy-MM).
  static Future<double> totalSentThisMonth() async {
    await ensureTable();
    final db = await DBService.getDB();
    final prefix =
        DateTime.now().toIso8601String().substring(0, 7); // e.g. "2025-07"
    final rows = await db
        .query('remittances', where: "date LIKE ?", whereArgs: ['$prefix%']);
    double total = 0;
    for (final row in rows) {
      final r = Remittance.fromMap(row);
      // Use stored amount_php if available and positive.
      // Pre-migration rows have amount_php = 0 (DEFAULT 0 from ALTER TABLE).
      // For those, fall back to the fallback rate so the total is not understated.
      final stored = (row['amount_php'] as num?)?.toDouble();
      if (stored != null && stored > 0) {
        total += stored;
      } else {
        // Best-effort recompute using fallback rates (live cache not available
        // synchronously here, but fallback rates are correct order-of-magnitude).
        final phpPerUnit = _fallbackRates[r.currency] ?? 1.0;
        total += r.amount * phpPerUnit;
      }
    }
    return total;
  }
}
