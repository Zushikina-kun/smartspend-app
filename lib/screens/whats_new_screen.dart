import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/peso_mascot.dart';

/// UX-5: What's New screen — shown once after each version update.
class WhatsNewScreen extends StatelessWidget {
  const WhatsNewScreen({super.key});

  static const _version = '3.5.12';
  static const _prefKey = 'whats_new_seen_3_5_12';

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
      '🧭',
      'Tools & Hub Full-Screen Route (v3.5.12)',
      'The Tools & Hub now opens as a full-screen page, so the back button actually takes you back instead of trapping you inside a nested panel.',
    ),
    (
      '📊',
      'Analytics Contextual Action Buttons (v3.5.12)',
      'Analytics cards now offer one-tap actions: simulate a debt payoff, filter the related budget, or start an emergency fund goal — no more hunting through menus.',
    ),
    (
      '🔗',
      'Cross-Screen Contextual Navigation (v3.5.12)',
      'Everything is interconnected: the tax deadline card jumps to its filing action, the recurring due chip opens the due item, budget cards offer "View transactions" and "Ask Peso", the savings goal round-up chip shows round-up contributions, debt cards offer "Simulate payoff", and wallet cards link to their full history.',
    ),
    (
      '📅',
      'Paused Recurring Excluded from Calendars (v3.5.12)',
      'Paused recurring rules no longer appear in the Bill Calendar or Cash Flow Forecast, so projections match reality.',
    ),
    (
      '💰',
      'Net Worth & DTI Installment Schedule Amounts (v3.5.12)',
      'Net worth liabilities and the debt-to-income ratio now use pending installment schedule amounts when a plan has a variable payment schedule.',
    ),
    (
      '🗑️',
      'Price Intelligence Soft-Delete Guard (v3.5.12)',
      'Deleted (recycle-bin) expenses are excluded from price intelligence aggregation and recurring detection.',
    ),
    (
      '🤝',
      'Installment Rebates & Early Payoff (v3.5.11)',
      'Record rebates on installment plans and use the early-payoff calculator (Rule of 78s) to see interest savings before paying off a plan.',
    ),
    (
      '⚙️',
      'Peso Knows the New Features (v3.5.12)',
      'The Peso system prompt documents all 8 ux-synergy feature groups, so asking Peso can now route you to them.',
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
