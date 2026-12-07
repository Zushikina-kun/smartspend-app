import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/peso_mascot.dart';

/// UX-5: What's New screen — shown once after each version update.
class WhatsNewScreen extends StatelessWidget {
  const WhatsNewScreen({super.key});

  static const _version = '3.5.15';
  static const _prefKey = 'whats_new_seen_3_5_15';

  static Future<bool> shouldShow() async {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_prefKey) ?? false);
  }

  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, true);
  }

  static const _features = [
    (
      '🛠️',
      'Tests & Polish (v3.5.15)',
      'Bulk savings-goal DB query eliminates N+1 queries. History caps raised to 500 for wallets/recurring, 1,000 for expenses/income. Completed-goal chip now correctly filters. Test coverage added for RemittanceService, SssService, and DoeService.',
    ),
    (
      '💱',
      'Live Exchange Rates in Remittance Tracker (v3.5.14)',
      'Rates are now fetched live from open.er-api.com and cached on your device. The display shows "Rate: 1 USD = ₱X as of [date]" with a mid-market disclaimer. Falls back to reference rates when offline.',
    ),
    (
      '🌏',
      '10-Corridor OFW Currency List (v3.5.14)',
      'The Remittance Tracker now supports USD, SAR, AED, SGD, HKD, JPY, GBP, EUR, KRW, and QAR — covering the most common OFW remittance corridors.',
    ),
    (
      '🤖',
      'Peso AI Currency Conversion (v3.5.14)',
      'Ask Peso to convert between 57 currencies using live PHP-pivot math. Falls back to reference rates with an offline disclaimer when no connection is available.',
    ),
    (
      '⛽',
      'Honest Fuel Price Ranges (v3.5.14)',
      'The broken DOE scraper is replaced with DOE-sourced reference ranges (RON 91 ~₱62–68/L, Diesel ~₱59–65/L). Prices refresh every Tuesday at 06:00 PHT per RA 8479. Pull-to-refresh shows a notification and a banner explains the weekly adjustment schedule.',
    ),
    (
      '🏛️',
      'Government Contributions Corrected (v3.5.14)',
      'PhilHealth 5% (Circular 2023-0014), Pag-IBIG 1%/2% split with ₱200 employer cap (RA 9679), SSS table extended to MSC ₱30,000 (Circular 2023-001), and BIR TRAIN Law brackets labelled (RA 10963). All entries show effectivity dates and official verify-at-source links.',
    ),
    (
      '📊',
      'Market Insights OFW Row (v3.5.14)',
      'SAR, AED, HKD, and KRW exchange rates now appear in the Market Insights card alongside USD, SGD, EUR, and JPY — covering the top OFW remittance currencies.',
    ),
    (
      '🏦',
      'Bank Rate Freshness Label (v3.5.14)',
      'The Bank Comparison screen now shows an "as of [month]" label on all rate figures so you can tell at a glance how current the data is.',
    ),
    (
      '🔧',
      'Historical Remittance Records Fixed (v3.5.14)',
      'Old remittance entries that were missing a peso amount are now back-filled automatically using fallback reference rates, so your full history displays correctly.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text("What's New in v$_version"),
        actions: [
          TextButton(
            onPressed: () async {
              await markSeen();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text("Got it"),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // ── Header banner ──────────────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                boxShadow: [
                  BoxShadow(
                    color: cs.primary.withValues(alpha: 0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // ignore: prefer_const_constructors
                  PesoMascot(size: 80, mood: PesoMood.excited),
                  const SizedBox(height: 8),
                  Text(
                    "SmartSpend v$_version",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  Text(
                    "Here's what's new in this update",
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onPrimaryContainer.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),

            // ── Feature list ───────────────────────────────────────────────
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _features.length,
                itemBuilder: (_, i) {
                  final f = _features[i];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(f.$1, style: const TextStyle(fontSize: 22)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.$2,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                f.$3,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurface.withValues(alpha: 0.6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

            // ── Got it button ──────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    await markSeen();
                    if (context.mounted) Navigator.pop(context);
                  },
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text("Let's go!"),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
