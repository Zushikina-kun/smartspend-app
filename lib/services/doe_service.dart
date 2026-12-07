// ── DoeService ────────────────────────────────────────────────────────────────
//
// Data source approach (researched 2026-11):
//   The DOE website (doe.gov.ph/prices-and-subsidies/oil-gas-price-monitor)
//   is a confirmed JS shell that returns ~232 bytes of HTML with no data —
//   scraping has never worked and will not work without a rendered browser.
//   There is no public REST API or CSV feed from DOE.
//
//   Strategy:
//     • No live HTTP fetch — the scraper is removed.
//     • Static reference price ranges (Metro Manila, Dec 2026) are used as the
//       only data source.  These are reference ranges only — not live prices.
//     • Cache expiry follows the RA 8479 weekly adjustment cycle:
//       oil companies adjust prices every TUESDAY at 06:00 Asia/Manila.
//       The cache is treated as stale once the most-recent Tuesday 06:00 PHT
//       has passed since the last fetch.
//     • Asia/Manila = UTC+8, no DST.
//
// ─────────────────────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'db_service.dart';

class FuelPrice {
  final String commodity;
  final double priceMin;
  final double priceMax;
  final String unit;
  final DateTime fetchedAt;
  final String? periodLabel;

  const FuelPrice({
    required this.commodity,
    required this.priceMin,
    required this.priceMax,
    required this.unit,
    required this.fetchedAt,
    this.periodLabel,
  });

  double get priceAvg => (priceMin + priceMax) / 2;

  Map<String, dynamic> toMap() => {
        'source': 'doe',
        'commodity': commodity,
        'price_min': priceMin,
        'price_max': priceMax,
        'unit': unit,
        'fetched_at': fetchedAt.toIso8601String(),
        'period_label': periodLabel,
      };

  factory FuelPrice.fromMap(Map<String, dynamic> m) => FuelPrice(
        commodity: m['commodity'] as String,
        priceMin: (m['price_min'] as num).toDouble(),
        priceMax: (m['price_max'] as num).toDouble(),
        unit: m['unit'] as String? ?? 'per liter',
        fetchedAt: DateTime.parse(m['fetched_at'] as String),
        periodLabel: m['period_label'] as String?,
      );
}

class DoeService {
  /// Reference price ranges for Metro Manila, December 2026.
  /// Source: DOE weekly oil price bulletins (approximate mid-range values).
  /// These will never change via a live scrape — they are honest reference data.
  static const List<Map<String, dynamic>> _referenceData = [
    {
      'commodity': 'Gasoline (RON 91)',
      'price_min': 62.0,
      'price_max': 68.0,
      'unit': 'per liter',
      'period_label': 'Reference data',
    },
    {
      'commodity': 'Diesel',
      'price_min': 59.0,
      'price_max': 65.0,
      'unit': 'per liter',
      'period_label': 'Reference data',
    },
    {
      'commodity': 'Kerosene',
      'price_min': 62.0,
      'price_max': 68.0,
      'unit': 'per liter',
      'period_label': 'Reference data',
    },
  ];

  // ── Cache helpers ────────────────────────────────────────────────────────

  static Future<List<FuelPrice>> _getCached() async {
    final db = await DBService.getDB();
    final rows = await db.query(
      'price_cache',
      where: 'source = ?',
      whereArgs: ['doe'],
      orderBy: 'fetched_at DESC',
    );
    if (rows.isEmpty) return [];
    return rows.map((r) => FuelPrice.fromMap(r)).toList();
  }

  static Future<void> _writeCache(List<FuelPrice> prices) async {
    final db = await DBService.getDB();
    await db.delete('price_cache', where: 'source = ?', whereArgs: ['doe']);
    for (final p in prices) {
      await db.insert('price_cache', p.toMap());
    }
  }

  // ── Tuesday 06:00 PHT cache expiry ──────────────────────────────────────
  // RA 8479 mandates weekly fuel price adjustments every Tuesday.
  // Oil companies post revised pump prices at 06:00 AM Manila time.
  // Asia/Manila = UTC+8 (no DST).
  //
  // We compute the most recent "Tuesday 06:00 PHT" in UTC terms:
  //   Tuesday 06:00 PHT  =  Monday 22:00 UTC
  //
  // If the cache fetchedAt is before that timestamp the data is stale.

  /// Returns the most recent Tuesday 06:00 Asia/Manila expressed as UTC.
  /// [nowUtc] defaults to [DateTime.now().toUtc()] and is exposed only for
  /// unit-testing time-boundary edge cases.
  @visibleForTesting
  static DateTime mostRecentTuesdayResetForTest(DateTime nowUtc) =>
      _mostRecentTuesdayResetFrom(nowUtc);

  static DateTime _mostRecentTuesdayReset() =>
      _mostRecentTuesdayResetFrom(DateTime.now().toUtc());

  static DateTime _mostRecentTuesdayResetFrom(DateTime nowUtc) {
    // Work entirely in UTC.
    // Tuesday 06:00 PHT = Monday 22:00 UTC (PHT is UTC+8, no DST).
    // So the weekly reset anchor is "Monday 22:00 UTC".

    // Find the most recent occurrence of Monday 22:00 UTC on or before nowUtc.
    // DateTime.weekday: Monday=1, Tuesday=2, ..., Sunday=7
    int daysSinceMonday = (nowUtc.weekday - 1) % 7; // 0 on Monday, 1 on Tue...
    final latestMondayUtc = DateTime.utc(
      nowUtc.year,
      nowUtc.month,
      nowUtc.day - daysSinceMonday,
      22, // 22:00 UTC = Tuesday 06:00 PHT
      0,
    );

    // If we haven't yet reached 22:00 UTC on the current week's Monday, use
    // the previous Monday.
    final resetUtc =
        nowUtc.isAfter(latestMondayUtc) || nowUtc == latestMondayUtc
            ? latestMondayUtc
            : latestMondayUtc.subtract(const Duration(days: 7));

    return resetUtc;
  }

  /// Returns true when cached data should be considered stale.
  /// Stale means: the last Tuesday 06:00 PHT reset has occurred since fetch.
  static bool _isCacheStale(DateTime fetchedAt) {
    final reset = _mostRecentTuesdayReset();
    return fetchedAt.isBefore(reset);
  }

  // ── Public API ──────────────────────────────────────────────────────────

  /// Returns reference fuel prices.
  /// Since there is no live DOE feed, this always returns the static reference
  /// data.  The [forceRefresh] flag is accepted but has no network effect.
  static Future<List<FuelPrice>> getFuelPrices(
      {bool forceRefresh = false}) async {
    final cached = await _getCached();

    if (!forceRefresh &&
        cached.isNotEmpty &&
        !_isCacheStale(cached.first.fetchedAt)) {
      return cached;
    }

    // Write/refresh the reference data into cache with current timestamp
    final now = DateTime.now();
    final fresh = _referenceData
        .map((m) => FuelPrice(
              commodity: m['commodity'] as String,
              priceMin: m['price_min'] as double,
              priceMax: m['price_max'] as double,
              unit: m['unit'] as String,
              fetchedAt: now,
              periodLabel: m['period_label'] as String?,
            ))
        .toList();
    await _writeCache(fresh);

    // FIX J: compare with previous week's snapshot and record spike direction
    await _checkFuelSpike(fresh, cached);

    return fresh;
  }

  /// Returns whether the cached data is stale per the Tuesday 06:00 schedule.
  static Future<bool> isDataStale() async {
    final cached = await _getCached();
    if (cached.isEmpty) return true;
    return _isCacheStale(cached.first.fetchedAt);
  }

  /// Returns the age of cached data in days, or null if no cache exists.
  static Future<int?> cacheAgeDays() async {
    final cached = await _getCached();
    if (cached.isEmpty) return null;
    return DateTime.now().difference(cached.first.fetchedAt).inDays;
  }

  /// FIX J: Compare fresh reference data against previous snapshot and
  /// record 'up'/'down' in the fuel_spike_this_week setting key.
  /// Previous snapshot is stored in settings after each Tuesday refresh.
  /// Auto-clears on the next Tuesday crossover (via null write before next refresh).
  static Future<void> _checkFuelSpike(
      List<FuelPrice> fresh, List<FuelPrice> previous) async {
    try {
      // Find RON 91 in fresh and prev
      final freshRon91 =
          fresh.where((p) => p.commodity.contains('91')).firstOrNull;
      final prevRon91 =
          previous.where((p) => p.commodity.contains('91')).firstOrNull;

      if (freshRon91 == null) return;

      // Read previously stored max (from last Tuesday)
      final prevMaxStr =
          await DBService.getSetting('fuel_price_prev_ron91_max');
      final prevMax = prevMaxStr != null ? double.tryParse(prevMaxStr) : null;

      // Store current as the new "prev" for next Tuesday
      await DBService.setSetting(
          'fuel_price_prev_ron91_max', freshRon91.priceMax.toString());
      await DBService.setSetting(
          'fuel_price_prev_ron91_min', freshRon91.priceMin.toString());

      // Clear the previous week's spike flag before setting a new one
      await DBService.setSetting('fuel_spike_this_week', null);

      if (prevMax == null) return; // first run — no comparison data
      if (prevMax == freshRon91.priceMax) return; // no change

      final spike = freshRon91.priceMax > prevMax ? 'up' : 'down';
      await DBService.setSetting('fuel_spike_this_week', spike);
    } catch (_) {}
  }

  /// Always returns true — there is no live DOE feed.
  static Future<bool> isLiveFeedUnavailable() async => true;

  /// Triggers a background refresh of the reference data cache.
  /// Since there is no live DOE feed, this re-writes the static reference
  /// data into the cache with the current timestamp only when the cache is
  /// stale (past the most-recent Tuesday 06:00 PHT reset) or empty.
  /// Callers that invoke this on every launch will not reset the clock on a
  /// still-valid cache — [isDataStale] continues to reflect the original
  /// fetch time until a genuine Tuesday boundary has passed.
  static void refreshInBackground({bool forceIfNeverFetched = false}) {
    isDataStale().then((stale) {
      if (stale) {
        // Re-stamp only when stale so Tuesday-stale logic is not masked.
        getFuelPrices(forceRefresh: true);
      }
    });
  }
}
