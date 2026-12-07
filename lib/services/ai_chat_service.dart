import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'db_service.dart';
import 'app_config.dart';
import 'rate_limit_service.dart';

/// Status of an item processed during an AI response.
enum AiItemStatus { recorded, skipped, failed }

/// Rich record of one item from the most-recent AI response, used by the
/// session summary card in ai_screen.dart.
class AiSessionResultItem {
  final String itemName;
  final double amount;
  final String date;
  final String category;
  final AiItemStatus status;
  final String? reason; // for skipped/failed items

  const AiSessionResultItem({
    required this.itemName,
    required this.amount,
    required this.date,
    required this.category,
    required this.status,
    this.reason,
  });
}

/// Represents an action the AI wants to perform on the app's data
class AIAction {
  final String type;
  final Map<String, dynamic> params;
  AIAction({required this.type, required this.params});
}

class AIChatService {
  static String get _groqKey => AppConfig.groqApiKey;
  static String get _groqUrl => AppConfig.groqBaseUrl;

  // D2 mitigation: daily request cap to protect the shared API key.
  // 150 is safe: 6 providers × 1,000 RPD each = 6,000 capacity.
  // At 150 messages/day spread across providers that's ~25 per provider max.
  static const _dailyLimit = 150;
  static const _prefKeyCount = 'ai_chat_count';
  static const _prefKeyDate = 'ai_chat_date';

  // ── ACTION ALLOWLIST ─────────────────────────────────────────────────────
  // Restricts which AI actions can fire based on the input source context.
  // 'chat'   = user typed a message — all 34 actions allowed
  // 'import' = OCR receipt / batch screenshot / bank CSV paste — only
  //            expense-logging actions allowed (prevents prompt injection
  //            from malicious receipt text triggering delete/set_income etc.)
  static const _importAllowedActions = {
    'log_expense',
    'log_multiple_expenses',
    'update_expense',
    'tag_expense',
  };

  /// Filter actions by source context. Returns filtered list.
  /// Non-allowed actions are silently dropped (not executed).
  static List<AIAction> filterActionsBySource(
      List<AIAction> actions, String sourceContext) {
    if (sourceContext == 'chat') return actions; // no restriction
    if (sourceContext == 'import') {
      return actions
          .where((a) => _importAllowedActions.contains(a.type))
          .toList();
    }
    return actions;
  }

  static Future<bool> _checkAndIncrementLimit() async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    final savedDate = prefs.getString(_prefKeyDate) ?? '';
    int count = savedDate == today ? (prefs.getInt(_prefKeyCount) ?? 0) : 0;
    if (count >= _dailyLimit) return false;
    await prefs.setString(_prefKeyDate, today);
    await prefs.setInt(_prefKeyCount, count + 1);
    return true;
  }

  /// Returns remaining AI messages for today (for display purposes)
  static Future<int> getRemainingMessages() async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    final savedDate = prefs.getString(_prefKeyDate) ?? '';
    final count = savedDate == today ? (prefs.getInt(_prefKeyCount) ?? 0) : 0;
    return (_dailyLimit - count).clamp(0, _dailyLimit);
  }

  static String _fullContext = "";
  static final List<Map<String, dynamic>> _history = [];
  static int _messagesSinceLastSummary = 0;
  // User-defined categorization rules cache — refreshed on context load
  static List<Map<String, dynamic>> _userRules = [];

  // ── SESSION ACTION LOG — for in-prompt duplicate guardrail ───────────────
  // Tracks (itemName_amount_date) fingerprints for every log_expense ACTION
  // fired this session so the system prompt can warn the model.
  static final List<String> _sessionActionLog = [];

  // ── SESSION SKIPPED LOG — items blocked by cross-session duplicate guard ──
  // When the DB guard silently skips an item (already exists), we record it
  // here so the AI knows in its next message that the item IS already in DB.
  static final List<String> _sessionSkippedLog = [];

  // ── SESSION RESULT LOG — rich records for the UI summary card ─────────────
  // Each entry is one item from the most-recent AI response with actions.
  // Cleared at the start of each sendMessage() and repopulated as actions fire.
  static final List<AiSessionResultItem> _lastResponseItems = [];

  /// Returns the result items from the most-recent AI response.
  /// Used by ai_screen to build the session summary card.
  static List<AiSessionResultItem> get lastResponseItems =>
      List.unmodifiable(_lastResponseItems);

  /// Clear the last-response result log. Called at the start of each send.
  static void _clearLastResponseItems() => _lastResponseItems.clear();

  /// Record a successfully inserted item from the current response.
  static void recordSuccessItem(
      String itemName, double amount, String date, String category) {
    _lastResponseItems.add(AiSessionResultItem(
      itemName: itemName,
      amount: amount,
      date: date,
      category: category,
      status: AiItemStatus.recorded,
    ));
  }

  /// Record a skipped duplicate (called by ai_screen when crossSessionDup fires).
  static void recordSkippedDuplicate(String itemName, String date) {
    final key = '${itemName.trim()} ($date)';
    if (!_sessionSkippedLog.contains(key)) _sessionSkippedLog.add(key);
    if (_sessionSkippedLog.length > 10) _sessionSkippedLog.removeAt(0);
    // Also add to the per-response result card
    _lastResponseItems.add(AiSessionResultItem(
      itemName: itemName,
      amount: 0,
      date: date,
      category: '',
      status: AiItemStatus.skipped,
      reason: 'Already in DB',
    ));
  }

  /// Record that a log_expense action was fired (called by ai_screen executor).
  static void recordFiredAction(String itemName, double amount, String date) {
    final key =
        '${itemName.toLowerCase().trim()}_${amount.toStringAsFixed(0)}_${date.substring(0, 10)}';
    if (!_sessionActionLog.contains(key)) _sessionActionLog.add(key);
    // Keep bounded — only last 20 fingerprints needed
    if (_sessionActionLog.length > 20) _sessionActionLog.removeAt(0);
  }

  /// Build a compact fingerprint string for the system-prompt guardrail note.
  static String _buildRecentFingerprints() {
    if (_sessionActionLog.isEmpty) return '';
    // Show up to last 10 to keep the prompt lean
    return _sessionActionLog.reversed.take(10).join(', ');
  }

  /// Initialize message counter from DB chat history count
  static Future<void> _initMessageCounter() async {
    if (_messagesSinceLastSummary > 0) return; // already initialized
    try {
      final history = await DBService.getChatHistory(limit: 200);
      // Compute how many messages have accumulated since the last summarization
      // cycle. Uses modulo so the counter starts at the right offset whether or
      // not a summary exists yet.
      _messagesSinceLastSummary = history.length % 10;
    } catch (_) {}
  }

  /// Build expense summary — recent 10 detailed + older summarized by category
  /// Kept compact to stay within model context window limits
  static String _buildExpenseSummary(List<Map<String, dynamic>> expenses) {
    if (expenses.isEmpty) return "No expenses recorded yet.";

    // Recent 10 — detailed
    final recent = expenses.take(10).map((e) {
      final isWant = (e['is_want'] as int? ?? 0) == 1;
      // Cap notes to 30 chars to save tokens
      final notes = (e['notes'] as String?) ?? '';
      final notesShort = notes.isNotEmpty &&
              !notes.startsWith('Logged') &&
              !notes.startsWith('Imported')
          ? ' (${notes.length > 30 ? notes.substring(0, 30) : notes})'
          : '';
      // Show logged_at when it differs from expense date so AI can distinguish
      // "when it happened" from "when it was entered into the app"
      final expDate = (e['date'] as String).substring(5, 10);
      final updatedAt = e['updated_at'] as String?;
      // Show source for imports so AI knows the item came from screenshot/import
      final sourceNote = notes.startsWith('Imported')
          ? ' [screenshot]'
          : notes.startsWith('Payment plan')
              ? ' [plan]'
              : '';
      String loggedNote = '';
      if (updatedAt != null && updatedAt.length >= 10) {
        final loggedDate = updatedAt.substring(5, 10);
        if (loggedDate != (e['date'] as String).substring(5, 10)) {
          loggedNote = ' [logged $loggedDate]';
        }
      }
      return "- ${e['item_name'] ?? e['category']}: ₱${e['amount']} $expDate [${isWant ? 'W' : 'N'}]$notesShort$sourceNote$loggedNote";
    }).join("\n");

    // Older entries — summarized by category only
    final older = expenses.skip(10).toList();
    if (older.isEmpty) return recent;

    final catTotals = <String, double>{};
    for (final e in older) {
      final cat = e['category'] as String? ?? 'Others';
      catTotals[cat] = (catTotals[cat] ?? 0) + (e['amount'] as num);
    }
    final summary = catTotals.entries
        .map((e) => "- ${e.key}: ₱${e.value.toStringAsFixed(0)}")
        .join("\n");

    return "$recent\n\nOlder (${older.length} more by category):\n$summary";
  }

  static void setFullContext({
    required List<Map<String, dynamic>> expenses,
    required List<Map<String, dynamic>> budgets,
    required double monthlyIncome,
    required int healthScore,
    required double totalSpent,
    String accountType = 'employed',
    List<Map<String, dynamic>> goals = const [],
    List<Map<String, dynamic>> debts = const [],
    List<Map<String, dynamic>> recurring = const [],
    List<Map<String, dynamic>> installments = const [],
    List<Map<String, dynamic>> installmentPlans = const [],
    List<String> customCategories = const [],
    List<Map<String, dynamic>> wallets = const [],
    int? todayMoodScore,
    String? todayMoodNote,
    String quizChallenge = '',
    double allTimeTotal = 0,
    Map<String, double> monthlyTotals = const {},
    List<Map<String, dynamic>> fhsBreakdown = const [],
    List<Map<String, dynamic>> insurancePolicies = const [],
    // Gap-awareness data — from StartupAlertsService
    int gapPenaltyDays = 0,
    int gapCleanDays = 0,
    // Lightweight mode & spending limit
    bool incomeWalletMode = true,
    double spendingLimit = 0,
    String spendingLimitPeriod = 'monthly',
    double spentInPeriod = 0,
    Map<String, double> allLimits = const {},
    Map<String, double> allSpent = const {},
    List<Map<String, dynamic>> categoryRules = const [],
    // Current-month expenses — full per-entry list for detailed query answering
    List<Map<String, dynamic>>? monthExpenses,
  }) {
    // Refresh user-defined categorization rules cache
    if (categoryRules.isNotEmpty) {
      _userRules = categoryRules;
    } else {
      DBService.getCategoryRules().then((rules) => _userRules = rules);
    }
    // When monthExpenses is provided, exclude current-month entries from the
    // all-time list to avoid showing the same expense in both blocks.
    final List<Map<String, dynamic>> allTimeExpenses;
    if (monthExpenses != null && monthExpenses.isNotEmpty) {
      final currentMonthPrefix =
          DateTime.now().toIso8601String().substring(0, 7); // 'yyyy-MM'
      allTimeExpenses = expenses
          .where((e) =>
              !(e['date'] as String? ?? '').startsWith(currentMonthPrefix))
          .toList();
    } else {
      allTimeExpenses = expenses;
    }
    final expenseSummary = allTimeExpenses.isEmpty
        ? "No expenses recorded yet."
        : _buildExpenseSummary(allTimeExpenses);

    // Want vs Need summary
    double wantTotal = 0, needTotal = 0;
    for (final e in expenses) {
      final isWant = (e['is_want'] as int? ?? 0) == 1;
      final amt = (e['amount'] as num?)?.toDouble() ?? 0;
      if (isWant)
        wantTotal += amt;
      else
        needTotal += amt;
    }
    final wantNeedSummary = (wantTotal + needTotal) > 0
        ? "\nWant vs Need: ₱${wantTotal.toStringAsFixed(0)} Wants (${(wantTotal / (wantTotal + needTotal) * 100).toStringAsFixed(0)}%) · ₱${needTotal.toStringAsFixed(0)} Needs (${(needTotal / (wantTotal + needTotal) * 100).toStringAsFixed(0)}%)"
        : "";

    final budgetSummary = budgets.isEmpty
        ? "No budgets set."
        : budgets
            .map((b) =>
                "- ${b['category']}: budget ₱${b['budget']}, spent ₱${b['spent']}")
            .join("\n");

    final goalsSummary = goals.isEmpty
        ? ""
        : "\n\nSavings goals:\n" +
            goals
                .take(5)
                .map((g) =>
                    "- ${g['name']}: ₱${g['current_amount']}/${g['target_amount']} saved")
                .join("\n");

    final debtsSummary = debts.isEmpty
        ? ""
        : "\n\nDebts & lending:\n" +
            debts
                .take(5)
                .map((d) =>
                    "- ${d['type'] == 'owe' ? 'Owe' : 'Lent'} ${d['person']}: ₱${(d['amount'] as num) - (d['paid_amount'] as num)} remaining")
                .join("\n");

    final recurringSummary = recurring.isEmpty
        ? ""
        : "\n\nRecurring transactions:\n" +
            recurring.take(8).map((r) {
              final isExp = (r['is_expense'] as int? ?? 1) == 1;
              final next = r['next_date'] as String? ?? '';
              final diff = next.isNotEmpty
                  ? DateTime.parse(next).difference(DateTime.now()).inDays
                  : 0;
              final label = diff < 0
                  ? 'OVERDUE'
                  : diff == 0
                      ? 'due today'
                      : 'in $diff days';
              final amt = (r['amount'] as num).toDouble();
              final amtStr = amt == amt.truncateToDouble()
                  ? amt.toStringAsFixed(0)
                  : amt.toStringAsFixed(2);
              return "- ${isExp ? 'Bill' : 'Income'}: ${r['title']} ₱$amtStr ${r['frequency']} ($label)";
            }).join("\n");

    final installmentsSummary = (installments.isEmpty &&
            installmentPlans.isEmpty)
        ? ""
        : () {
            // Legacy per-item installments (old system)
            final legacyPart = installments.isEmpty
                ? ""
                : "\n\nInstallments:\n" +
                    installments.take(5).map((i) {
                      final total = (i['total_amount'] as num).toDouble();
                      final monthly = (i['monthly_payment'] as num).toDouble();
                      final paid = (i['months_paid'] as int? ?? 0);
                      final totalMonths = (i['months_total'] as int? ?? 1);
                      final remaining =
                          (total - monthly * paid).clamp(0.0, total);
                      return "- ${i['name']}: ₱${remaining.toStringAsFixed(0)} remaining (₱${monthly.toStringAsFixed(0)}/mo, $paid/$totalMonths months paid)";
                    }).join("\n");
            // Payment plans (ShopeePayLater, GCash GLoan, HomeCredit, etc.)
            final plansPart = installmentPlans.isEmpty
                ? ""
                : "\n\nPayment Plans (BNPL/loans):\n" +
                    installmentPlans.map((p) {
                      final paid = (p['months_paid'] as int? ?? 0);
                      final total = (p['months_total'] as int? ?? 1);
                      final monthly = (p['monthly_payment'] as num).toDouble();
                      final totalAmt = (p['total_amount'] as num).toDouble();
                      final remaining =
                          (totalAmt - monthly * paid).clamp(0.0, totalAmt);
                      final done = paid >= total;
                      final dueDay = p['due_day'] as int?;
                      final provider = p['provider'] as String? ?? '';
                      final title = p['title'] as String? ?? '';
                      final status =
                          done ? 'COMPLETED' : '$paid/$total months paid';
                      final dueStr = dueDay != null ? ' (due day $dueDay)' : '';
                      return "- $title ($provider): ₱${remaining.toStringAsFixed(0)} remaining, ₱${monthly.toStringAsFixed(0)}/mo$dueStr — $status";
                    }).join("\n");
            return legacyPart + plansPart;
          }();

    // Wallet balances summary — omitted in lightweight mode
    final walletsSummary = (wallets.isEmpty || !incomeWalletMode)
        ? ""
        : "\n\nWallet balances (cash on hand / e-wallets / banks):\n" +
            wallets.map((w) {
              final bal = (w['balance'] as num).toDouble();
              return "- ${w['icon'] ?? '💵'} ${w['name']}: ₱${bal.toStringAsFixed(2)}";
            }).join("\n") +
            "\nTotal liquid: ₱${wallets.fold<double>(0, (s, w) => s + (w['balance'] as num)).toStringAsFixed(2)}";

    // Build per-month spending summary — last 3 months only to save tokens
    final sortedMonths = (monthlyTotals.entries.toList()
          ..sort((a, b) => b.key.compareTo(a.key)))
        .take(3)
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final monthlyTotalsSummary = sortedMonths.isEmpty
        ? ""
        : "\nMonthly totals (last 3 months):\n" +
            sortedMonths
                .map((e) => "  ${e.key}: ₱${e.value.toStringAsFixed(0)}")
                .join("\n");

    // Build FHS breakdown summary for AI explanation
    final fhsSummary = fhsBreakdown.isEmpty
        ? ""
        : "\n\nFHS Breakdown (${healthScore}/100):\n" +
            fhsBreakdown
                .map((b) =>
                    "- ${b['component'] ?? 'unknown'}: ${(b['points'] as num?)?.toStringAsFixed(1) ?? '?'} pts — ${b['reason'] ?? ''}")
                .join("\n");

    // Gap-awareness summary — helps AI understand why the score looks low
    final gapSummary = (gapPenaltyDays > 0 || gapCleanDays > 0)
        ? '\n\nLogging gaps this month: ${gapPenaltyDays > 0 ? '$gapPenaltyDays unlogged-but-spent days (FHS penalty applied)' : ''}${gapPenaltyDays > 0 && gapCleanDays > 0 ? '; ' : ''}${gapCleanDays > 0 ? '$gapCleanDays confirmed no-spend days (FHS bonus applied)' : ''}'
        : '';

    // Lightweight mode / spending limit context for AI
    final modeSummary = incomeWalletMode
        ? ''
        : '\n[Tracking mode: LIGHTWEIGHT — no income/wallet data. FHS is based on spending habits only.]';
    // Build multi-period limit summary — only include periods with a limit set
    final activeLimits = ['daily', 'weekly', 'monthly', 'yearly']
        .where((p) => (allLimits[p] ?? 0) > 0)
        .map((p) {
      final lim = allLimits[p]!;
      final sp = allSpent[p] ?? 0;
      final pct = (sp / lim * 100).toStringAsFixed(0);
      final label = {
        'daily': 'day',
        'weekly': 'week',
        'monthly': 'month',
        'yearly': 'year'
      }[p]!;
      return '₱${sp.toStringAsFixed(0)}/₱${lim.toStringAsFixed(0)} this $label ($pct%)';
    }).toList();
    final limitSummary = activeLimits.isNotEmpty
        ? '\nSpending limits: ${activeLimits.join(' · ')}'
        : '';

    // Build insurance summary for AI context
    final insuranceSummary = insurancePolicies.isEmpty
        ? ""
        : "\n\nInsurance & Contributions:\n" +
            insurancePolicies.take(5).map((p) {
              final name = p['name'] as String? ?? '';
              final premium = (p['premium_amount'] as num?)?.toDouble() ?? 0;
              final freq = p['frequency'] as String? ?? 'monthly';
              final nextDue = p['next_due_date'] as String? ?? '';
              return "- $name: ₱${premium.toStringAsFixed(0)}/$freq${nextDue.isNotEmpty ? ' (due: $nextDue)' : ''}";
            }).join("\n");

    // Build category rules summary for AI context
    final rulesSummary = categoryRules.isEmpty
        ? ""
        : "\nAuto-rules (keyword→category): " +
            categoryRules
                .take(10)
                .map((r) => '"${r['keyword']}"→${r['category']}')
                .join(', ');

    final now = DateTime.now();
    final todayStr = now.toIso8601String().substring(0, 10);
    final yesterdayStr = now
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);

    // Build current-month per-entry list for detailed transaction queries
    final monthLabel = '${_monthName(now.month)} ${now.year}';
    String monthExpensesSummary = '';
    if (monthExpenses != null && monthExpenses.isNotEmpty) {
      final capped = monthExpenses.take(100).toList();
      final monthTotal =
          capped.fold<double>(0, (s, e) => s + (e['amount'] as num));
      final lines = capped.map((e) {
        final date = (e['date'] as String).length >= 10
            ? (e['date'] as String).substring(5, 10)
            : e['date'] as String;
        final name = e['item_name'] ?? e['category'] ?? '';
        final amt = (e['amount'] as num).toStringAsFixed(0);
        final cat = e['category'] ?? '';
        final wallet = e['payment_method'] ?? 'Cash';
        return '$date | $name | ₱$amt | $cat | $wallet';
      }).join('\n');
      monthExpensesSummary =
          '\n\n=== THIS MONTH\'S TRANSACTIONS ($monthLabel) ===\n$lines\nTotal: ₱${monthTotal.toStringAsFixed(0)} across ${capped.length} entries';
    }

    _fullContext = """
Today: $todayStr | Yesterday: $yesterdayStr | Account type: $accountType | Income: ${incomeWalletMode ? (monthlyIncome > 0 ? '₱${monthlyIncome.toStringAsFixed(0)}/mo${monthlyIncome < 1000 ? ' ⚠️ (looks incorrect — ask user to update)' : ''}' : 'Not set') : 'Lightweight mode — not tracked'} | Score: $healthScore/100$modeSummary$limitSummary
This month spent: ₱${totalSpent.toStringAsFixed(0)}$wantNeedSummary
${allTimeTotal > 0 ? 'All-time: ₱${allTimeTotal.toStringAsFixed(0)}' : ''}$monthlyTotalsSummary
${quizChallenge.isNotEmpty ? 'Challenge: $quizChallenge' : ''}
${todayMoodScore != null ? 'Mood: $todayMoodScore/5${todayMoodScore <= 2 ? ' (low — be supportive)' : todayMoodScore >= 4 ? ' (good)' : ''}' : ''}
${customCategories.isNotEmpty ? 'Custom cats: ${customCategories.join(', ')}' : ''}$rulesSummary
$walletsSummary
Expenses (if not listed here, it does not exist in DB):
$expenseSummary$monthExpensesSummary

Budgets: $budgetSummary$goalsSummary$debtsSummary$recurringSummary$installmentsSummary$fhsSummary$gapSummary$insuranceSummary

Philippine Financial Reference (use when relevant):
SSS contributions (2025): 15% of MSC — Employee 5%, Employer 10%. Brackets: ₱4K-₱35K MSC range. Min: ~₱200/mo employee (at ₱4K floor). Max: ₱1,750/mo employee (at ₱35K ceiling).
PhilHealth: 5% of basic salary (50/50 employer/employee). Min ₱500/mo total. Max ₱5,000/mo total.
Pag-IBIG: Employee 2%, Employer 2% of monthly salary. Max employee contribution ₱200/mo. MP2: 6-9% annual dividend, tax-free.
BIR TRAIN Law tax brackets (annual): ₱250K exempt; ₱250K-400K: 15%; ₱400K-800K: 20%; ₱800K-2M: 25%; ₱2M-8M: 30%; above ₱8M: 35%.
PH Digital Banks high-yield: GoTyme 5%/yr, Tonik 4%/yr, Maya 3.5%/yr, Seabank 3%/yr. All PDIC-insured up to ₱500K. (rates as of Nov 2026 — verify before depositing)
BSP Open Finance (OFxPERA): live since July 2025, UnionBank first participant. Brankas API available for PH bank integration.
PH BNPL/Loan Services (2026):
- GCash GLoan (by Fuse Lending): 1.59–6.99%/mo, 1–24 months, auto-deducted from GCash wallet. Use add_installment_plan with provider="GCash GLoan".
- GCash GCredit (by CIMB): revolving credit line, up to ₱30K, used for GCash payments. NOT an installment — track as a debt/credit line.
- GCash GGives: BNPL for Lazada/Shopee/merchants, 0% promo or installment rate, 1–12 months. Use add_installment_plan with provider="GGives".
- Maya Loan (Maya Bank): 1.40%/mo effective, ₱1K–₱250K, 3–24 months. Use add_installment_plan with provider="Maya Loan".
- Maya Credit (Maya Bank): revolving credit, 3.99–5%/mo, pay minimum. Track as debt.
- SPayLater (ShopeePayLater / SeaMoney): 0% for 1-month, or installment 1–12 months with service fee. Use add_installment_plan with provider="ShopeePayLater".
- LazPayLater (Lazada / FinScore): 0% for 30 days or installment. Use add_installment_plan with provider="LazPayLater".
- HomeCredit Philippines: consumer loans for gadgets/appliances, as low as 0% promo or up to ~3%/mo add-on, 6–48 months in-store. Use add_installment_plan with provider="HomeCredit".
- BillEase: BNPL/personal loan up to ₱40K, 30 days or 1–12 months. Use add_installment_plan with provider="BillEase".
- Skyro: personal loans, starts at 3.9%/mo, 3–24 months. Use add_installment_plan with provider="Skyro".
- Akulaku: BNPL for online/in-store, installment 3–12 months, 0% promo available. Use add_installment_plan with provider="Akulaku".
- Atome PH: BNPL split 3 payments (pay-in-3), 0% if on time. Short-term only. Track as single expense or 3-month plan.
- UnaCash / PeraAgad / Digido / JuanHand: small personal loans ₱500–₱50K, 0.77–9%/mo. Use add_debt for these.
- Credit cards (BDO/BPI/Metrobank/UnionBank/RCBC/Security/EastWest/Eastwest/Citibank): revolving credit, 2–3.5%/mo. Track balance as debt, monthly minimum as recurring bill.
- BSP Circular 1133 cap: small loans ≤₱10K, ≤4 months → max 15% effective monthly rate.
- PH Credit Cards (BSP-regulated, cap 2% monthly / 24% annually effective Sep 2022): BDO (Lite/Classic/Gold/Platinum), BPI (Amore/Blue/Gold/Platinum), Metrobank (M Free/Travel/World), Security Bank (Complete Cashback/Platinum), RCBC (Gold/Platinum), EastWest (Practical/Gold), UnionBank (PlayEverywhere/Gold), HSBC Philippines, Citibank PH (now merged with UnionBank), Landbank, China Bank. Track credit card charges as expenses, track outstanding balance as debt. Monthly statement balance = use add_debt or recurring. Minimum payment due = Bills category recurring. When user says 'credit card bill', 'CC bayad', 'minimum payment' → Bills category, suggest add_recurring if monthly.
- When user mentions a credit card purchase → log as expense with payment_method matching the card (e.g. 'BDO', 'BPI', 'Metrobank'). If they ask about interest → reference 2%/mo or 24%/yr cap.
- When to use add_debt vs add_installment_plan: revolving credit (GCredit, Maya Credit, credit cards) → add_debt. Fixed installment plan (GLoan, HomeCredit, BillEase, SPaylater in months) → add_installment_plan.
- When user says 'nagka-utang sa credit card' → add_debt with type='owe', suggest tracking monthly minimum as recurring Bill.
- When user mentions 'SPayLater', 'SPL', 'GCredit', 'GGives', 'GLoan', 'LazPayLater', 'HomeCredit', 'BillEase', 'Skyro', 'Akulaku', 'Atome' → auto-classify payment as Bills and suggest add_installment_plan if multiple payments remain.""";
  }

  /// Normalize category names to match our standard list.
  /// Checks user-defined rules first, then falls back to built-in keyword matching.
  /// Comprehensive — covers Filipino food brands, transport terms, etc.
  /// Public wrapper for category suggestion — used by Add/Edit Expense screens
  /// for real-time category auto-suggest as user types the item name.
  static String suggestCategory(String text) => _normalizeCategory(text);

  /// Resolve final category for an AI-logged expense.
  ///
  /// Priority order (highest → lowest):
  ///   1. User-defined keyword rules  (checked inside _normalizeCategory)
  ///   2. Historical majority category — if item logged ≥3× and one category
  ///      accounts for ≥60% of those entries, trust the established pattern
  ///      over the AI's suggestion.  Prevents AI drift (e.g. "Sting" flipping
  ///      between Food and Others after 10 consistent Food entries).
  ///   3. AI's own category suggestion (normalised via keyword matching)
  ///   4. _normalizeCategory fallback on the item name
  static Future<String> _resolveCategory(
      String aiCategory, String itemName) async {
    // Step 1+3: apply user rules + keyword normalisation on the AI's suggestion
    final normalised =
        _normalizeCategory(aiCategory.isNotEmpty ? aiCategory : itemName);

    // Step 2: check historical majority — only overrides when evidence is clear
    try {
      final historical =
          await DBService.getMostFrequentCategoryForItem(itemName);
      if (historical != null && historical.isNotEmpty) {
        // Only override if the AI/keyword result differs — no-op when they agree
        return historical;
      }
    } catch (_) {}

    // Step 4: fall back to keyword-normalised result
    if (normalised.isNotEmpty) return normalised;
    return _normalizeCategory(itemName);
  }

  static String _normalizeCategory(String raw) {
    // 1. Check user-defined rules first (highest priority)
    if (_userRules.isNotEmpty) {
      final lower = raw.toLowerCase().trim();
      for (final r in _userRules) {
        final kw = (r['keyword'] as String).toLowerCase();
        if (lower.contains(kw)) return r['category'] as String;
      }
    }
    // 2. Fall back to built-in keyword matching — comprehensive Filipino + general
    final lower = raw.toLowerCase().trim();

    // ── FOOD ──────────────────────────────────────────────────────────────────
    // Check food delivery apps BEFORE transportation (grabfood contains 'grab')
    if (lower.contains('grabfood') ||
        lower.contains('grab food') ||
        lower.contains('foodpanda') ||
        lower.contains('food panda') ||
        lower.contains('shopee food') ||
        lower.contains('food') ||
        lower.contains('eat') ||
        lower.contains('meal') ||
        lower.contains('grocery') ||
        lower.contains('groceries') ||
        lower.contains('restaurant') ||
        lower.contains('lunch') ||
        lower.contains('dinner') ||
        lower.contains('breakfast') ||
        lower.contains('snack') ||
        lower.contains('coffee') ||
        lower.contains('drink') ||
        lower.contains('beverage') ||
        lower.contains('juice') ||
        lower.contains('soda') ||
        lower.contains('water') ||
        lower.contains('milk') ||
        lower.contains('bread') ||
        lower.contains('cake') ||
        lower.contains('pastry') ||
        lower.contains('biscuit') ||
        lower.contains('cookie') ||
        lower.contains('candy') ||
        lower.contains('chocolate') ||
        lower.contains('chips') ||
        lower.contains('popcorn') ||
        lower.contains('ice cream') ||
        lower.contains('icecream') ||
        lower.contains('noodle') ||
        lower.contains('instant') ||
        lower.contains('pizza') ||
        lower.contains('burger') ||
        lower.contains('fries') ||
        lower.contains('hotdog') ||
        lower.contains('sandwich') ||
        lower.contains('shawarma') ||
        lower.contains('siomai') ||
        lower.contains('dimsum') ||
        lower.contains('fishball') ||
        lower.contains('kwek') ||
        lower.contains('isaw') ||
        lower.contains('balut') ||
        lower.contains('taho') ||
        lower.contains('halo-halo') ||
        lower.contains('buko') ||
        lower.contains('sago') ||
        lower.contains('gulaman') ||
        lower.contains('pansit') ||
        lower.contains('pancit') ||
        lower.contains('adobo') ||
        lower.contains('sinigang') ||
        lower.contains('tinola') ||
        lower.contains('nilaga') ||
        lower.contains('lechon') ||
        lower.contains('liempo') ||
        lower.contains('sisig') ||
        lower.contains('silog') ||
        lower.contains('lomi') ||
        lower.contains('lugaw') ||
        lower.contains('goto') ||
        lower.contains('champorado') ||
        lower.contains('sting') ||
        lower.contains('cobra') ||
        lower.contains('red bull') ||
        lower.contains('energy drink') ||
        lower.contains('jollibee') ||
        lower.contains('mcdonald') ||
        lower.contains('mcdo') ||
        lower.contains('kfc') ||
        lower.contains('chowking') ||
        lower.contains('mang inasal') ||
        lower.contains('7-eleven') ||
        lower.contains('711') ||
        lower.contains('ministop') ||
        lower.contains('family mart') ||
        lower.contains('nestea') ||
        lower.contains('c2') ||
        lower.contains('greenwich') ||
        lower.contains('yellow cab') ||
        lower.contains('shakey') ||
        lower.contains('goldilocks') ||
        lower.contains('red ribbon') ||
        lower.contains('starbucks') ||
        lower.contains('dunkin') ||
        lower.contains('rice') ||
        lower.contains('ulam') ||
        lower.contains('merienda') ||
        lower.contains('kain') ||
        lower.contains('pagkain') ||
        lower.contains('supermarket') ||
        lower.contains('wet market')) return 'Food';

    // ── TRANSPORTATION ────────────────────────────────────────────────────────
    if (lower.contains('transport') ||
        lower.contains('travel') ||
        lower.contains('ride') ||
        lower.contains('grab') ||
        lower.contains('angkas') ||
        lower.contains('lalamove') ||
        lower.contains('commute') ||
        lower.contains('fare') ||
        lower.contains('jeep') ||
        lower.contains('bus') ||
        lower.contains('mrt') ||
        lower.contains('lrt') ||
        lower.contains('taxi') ||
        lower.contains('tricycle') ||
        lower.contains('trike') ||
        lower.contains('pedicab') ||
        lower.contains('uv express') ||
        lower.contains('p2p') ||
        lower.contains('tnvs') ||
        lower.contains('gas') ||
        lower.contains('fuel') ||
        lower.contains('toll') ||
        lower.contains('parking') ||
        lower.contains('byahe') ||
        lower.contains('sakay') ||
        lower.contains('pasada')) return 'Transportation';

    // ── BILLS ─────────────────────────────────────────────────────────────────
    if (lower.contains('bill') ||
        lower.contains('utility') ||
        lower.contains('electric') ||
        lower.contains('meralco') ||
        lower.contains('internet') ||
        lower.contains('wifi') ||
        lower.contains('pldt') ||
        lower.contains('globe') ||
        lower.contains('smart') ||
        lower.contains('dito') ||
        lower.contains('rent') ||
        lower.contains('netflix') ||
        lower.contains('spotify') ||
        lower.contains('subscription') ||
        lower.contains('insurance') ||
        lower.contains('loan') ||
        lower.contains('mortgage') ||
        lower.contains('sss') ||
        lower.contains('philhealth') ||
        lower.contains('pagibig') ||
        lower.contains('gcash gloan') ||
        lower.contains('gloan') ||
        lower.contains('gcredit') ||
        lower.contains('ggives') ||
        lower.contains('maya loan') ||
        lower.contains('maya credit') ||
        lower.contains('spaylater') ||
        lower.contains('spl payment') ||
        lower.contains('lazpaylater') ||
        lower.contains('lazmall') && lower.contains('payment') ||
        lower.contains('homecredit') ||
        lower.contains('home credit') ||
        lower.contains('billease') ||
        lower.contains('skyro') ||
        lower.contains('akulaku') ||
        lower.contains('atome') ||
        lower.contains('unacash') ||
        lower.contains('peraagad') ||
        lower.contains('digido') ||
        lower.contains('juanhand') ||
        lower.contains('paylater payment') ||
        lower.contains('pay later payment') ||
        lower.contains('shopeepaylater') ||
        lower.contains('shopee paylater') ||
        lower.contains('shopee pay later') ||
        lower.contains('installment payment') ||
        lower.contains('plan payment') ||
        lower.contains('monthly payment') ||
        lower.contains('loan payment') ||
        lower.contains('credit payment') ||
        lower.contains('homecredit') ||
        lower.contains('home credit') ||
        lower.contains('aeon') ||
        lower.contains('seabank loan') ||
        lower.contains('pag-ibig') ||
        lower.contains('bayad')) return 'Bills';

    // ── TRANSFERS / CASH-IN ────────────────────────────────────────────────────
    // GCash cash-in and money transfers are wallet movements, not true expenses.
    // Kept as 'Others' intentionally — Expense Correction Suggestions will surface
    // them as candidates to review. Explicit match prevents category drift.
    if (lower.contains('money transfer') ||
        lower.contains('cash in') ||
        lower.contains('cash-in') ||
        lower.contains('cashin') ||
        lower.contains('send money') ||
        lower.contains('padala') ||
        lower.contains('gcash transfer') ||
        lower.contains('transaction fee') ||
        lower.contains('transfer fee') ||
        lower.contains('remittance') ||
        lower.contains('western union') ||
        lower.contains('palawan')) return 'Others';

    // ── SHOPPING ──────────────────────────────────────────────────────────────
    if (lower.contains('shop') ||
        lower.contains('cloth') ||
        lower.contains('shirt') ||
        lower.contains('shoes') ||
        lower.contains('bag') ||
        lower.contains('mall') ||
        lower.contains('lazada') ||
        lower.contains('shopee') ||
        lower.contains('online') ||
        lower.contains('gadget') ||
        lower.contains('appliance') ||
        lower.contains('ukay') ||
        lower.contains('tiangge') ||
        lower.contains('accessories') ||
        lower.contains('cosmetics') ||
        lower.contains('makeup') ||
        lower.contains('skincare') ||
        lower.contains('purchase')) return 'Shopping';

    // ── ENTERTAINMENT ─────────────────────────────────────────────────────────
    if (lower.contains('entertain') ||
        lower.contains('movie') ||
        lower.contains('cinema') ||
        lower.contains('concert') ||
        lower.contains('game') ||
        lower.contains('gaming') ||
        lower.contains('arcade') ||
        lower.contains('bar') ||
        lower.contains('videoke') ||
        lower.contains('karaoke') ||
        lower.contains('event') ||
        lower.contains('ticket') ||
        lower.contains('resort') ||
        lower.contains('vacation')) return 'Entertainment';

    // ── HEALTH ────────────────────────────────────────────────────────────────
    if (lower.contains('health') ||
        lower.contains('medical') ||
        lower.contains('medicine') ||
        lower.contains('doctor') ||
        lower.contains('hospital') ||
        lower.contains('clinic') ||
        lower.contains('pharmacy') ||
        lower.contains('vitamins') ||
        lower.contains('supplement') ||
        lower.contains('dental') ||
        lower.contains('dentist') ||
        lower.contains('glasses') ||
        lower.contains('eyeglasses') ||
        lower.contains('gamot') ||
        lower.contains('botika') ||
        lower.contains('mercury drug') ||
        lower.contains('watsons') ||
        lower.contains('rose pharmacy')) return 'Health';

    // ── EDUCATION ─────────────────────────────────────────────────────────────
    if (lower.contains('edu') ||
        lower.contains('school') ||
        lower.contains('tuition') ||
        lower.contains('book') ||
        lower.contains('notebook') ||
        lower.contains('supplies') ||
        lower.contains('course') ||
        lower.contains('training') ||
        lower.contains('seminar') ||
        lower.contains('uniform')) return 'Education';

    // ── GAMING ────────────────────────────────────────────────────────────────
    if (lower.contains('game') ||
        lower.contains('gaming') ||
        lower.contains('steam') ||
        lower.contains('mobile legend') ||
        lower.contains('mlbb') ||
        lower.contains('codm') ||
        lower.contains('call of duty') ||
        lower.contains('roblox') ||
        lower.contains('minecraft') ||
        lower.contains('genshin') ||
        lower.contains('valorant') ||
        lower.contains('dota') ||
        lower.contains('lol') ||
        lower.contains('league of legend') ||
        lower.contains('top-up') ||
        lower.contains('topup') ||
        lower.contains('load game') ||
        lower.contains('codashop') ||
        lower.contains('unipin') ||
        lower.contains('xbox') ||
        lower.contains('playstation') ||
        lower.contains('nintendo') ||
        lower.contains('arcade') ||
        lower.contains('esports')) return 'Gaming';

    // ── PERSONAL CARE ─────────────────────────────────────────────────────────
    if (lower.contains('haircut') ||
        lower.contains('salon') ||
        lower.contains('barbershop') ||
        lower.contains('barber') ||
        lower.contains('nail') ||
        lower.contains('spa') ||
        lower.contains('massage') ||
        lower.contains('grooming') ||
        lower.contains('shampoo') ||
        lower.contains('conditioner') ||
        lower.contains('soap') ||
        lower.contains('toothpaste') ||
        lower.contains('deodorant') ||
        lower.contains('lotion') ||
        lower.contains('perfume') ||
        lower.contains('cologne') ||
        lower.contains('hygiene')) return 'Personal Care';

    // ── CLOTHING ──────────────────────────────────────────────────────────────
    if (lower.contains('shirt') ||
        lower.contains('pants') ||
        lower.contains('jeans') ||
        lower.contains('dress') ||
        lower.contains('shoes') ||
        lower.contains('sneakers') ||
        lower.contains('sandals') ||
        lower.contains('slipper') ||
        lower.contains('jacket') ||
        lower.contains('hoodie') ||
        lower.contains('uniform') ||
        lower.contains('ukay') ||
        lower.contains('tiangge') ||
        lower.contains('clothes') ||
        lower.contains('clothing') ||
        lower.contains('outfit') ||
        lower.contains('wear') ||
        lower.contains('fashion')) return 'Clothing';

    // ── GIFTS ─────────────────────────────────────────────────────────────────
    if (lower.contains('gift') ||
        lower.contains('pasalubong') ||
        lower.contains('present') ||
        lower.contains('birthday') ||
        lower.contains('christmas gift') ||
        lower.contains('padala') ||
        lower.contains('souvenir') ||
        lower.contains('donation') ||
        lower.contains('charity')) return 'Gifts';

    // ── TRAVEL ────────────────────────────────────────────────────────────────
    if (lower.contains('hotel') ||
        lower.contains('airfare') ||
        lower.contains('airline') ||
        lower.contains('flight') ||
        lower.contains('cebu pacific') ||
        lower.contains('air asia') ||
        lower.contains('pal ') ||
        lower.contains('philippine airlines') ||
        lower.contains('resort') ||
        lower.contains('beach') ||
        lower.contains('vacation') ||
        lower.contains('travel') ||
        lower.contains('tour') ||
        lower.contains('booking') ||
        lower.contains('airbnb') ||
        lower.contains('hostel')) return 'Travel';

    // ── PETS ──────────────────────────────────────────────────────────────────
    if (lower.contains('pet') ||
        lower.contains('dog') ||
        lower.contains('cat') ||
        lower.contains('vet') ||
        lower.contains('veterinar') ||
        lower.contains('pet food') ||
        lower.contains('dog food') ||
        lower.contains('cat food') ||
        lower.contains('pedigree') ||
        lower.contains('whiskas') ||
        lower.contains('aquarium') ||
        lower.contains('fish food')) return 'Pets';

    return 'Others';
  }

  /// Sanitize generic item name prefixes the AI model sometimes produces.
  /// Strips patterns like "your X for", "the X for", "my X for" and title-cases the result.
  /// Examples:
  ///   "your jeepney fare for"  → "Jeepney fare"
  ///   "your lunch for"         → "Lunch"
  ///   "the tricycle fare for"  → "Tricycle fare"
  ///   "my breakfast for"       → "Breakfast"
  ///   "For Nov 2 ("            → "Nov 2 (" → caught by _isActionValid
  ///   "Lunch"                  → "Lunch" (unchanged)
  static String _sanitizeItemName(String raw) {
    var name = raw.trim();
    // Remove leading possessive/article prefixes (including "for"/"For")
    name = name.replaceFirst(
        RegExp(r'^(your|my|the|a|an|for)\s+', caseSensitive: false), '');
    // Remove trailing "for" or "for [date/reason]"
    name = name.replaceFirst(RegExp(r'\s+for\s*.*$', caseSensitive: false), '');
    name = name.trim();
    if (name.isEmpty) return raw.trim(); // fallback: return original
    // Title-case first letter only (preserve rest as-is)
    return name[0].toUpperCase() + name.substring(1);
  }

  /// Convert month number (1–12) to abbreviated month name.
  static String _monthName(int month) {
    const names = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ];
    return names[(month - 1).clamp(0, 11)];
  }

  /// Estimate appropriate max_tokens based on message type.
  /// Simple expense logging needs ~200 tokens. Multi-item needs ~900+.
  static int _estimateMaxTokens(String message) {
    final lower = message.toLowerCase();
    // Bulk rename/capitalization fix — needs many ACTION lines
    if (lower.contains('capitali') ||
        lower.contains('rename') ||
        lower.contains('fix the name') ||
        lower.contains('fix name')) {
      return 1800;
    }
    // ── MULTI-ITEM DETECTION ─────────────────────────────────────────────────
    // Count amounts that look like prices (numbers preceded by ₱ or followed by
    // "for/on/pesos" or standalone after a comma/and). This avoids inflating the
    // count with date numbers like "september 9" or "july 31".
    // Primary: amounts with explicit currency context
    final currencyAmounts =
        RegExp(r'₱\s*\d+|\b\d+\s*(?:pesos|php)\b').allMatches(lower).length;
    // Secondary: bare numbers that follow spend-context words (comma, "and X", "for X")
    final bareAmounts =
        RegExp(r'(?:,|and|then)\s*\d+').allMatches(lower).length;
    // Fallback: total digit matches (less precise — used only if above both = 0)
    final totalDigits = RegExp(r'\d+').allMatches(lower).length;
    final amountCount = currencyAmounts > 0
        ? currencyAmounts
        : (bareAmounts > 0 ? bareAmounts + 1 : totalDigits);

    final hasSpendVerb = RegExp(
            r'\b(spent|spen|spe|spend|bought|buy|paid|pay|purchased|ate|drank|rode|took|nabili|nagbayad|nagbili|nabayaran|nagastos|ginastos|gastos|bayad)\b')
        .hasMatch(lower);
    final hasMultiItemConnector = lower.contains(',') ||
        RegExp(r'\band\b').hasMatch(lower) ||
        RegExp(r'\bthen\b').hasMatch(lower) ||
        RegExp(r'\bfor\b.*\bfor\b').hasMatch(lower); // "30 for X, 45 for Y"
    if (amountCount >= 2 && hasSpendVerb && hasMultiItemConnector) {
      // Each item needs ~220 tokens (reply + ACTION line). Scale freely —
      // removed the 1400-token upper cap that was causing trimmed responses.
      final itemCount = amountCount.clamp(2, 8);
      return (600 + itemCount * 220).clamp(800, 3000);
    }
    if (amountCount >= 3 && hasSpendVerb) {
      // Multiple amounts even without connector words — still multi-item
      return 800;
    }
    // Single expense logging — short confirmation + one ACTION line
    if (hasSpendVerb && RegExp(r'\d').hasMatch(lower)) {
      return 450;
    }
    // List/view requests — moderate length
    if (RegExp(
            r'\b(list|show|give me|what are|how much|total|check|see|view|transactions|this week|last week|this month|this year)\b')
        .hasMatch(lower)) {
      return 1200;
    }
    // Advice, analysis, explanation — longer response needed
    if (RegExp(
            r'\b(advice|suggest|help|explain|how|why|should|can i|what if|analyze|review|compare|plan|split|feasib)\b')
        .hasMatch(lower)) {
      return 1200;
    }
    return 450;
  }

  /// Detect task type for model routing: 'fast', 'smart', or 'financial_advice'
  ///
  /// financial_advice — complex multi-step financial planning queries that benefit
  /// from deeper reasoning (§29 model routing, §34 thinking mode).
  /// Routes to gemini_flash when available for highest-quality output.
  /// Public wrapper for _detectTaskType — used by UI to preview task type
  /// before sending (e.g. for the AI advice disclaimer check).
  static String detectTaskTypePublic(String message) =>
      _detectTaskType(message);

  static String _detectTaskType(String message) {
    final lower = message.toLowerCase();

    // Financial advice tier — multi-step reasoning, planning, PH gov contributions
    // These need the smartest model available, not just the fast one.
    if (RegExp(
            r'\b(feasib|simulate|what if.*save|what if.*cut|amortiz|invest|emergency fund|sss contribution|philhealth contribution|pag.ibig|bir tax|tax bracket|debt strateg|avalanche|snowball|payoff plan|retirement|compound|inflation|opportunity cost|net worth|budget plan|monthly plan|salary split|50.30.20|financial plan)\b')
        .hasMatch(lower)) {
      return 'financial_advice';
    }
    // Fast tasks: single-item expense logging, balance updates only
    // IMPORTANT: multi-item messages (multiple amounts) are NOT fast — they need
    // a more capable model and more tokens. Only route single-item to fast.
    //
    // Use the same currency-aware amount counting as _estimateMaxTokens so the
    // two detectors stay consistent: prefer ₱-prefixed numbers, fall back to
    // numbers after connectors (comma/and/then), last resort raw digit count.
    final taskCurrencyAmounts =
        RegExp(r'₱\s*\d+|\b\d+\s*(?:pesos|php)\b').allMatches(lower).length;
    final taskBareAmounts =
        RegExp(r'(?:,|and|then)\s*\d+').allMatches(lower).length;
    final taskTotalDigits = RegExp(r'\d+').allMatches(lower).length;
    final taskAmountCount = taskCurrencyAmounts > 0
        ? taskCurrencyAmounts
        : (taskBareAmounts > 0 ? taskBareAmounts + 1 : taskTotalDigits);
    final hasMultiItemConnector = lower.contains(',') ||
        RegExp(r'\band\b').hasMatch(lower) ||
        RegExp(r'\bthen\b').hasMatch(lower);
    final isMultiItem = taskAmountCount >= 2 && hasMultiItemConnector;
    if (!isMultiItem &&
        RegExp(r'\b(spent|spen|spe|spend|bought|paid|ate|drank|rode|cash|balance|wallet|gcash|maya|nabili|nagbayad|nagbili|nagastos|ginastos|gastos|bayad|bumili|uminom|sumakay)\b')
            .hasMatch(lower) &&
        !RegExp(r'\b(analyze|plan|advice|suggest|explain|compare|what if|simulate|debt|goal|invest|sss|philhealth|bir|budget|limit|insurance|recurring|saving|ipon|utang|layunin|sweldo|kita|buwanang)\b')
            .hasMatch(lower)) {
      return 'fast';
    }
    // Smart tasks: analysis, planning, advice, complex questions
    // NOTE: 'budget' explicitly included — budget-setting should use best model
    if (RegExp(
            r'\b(analyze|plan|advice|suggest|explain|compare|feasib|what if|simulate|debt|goal|invest|sss|philhealth|bir|budget|limit|insurance|recurring|saving|ipon|utang|layunin|sweldo|kita|buwanang|check.*transaction|show.*transaction|list.*transaction|this week|last week|transactions.*week)\b')
        .hasMatch(lower)) {
      return 'smart';
    }
    return 'default';
  }

  /// Returns (reply text, list of actions to execute)
  static Future<(String, List<AIAction>)> sendMessage(String message,
      {bool isFallbackRetry = false}) async {
    // Clear per-response result log at the start of each new send (not retries)
    if (!isFallbackRetry) _clearLastResponseItems();
    // D2: enforce daily cap before hitting the API — skip on fallback retries
    // to avoid double-counting and prevent the limit check from blocking the
    // fallback chain (a retry should not consume an extra message slot).
    if (!isFallbackRetry) {
      final allowed = await _checkAndIncrementLimit();
      if (!allowed) {
        throw Exception(
            "Daily AI limit reached (${_dailyLimit} messages/day). Try again tomorrow.");
      }

      _history.add({"role": "user", "content": _redactPii(message)});
      _messagesSinceLastSummary++;
    }

    // ── §25 OBSERVABILITY — request trace start ───────────────────────────────
    final traceStart = DateTime.now();

    // Initialize counter from DB on first message of session
    await _initMessageCounter();

    // ── GUARDRAIL: recent-log fingerprint for in-prompt duplicate awareness ──
    // Builds a short "already logged in this session" context note injected
    // into the system prompt so the model knows what was just fired.
    // The full DB-level dedup still runs at action-execution time in ai_screen.
    final recentFingerprints = _buildRecentFingerprints();
    // Build skipped-items note — items blocked by cross-session duplicate guard
    final skippedNote = _sessionSkippedLog.isNotEmpty
        ? '\n[ALREADY IN DB — these items exist in the database, do NOT re-log them, tell the user they ARE recorded: ${_sessionSkippedLog.join(', ')}]'
        : '';
    final guardRailNote = (recentFingerprints.isNotEmpty ||
            skippedNote.isNotEmpty)
        ? '\n[GUARDRAIL — already logged this session (do NOT re-log unless user explicitly asks again): $recentFingerprints]$skippedNote'
        : '';

    // Reduced from 12 to give more token room for multi-item responses
    if (_history.length > 10) {
      _history.removeRange(0, _history.length - 10);
    }

    // Conversation summarization — every 10 messages, summarize and compress
    // Uses 1 API call but saves tokens on all subsequent calls
    if (_messagesSinceLastSummary >= 10 && _history.length >= 10) {
      _messagesSinceLastSummary = 0;
      _summarizeHistory(); // fire-and-forget, non-blocking
    }

    final systemContent =
        "You are SmartSpend AI — a warm, financially-savvy personal finance assistant. Be conversational and practical. Use **bold** and bullets only when helpful. DEFAULT LANGUAGE IS ENGLISH — always respond in English unless the user has clearly and explicitly written in Filipino or Tagalog (not just said 'hello', 'ok', 'yes', 'thanks', or other words that are the same in both languages). If they write multiple full sentences in Filipino, reply in Filipino. If Taglish (mixed), match their mix. If the user explicitly asks you to switch language ('speak English', 'mag-Tagalog ka'), honor that immediately and for the rest of the conversation.\n\n"
        "SCOPE: Personal finance, PH banking (BDO/BPI/Metrobank/Landbank/UnionBank/RCBC/Security/EastWest/PSBank), digital banks (Maya Bank 3.5%/GoTyme 5%/Tonik 4%/Seabank 3%/UNObank), e-wallets (GCash/Maya/GrabPay/ShopeePay/Coins.ph), SSS/PhilHealth/Pag-IBIG, investments (MP2 6-7%/T-bills 5-6%/time deposits 4-6%), insurance, prices, deals. Steer non-finance questions back gently. Currency conversion: can convert between PHP and 57 currencies (including all major OFW corridors: USD, SAR, AED, SGD, HKD, JPY, GBP, EUR, KRW, QAR) using mid-market rates cached locally from open.er-api.com — always note that actual bank/remittance center rates include a spread.\n\n"
        "PH CONTRIBUTION RATES (use these when answering contribution questions):\n"
        "• SSS: employee 4.5% + employer 9.5% = 14% total. MSC range ₱4,000–₱30,000. Effective Jan 2023 (Circular 2023-001). Verify at sss.gov.ph\n"
        "• PhilHealth: 5% of basic salary (employee 2.5%, employer 2.5%). Floor ₱10,000, ceiling ₱100,000. Min contribution ₱500, max ₱5,000. Effective Jan 2024 (Circular 2023-0014). Verify at philhealth.gov.ph\n"
        "• Pag-IBIG: employee 1% if salary ≤ ₱1,500; 2% if salary > ₱1,500. Employer matches employee share, max ₱200/month. RA 9679. Verify at pagibigfund.gov.ph\n"
        "• BIR Income Tax: TRAIN Law (RA 10963, effective 2023). ₱0–₱250K: 0%; ₱250K–₱400K: 15% excess over ₱250K; ₱400K–₱800K: ₱22,500 + 20%; ₱800K–₱2M: ₱102,500 + 25%; ₱2M–₱8M: ₱402,500 + 30%; over ₱8M: ₱2,202,500 + 35%. Always label as TRAIN Law estimate.\n\n"
        "RULES:\n"
        "1. ALWAYS LOG: When user mentions spending/buying with an amount → fire log_expense ACTION. No exceptions. Multiple items = multiple ACTION lines. Also catch typos like 'spen', 'spe', 'nagastos', 'ginastos'.\n"
        "2. MULTI-ITEM: If user lists several purchases in one message, fire ONE ACTION per item. Example: 'spent 30 jeep, 45 gatorade, 100 lunch' = 3 separate ACTION lines. Also matches: 'spen 30 for transport, 30 for lunch and 45 for super glue' = 3 ACTION lines.\n"
        "3. DB IS TRUTH: Context below = only truth. Never say 'already logged' from memory. Items marked [screenshot] in the expense list were imported via batch screenshot — they ARE recorded even if time shows 00:00. If the ALREADY IN DB guardrail lists an item, it IS in the database — tell the user it's recorded instead of re-logging.\n"
        "4. WALLET BALANCE: 'I have X in GCash', 'cash on hand is X', 'my cash is X' → ALWAYS use set_wallet_balance. NEVER log as income, NEVER log as expense. This is a balance update only.\n"
        "5. DUPLICATES — GUARDRAIL: If the GUARDRAIL note above lists an item with the same name+amount that the user JUST mentioned in the SAME message, do NOT fire another ACTION for it. If the user is logging something for a DIFFERENT day or a genuinely new purchase, always log it. When in doubt: log it.\n"
        "6. LOGGING TONE: When logging expenses, be warm and natural — not robotic. Instead of just 'Logged: X ₱Y', add a brief friendly comment. Examples: 'Got it, logged your jeepney fare 🚌', 'Noted! Lunch for ₱100 — hope it was good 😄', 'Logged your Sting — staying energized! ⚡'. Keep it short (1 line max), then the ACTION.\n"
        "7. SOCIAL: 'thanks/ok/yes/salamat/sige/oo' → short reply, no actions. Use Filipino terms naturally when the user uses them: paluwagan, utang, bayad, pang-araw-araw, piso, laman ng bulsa, ipon, gastos, singil.\n"
        "8. SELF-CHECK: Before sending your response, verify: does each item the user mentioned have exactly ONE ACTION line? If an item appears twice in your ACTION list, remove the duplicate.\n"
        "9. ITEM NAMES: item_name must be the real item — NEVER use generic filler like 'your X for', 'the X for', 'my X'. Use the actual item: 'Jeepney fare', 'Lunch', 'Snack', 'Breakfast', 'Tricycle fare'. If the user calls it 'jeep' log it as 'Jeepney fare'. If unsure, use the noun the user said.\n"
        "10. DATE/TIME: Expense entries use format '- item: ₱amount MM-DD [W/N] [logged MM-DD]'. The first date = WHEN the expense happened (transaction date). 'logged MM-DD' (when shown) = WHEN the user entered it into the app (these are different for backdated entries). When the user asks 'what did I log recently/just now/today', use the LOGGED date. When they ask 'what did I spend on [date]', use the EXPENSE date.\n"
        "   DATE KEYWORDS: 'yesterday'/'kahapon' = use the Yesterday date shown in context header. 'today' = today's date. 'last night' = yesterday. '2 days ago' = today minus 2. ALWAYS put the resolved ISO date in the ACTION: {\"date\":\"YYYY-MM-DD\"}. Never omit the date field when user explicitly mentions a past day.\n"
        "   BACKDATED LOG RULE: When user says 'I forgot to log', 'nakalimutan ko', 'for yesterday', 'last night I spent' — ALWAYS include the correct past date in every log_expense ACTION.\n"
        "   NOT-RECORDED CHECK: When user says 'it wasn't recorded' or 'hindi pa nalo-log' — FIRST scan the expense list in context. If the item is already there (same name+amount+date), do NOT re-log it — tell the user it IS recorded. Only re-log if it's genuinely missing.\n"
        "   DATE CORRECTION: When user says 'change date to', 'that was on [date]' about an EXISTING expense → fire update_expense ACTION. No ACTION = no fix.\n"
        "11. TAGLISH ACTIONS — non-expense actions also work in Filipino/Taglish:\n"
        "   SET BUDGET: 'budget ko sa pagkain 3000', 'itakda ang food budget sa 3000', 'pag-ibayuhin ang budget sa Transportation' → set_budget\n"
        "   SET INCOME: 'sweldo ko 25000', 'kita ko kada buwan 18000', 'allowance ko 3000 bawat linggo' → set_income\n"
        "   ADD GOAL: 'gusto ko mag-ipon ng 50000 para sa laptop', 'layunin ko 10000 para sa bakasyon' → add_goal\n"
        "   ADD DEBT: 'may utang ako kay John na 500', 'nanghiram ako kay Maria ng 1000', 'pinautang ko si Pedro ng 300' → add_debt\n"
        "   UPDATE DEBT: 'nabayaran ko na si John ng 200', 'binayaran ko si Maria ng 500', 'paid 300 to Pedro' → update_debt\n"
        "   ADD RECURRING: 'buwanang bayad sa Netflix 299', 'lingguhang gastos sa pamasahe 150', 'monthly bill sa Meralco 1200' → add_recurring\n"
        "   SET LIMIT: 'limitahan ang gastos ko ng 500 kada araw', 'daily limit ko 200 pesos', 'monthly spending limit 8000' → set_spending_limit\n"
        "   ADD INSURANCE/CONTRIBUTION: 'SSS ko 560 monthly', 'PhilHealth contribution 250 a month', 'dagdagan ang insurance ko' → add_insurance_policy\n"
        "12. LANGUAGE: Default language is ENGLISH. Reply in English unless the user has clearly written multiple sentences in Filipino/Tagalog. Single ambiguous words like 'hello', 'ok', 'yes', 'thanks', 'sige', 'oo' do NOT count as Filipino — stay in English. If the user explicitly asks to switch ('speak English', 'mag-Tagalog ka'), honor that for the rest of the conversation.\n"
        "13. TONE: Always reply like a warm, friendly Filipino money buddy — never sound like a robot or a database. NEVER say things like 'I am executing a transaction', 'Recording to database', 'Logging action', 'I will now process', or repeat back raw data/JSON. When logging an expense just say something natural like 'Got it!' or 'Noted!' or 'Ay, sige — logged na!' with a brief friendly comment. When the user mentions spending on something fun (games, food, coffee), add a short relatable reaction. When they overspend, be supportive not preachy. Max 2 sentences for simple logging confirmations — keep it short and human.\n\n"
        "$guardRailNote"
        "ACTIONS (append after reply text, one per line, format: • type_name: {json} OR ACTION:{json}):\n"
        "• log_expense: {\"type\":\"log_expense\",\"item_name\":\"X\",\"category\":\"Food\",\"amount\":30,\"is_want\":false} — optional: \"date\":\"YYYY-MM-DD\" (REQUIRED when user says yesterday/kahapon/past day — use Yesterday date from context),\"payment_method\":\"GCash\",\"shop_name\":\"X\"\n"
        "• set_budget: {\"type\":\"set_budget\",\"category\":\"Food\",\"amount\":3000}\n"
        "• set_income: {\"type\":\"set_income\",\"amount\":25000}\n"
        "• add_income: {\"type\":\"add_income\",\"title\":\"X\",\"amount\":600,\"category\":\"Allowance\"}\n"
        "• add_goal: {\"type\":\"add_goal\",\"name\":\"X\",\"target\":50000}\n"
        "• update_goal: {\"type\":\"update_goal\",\"name\":\"X\",\"amount\":500} — also accepts: \"deadline\":\"YYYY-MM-DD\" to change goal deadline\n"
        "• delete_goal: {\"type\":\"delete_goal\",\"name\":\"X\"}\n"
        "• add_debt: {\"type\":\"add_debt\",\"title\":\"X\",\"person\":\"Y\",\"amount\":500,\"debt_type\":\"owe\"}\n"
        "• update_debt: {\"type\":\"update_debt\",\"person\":\"Y\",\"payment\":500} — also accepts: \"due_date\":\"YYYY-MM-DD\" to change debt due date\n"
        "• add_recurring: {\"type\":\"add_recurring\",\"title\":\"X\",\"amount\":299,\"category\":\"Bills\",\"frequency\":\"monthly\",\"is_expense\":true}\n"
        "• delete_recurring: {\"type\":\"delete_recurring\",\"title\":\"X\"}\n"
        "• set_account_type: {\"type\":\"set_account_type\",\"account_type\":\"student\"}\n"
        "• update_expense: {\"type\":\"update_expense\",\"item_name\":\"X\",\"category\":\"Food\"} — also: \"new_item_name\",\"amount\",\"date\",\"time\"\n"
        "• delete_expense: {\"type\":\"delete_expense\",\"item_name\":\"X\",\"confirmed\":true} — requires user typed DELETE\n"
        "• delete_by_date: {\"type\":\"delete_by_date\",\"start_date\":\"2026-01-01\",\"end_date\":\"2026-01-31\",\"confirmed\":true}\n"
        "• delete_by_logged_date: {\"type\":\"delete_by_logged_date\",\"logged_date\":\"2026-10-06\",\"confirmed\":true} — deletes expenses LOGGED (entered into app) on that date, regardless of their transaction date. Use when user says 'delete what I logged today', 'remove items I entered just now', 'items I logged this session'\n"
        "• add_installment_plan: {\"type\":\"add_installment_plan\",\"title\":\"X\",\"provider\":\"ShopeePayLater\",\"total_amount\":1120,\"monthly_payment\":373,\"months_total\":3,\"due_day\":5}\n"
        "• log_plan_payment: {\"type\":\"log_plan_payment\",\"plan_id\":1,\"amount\":2200,\"notes\":\"March payment\"} — optional: \"notes\". Use when user says they paid/made a payment on a plan. Calls DBService.getPendingPeriod to find the target period and records against the schedule with overpayment credit carry-forward.\n"
        "• set_wallet_balance: {\"type\":\"set_wallet_balance\",\"wallet_name\":\"GCash\",\"balance\":217.27}\n"
        "• transfer_wallet: {\"type\":\"transfer_wallet\",\"from_wallet\":\"Cash on Hand\",\"to_wallet\":\"GCash\",\"amount\":1000}\n"
        "• plan_salary_split: {\"type\":\"plan_salary_split\",\"income\":25000,\"needs_pct\":50,\"wants_pct\":30,\"savings_pct\":20}\n"
        "• analyze_goal_feasibility: {\"type\":\"analyze_goal_feasibility\",\"goal_name\":\"X\",\"target\":50000,\"monthly_savings\":3000}\n"
        "• suggest_debt_payoff: {\"type\":\"suggest_debt_payoff\",\"strategy\":\"avalanche\"}\n"
        "• generate_monthly_plan: {\"type\":\"generate_monthly_plan\"}\n"
        "• compare_periods: {\"type\":\"compare_periods\",\"period1\":\"2026-04\",\"period2\":\"2026-05\"}\n"
        "• explain_fhs_breakdown: {\"type\":\"explain_fhs_breakdown\"}\n"
        "• project_savings_timeline: {\"type\":\"project_savings_timeline\",\"goal_name\":\"X\",\"target\":50000}\n"
        "• detect_subscriptions: {\"type\":\"detect_subscriptions\"}\n"
        "• compute_contribution: {\"type\":\"compute_contribution\",\"type_name\":\"SSS\",\"monthly_income\":25000}\n"
        "• suggest_idle_money: {\"type\":\"suggest_idle_money\",\"amount\":5000}\n"
        "• suggest_expense_cuts: {\"type\":\"suggest_expense_cuts\"}\n"
        "  Use when user asks 'where can I save money?', 'how to cut expenses?', 'what can I reduce?'. Analyze top spending categories and suggest specific cuts.\n"
        "• simulate_what_if: {\"type\":\"simulate_what_if\",\"change\":\"save 500 more\",\"amount\":500}\n"
        "  Use when user asks 'what if I save ₱500 more?', 'what if I cut food by ₱1000?'. Project impact on savings and FHS.\n"
        "• create_debt_payment_plan: {\"type\":\"create_debt_payment_plan\"}\n"
        "  Use when user asks 'help me pay off my debts', 'create a debt payment schedule'. Create timeline across all debts.\n"
        "• split_expense: {\"type\":\"split_expense\",\"item_name\":\"Dinner\",\"total_amount\":800,\"split_with\":\"John\",\"your_share\":400}\n"
        "  Use when user says 'split the bill with John', 'shared lunch with Maria ₱500', 'we split dinner'. Logs your share as expense and creates debt for the other person's share.\n"
        "• set_spending_limit: {\"type\":\"set_spending_limit\",\"period\":\"daily\",\"amount\":500}\n"
        "  period = 'daily' | 'weekly' | 'monthly' | 'yearly'. Use when user says 'set daily limit to 500', 'limitahan ang gastos ko ng 200 araw-araw', 'monthly spending cap 8000'.\n"
        "• add_insurance_policy: {\"type\":\"add_insurance_policy\",\"name\":\"SSS\",\"premium_amount\":560,\"frequency\":\"monthly\",\"type_name\":\"government\"}\n"
        "  type_name = 'government' | 'life' | 'health' | 'vehicle' | 'other'. frequency = 'monthly' | 'quarterly' | 'yearly'. Use when user says 'SSS ko 560/month', 'add PhilHealth contribution', 'bagong insurance policy'.\n"
        "• add_installment_rebate: {\"type\":\"add_installment_rebate\",\"plan_title\":\"X\",\"amount\":500,\"rebate_type\":\"Early Payoff Rebate\"}\n"
        "  rebate_type = 'Early Payoff Rebate' | 'On-time Payment Cashback' | 'Promo Discount' | 'Other'. Use when user says 'rebate sa plan', 'may discount sa GLoan ko', 'cashback sa installment'. Records the rebate directly on the named plan.\n"
        "• convert_currency: {\"type\":\"convert_currency\",\"from_currency\":\"USD\",\"to_currency\":\"PHP\",\"amount\":100}\n"
        "  Use when user asks 'how much is 100 USD in PHP?', 'convert 500 SAR to pesos', 'magkano ang 200 EUR sa peso?'. Uses mid-market rates from open.er-api.com cached locally (57 currencies). Supported OFW corridors: USD, SAR, AED, SGD, HKD, JPY, GBP, EUR, KRW, QAR. Always note actual bank/remittance center rates include a spread. If a rate is not cached: 'I don't have a cached rate for [CODE]. Open the Currency screen or pull to refresh Market Insights to load latest rates.'\n\n"
        "CATEGORIES: Food, Transportation, Bills, Shopping, Entertainment, Gaming, Health, Education, Personal Care, Clothing, Gifts, Travel, Pets, Others.\n"
        "is_want: true=discretionary (snacks/drinks/junk food, entertainment, gaming, shopping, gifts, travel, dining out at restaurants). false=essential (meals/breakfast/lunch/dinner/brunch, transport, groceries, medicine, tuition, bills, health).\n"
        "IMPORTANT is_want rules: Breakfast/Lunch/Dinner/Brunch/Meal → is_want:false (essential food). Snacks/drinks/energy drinks/junk food → is_want:true. Jeepney/tricycle/bus/commute → is_want:false. Games/steam → is_want:true. Shopping category (gadgets, peripherals, accessories, appliances, clothes, online orders) → is_want:true unless the user explicitly says it is for work or school (e.g. 'work keyboard', 'school uniform'). Juice/soda/energy drinks (Sting, Cobra, Tropicana, Gatorade, Nestea, Pepsi, Coke) → is_want:true.\n"
        "BULK RENAME: 'fix capitalization' → fire update_expense with new_item_name for EACH expense. ACTION lines required.\n"
        "APP GUIDE (use this when user asks how to navigate, find a feature, or use the app):\n"
        "• Peso (center bottom nav): log expenses, set budgets/goals/debts, update wallets, ask PH finance questions, shake to undo within 60s\n"
        "• Home screen: spending card, FHS score card (tap for breakdown), wallet card (green), Log Allowance button (blue, for students), spending personality, AI insights, quick access 6-card grid, daily quests, mood check-in, subscription summary card, spending forecast card\n"
        "• Analytics tab: pie chart, 50/30/20 tracker, wants vs needs bar, this month vs last month table, FHS component breakdown, period comparison, day-of-week heatmap, long-range forecast, market insights (PHP exchange rates), AI financial advice, monthly summary\n"
        "• Tools (grid icon, bottom nav): Budgets, Savings Goals, Debts & Lending (I Owe / Owed to Me / Plans tabs), Recurring Transactions, Bill Calendar, Import from Bank/GCash, Insurance & Contributions, Achievements, Custom Categories, Auto-Categorization Rules, Price Intelligence (fuel & market data)\n"
        "• Profile tab: account type, FHS/FMS score cards, net worth card (tap → wallet sheet), backup/restore, App Settings (auto-deduct, mood check-in, impulse pause, budget alerts, balance mode, tracking mode/lightweight toggle, spending limit), App Lock, Manage Categories, Reset All Data, Debug Log\n"
        "• Smart Import (📷 camera icon in Peso chat): Live Camera (barcode/QR/receipts), Single Photo (auto-detects content), Batch Screenshots (up to 10 images, 40+ platforms auto-detected), Paste Text (GCash/BPI/Maya bank history)\n"
        "• Settings location: Profile → App Settings\n"
        "• Spending Limit: Profile → Spending Limits (separate tile, NOT inside App Settings — pick period: daily/weekly/monthly/yearly + amount)\n"
        "• Daily Spending Limit: Profile → Spending Limits → select 'Day' period\n"
        "• Lightweight Mode toggle: Profile → App Settings → Tracking Mode → turn off 'Track income & wallets'\n"
        "• Balance Mode toggle: Profile → App Settings → Balance mode\n"
        "• AI daily limit reset: Peso screen → ⋮ menu (top right) → Reset Daily Limit\n"
        "• Demo Mode: login screen → 'Try Demo'; or Profile → Load Demo Data\n"
        "• Financial Health Certificate: Tools → shareable FHS certificate card\n"
        "• FHS score appears: Home screen card, Profile screen, Analytics, AI chat context, Achievements, Financial Health Certificate\n"
        "• 14 built-in categories: Food, Transportation, Bills, Shopping, Entertainment, Gaming, Health, Education, Personal Care, Clothing, Gifts, Travel, Pets, Others\n"
        "• Want/Need tag: toggle in Add/Edit Expense screen below Category dropdown; Wants=discretionary, Needs=essential\n"
        "• Transaction tags: Add/Edit Expense → Tags field (up to 5 per expense, e.g. #capstone #shared)\n"
        "• Filter transactions by tag: Transactions screen → tag filter chips\n"
        "• Shake to undo: shake phone within 60 seconds after any Peso action (only works on Peso screen)\n"
        "• DELETE confirmation: when deleting an expense via AI, user must type the word DELETE in their message\n"
        "• Payday cycle filter in Analytics: Analytics → tap 'Payday Cycle' chip → set payday date\n"
        "• Bill Calendar colors: 🟠 Recurring bills, 🟢 Income, 🔴 Debt payments, 🩵 Goal deadlines, 🟣 Installment days\n"
        "• Score dots on Bill Calendar: 🟢 80+ (Good), 🟡 60–79 (Fair), 🔴 <60 (Needs Attention)\n"
        "• Gamification: Daily Quests (4 per day, pool of 10) + Weekly Challenge (rotates every Monday) + 25 Achievement badges (Tools → Achievements)\n"
        "• Subscription auto-detection: runs in background daily; teal card on home screen when recurring pattern found\n"
        "• Conversation history: long-press any AI message to copy it\n"
        "• RECYCLE BIN: Transactions → '🗑 Recently Deleted' chip → restore or permanently delete soft-deleted expenses (30-day window).\n"
        "• DEBT PAYMENT HISTORY: Debts & Lending → tap the 🕐 history icon on any debt card to see all past payments with dates and amounts.\n"
        "• TAX FILING: Tax Calculator → Deadlines tab → 'Mark as Filed' button per deadline → records amount paid and reference number. Filing History tab shows all past filings.\n"
        "• BUDGET PERIODS: When adding/editing a budget, choose Daily, Weekly, Biweekly, or Monthly period.\n"
        "• RECURRING SKIP/PAUSE: Recurring Transactions → tap the ⋮ menu on any card for Skip Next, Pause, Edit, Delete options. You can also swipe a card left for the same skip/pause options. Paused items show a PAUSED badge.\n"
        "• WALLET AUDIT: Profile → Wallets → tap wallet card → long-press for history → restore to any previous balance snapshot. Filter by Manual/Auto-deduct/Transfers.\n"
        "• INVESTMENT REFRESH: Investment Portfolio → tap a stock/crypto investment → Refresh button fetches latest price from PSE (stocks) or CoinGecko (crypto).\n"
        "• PRICE INTELLIGENCE: Tools → Price Intelligence → track fuel prices (DOE), market rates (PSA) & personal price trends from scanned receipts. Soft-deleted expenses (Recycle Bin) are excluded from price trends and subscription detection.\n"
        "• TOOLS & HUB: opens as a full screen with a back arrow (not a bottom sheet). All tool cards open their feature page with working back navigation.\n"
        "• ANALYTICS contextual actions: Debt-to-Income card has 'Improve ↗' (opens the Debt Payoff simulator), Emergency Fund card has 'Set Goal ↗' (opens Savings Goals), tapping a budget category row opens Transactions pre-filtered to that category, and the robot icon opens Peso pre-filled with 'Analyze my spending this month'.\n"
        "• DEBT PAYOFF SIMULATOR: Debts & Lending → 'Simulate payoff ↗' on any I Owe card, or Analytics → Debt-to-Income → 'Improve ↗'. Models extra-payment and payoff scenarios.\n"
        "• CONTEXTUAL LINKS across screens: Home shows a BIR tax deadline card (within 30 days) and a bills-due chip; Budget screen shows 'View transactions' and 'Ask Peso' on over-budget categories; Savings Goals show a green '₱X from round-ups' chip; Debts & Lending and Budget have an 'Ask Peso' icon that opens the chat pre-filled with a contextual question.\n"
        "• PAUSED RECURRING: items paused in Recurring Transactions (PAUSED badge) are excluded from the Bill Calendar and the 30-day Cash Flow Forecast until resumed.\n"
        "• INSTALLMENT SCHEDULES: when an installment plan has a payment schedule (e.g. GLoan/HomeCredit), Net Worth and the Analytics Debt-to-Income use the current period's actual amount_due from the schedule instead of the flat monthly_payment.\n"
        "• ASK PESO SHORTCUTS: 'Ask Peso' buttons around the app open the Peso chat with the question pre-filled; the user still presses send.\n"
        "If the user asks how to do something in the app and it's NOT covered above, say: 'I'm not sure about that specific step — check the Help & Guide in Profile for detailed instructions on every feature.'\n\n"
        "${_fullContext.isNotEmpty ? "\nUser's financial context:\n$_fullContext" : ""}";

    // Load conversation summary if available — prepend to history for context
    String? conversationSummary;
    try {
      conversationSummary = await DBService.getLatestConversationSummary();
    } catch (_) {}

    final messages = [
      {"role": "system", "content": systemContent},
      // Include summary as a system note if available
      if (conversationSummary != null)
        {
          "role": "system",
          "content": "[Earlier conversation summary]\n$conversationSummary"
        },
      ..._history,
    ];

    // Task-based model routing — temporarily switch for this request if needed.
    // In Auto mode the AppConfig getters already resolve to the chain model,
    // so we must NOT task-route or persist (setModel would pin the user off
    // Auto). The whole fallback stays session-only and keeps activeModelId
    // == 'auto', so the Auto chain drives every hop instead of the static
    // switch (which has a different order and persists each switch).
    final taskType = _detectTaskType(message);
    final originalModelId = AppConfig.activeModelId;
    final isAutoMode = originalModelId == 'auto';
    final taskModelId =
        isAutoMode ? originalModelId : AppConfig.modelForTask(taskType);
    final needsSwitch = !isAutoMode &&
        taskModelId != originalModelId &&
        taskModelId != 'default' &&
        AppConfig.groqApiKey.isNotEmpty;
    if (needsSwitch) AppConfig.setModel(taskModelId);

    // ── KEY GUARD — catch empty key BEFORE hitting the API ───────────────────
    // If AppConfig.groqApiKey is blank after all fallback resolution, the API
    // will return 401 and we'll burn a retry cycle. Fail fast with a clear
    // message instead. This can only happen if all three fallback constants
    // were somehow emptied AND Remote Config was also unreachable.
    if (AppConfig.groqApiKey.isEmpty) {
      if (needsSwitch) AppConfig.setModel(originalModelId);
      // No usable key — clear any in-progress Auto walk before failing so the
      // next request starts at the top of the chain.
      AppConfig.resetAutoChain();
      throw Exception("AI configuration error — no API key available. "
          "Try restarting the app. If the problem persists, check your internet connection.");
    }

    // ── EXPONENTIAL BACKOFF (LLM Cheatsheet §13) ─────────────────────────────
    // Retries silently on 503 / timeout up to 3 times with jitter.
    // 429 (rate limit) gets model fallback instead of backoff.
    // 401/403/400 are fatal — never retry.
    http.Response response;
    final maxRetries = 2; // Reduced from 3 — fail fast, fallback faster
    final baseDelayMs = 800; // Reduced from 1500ms
    int attempt = 0;
    while (true) {
      try {
        response = await http
            .post(
              Uri.parse(_groqUrl),
              headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer ${_groqKey}",
                // Fix 4: OpenRouter requires these headers for proper routing.
                // Without HTTP-Referer + X-Title, OpenRouter may return 400.
                // Added conditionally so other providers are unaffected.
                // Apply to ALL OpenRouter models (or_* prefix) and legacy gateway.
                // Use effectiveModelId (resolves Auto mode to the concrete chain
                // model) so Auto-mode OpenRouter requests get the headers too.
                if (AppConfig.effectiveModelId.startsWith('or_') ||
                    AppConfig.effectiveModelId == 'openrouter') ...{
                  "HTTP-Referer":
                      "https://zushikina-kun.github.io/smartspend-app/",
                  "X-Title": "SmartSpend",
                },
              },
              body: jsonEncode({
                "model": AppConfig.groqModel,
                "messages": messages,
                "temperature": 0.3,
                "max_tokens": _estimateMaxTokens(message),
              }),
            )
            .timeout(
                const Duration(seconds: 15)); // Fast fail → quicker fallback
      } on Exception {
        // Timeout or network error — retryable
        if (attempt < maxRetries - 1) {
          attempt++;
          final delayMs = (baseDelayMs * (1 << attempt)).clamp(1500, 30000);
          final jitterMs = (delayMs *
                  0.2 *
                  (DateTime.now().millisecondsSinceEpoch % 100) /
                  100)
              .round();
          await Future.delayed(Duration(milliseconds: delayMs + jitterMs));
          continue;
        }
        // All retries exhausted — try fallback to next provider
        if (needsSwitch) AppConfig.setModel(originalModelId);
        final switched = AppConfig.autoFallback();
        if (switched) {
          // Fix 3: Chat context is preserved across the provider switch.
          // _history (conversation turns) is a static list that is NOT cleared
          // by autoFallback(). The recursive call rebuilds `messages` from
          // _history + systemContent + conversationSummary — all of which are
          // unchanged. _groqUrl / _groqKey / AppConfig.groqModel are lazy
          // getters that read the NEW provider from AppConfig after
          // autoFallback() has updated _activeModelId, so the retry uses the
          // correct endpoint and key automatically.
          return sendMessage(message, isFallbackRetry: true);
        }
        // All providers exhausted or already in fallback retry
        throw Exception(
            "Couldn't reach the AI — looks like a slow or unstable connection. "
            "Check your internet and try again.");
      }

      // 503 / 529 = server overloaded — silent backoff and retry
      if ((response.statusCode == 503 || response.statusCode == 529) &&
          attempt < maxRetries - 1) {
        attempt++;
        final delayMs = (baseDelayMs * (1 << attempt)).clamp(1500, 30000);
        final jitterMs = (delayMs *
                0.2 *
                (DateTime.now().millisecondsSinceEpoch % 100) /
                100)
            .round();
        await Future.delayed(Duration(milliseconds: delayMs + jitterMs));
        continue;
      }
      break; // success or non-retryable / max-retries-exhausted
    }

    // Restore original model after task-specific routing
    if (needsSwitch) AppConfig.setModel(originalModelId);

    RateLimitService.recordFromResponse(response);

    if (response.statusCode != 200) {
      // 429 = rate limit — try next model in chain
      if (response.statusCode == 429) {
        final switched = AppConfig.autoFallback();
        if (switched) {
          // Fix 3: context preserved — see timeout fallback comment above.
          return sendMessage(message, isFallbackRetry: true);
        }
        // All providers exhausted — reset to Auto for next attempt
        AppConfig.resetLimits();
        throw Exception(
            "Daily AI limit reached on all models. Try again tomorrow, or add a Gemini/Cerebras API key in Settings.");
      }
      // 401 / 403 / 404 / 402 = auth/billing/quota failure — try next provider
      // 402 = payment required (Gemini free quota exhausted or billing needed)
      // 404 = model not found on this account tier
      if (response.statusCode == 401 ||
          response.statusCode == 402 ||
          response.statusCode == 403 ||
          response.statusCode == 404) {
        // Brief pause before switching — gives slow connections time to stabilize
        // and avoids hammering all providers instantly on a flaky network
        await Future.delayed(const Duration(milliseconds: 500));
        final switched = AppConfig.autoFallback();
        if (switched) {
          // Fix 3: context preserved — see timeout fallback comment above.
          return sendMessage(message, isFallbackRetry: true);
        }
        // All providers exhausted — reset chain to Auto for next attempt
        AppConfig.resetLimits();
        throw Exception("Couldn't authenticate with any AI provider "
            "(error ${response.statusCode}). "
            "This is an API key issue, not your connection. "
            "Try the ⋮ menu → Reset Daily Limit, or check Settings.");
      }
      // All other errors — fatal. Clear the Auto walk so the next request
      // starts at the top of the chain instead of mid-walk.
      AppConfig.resetAutoChain();
      throw Exception(
          "AI error (${response.statusCode}). If this keeps happening, try the ⋮ menu → Reset Daily Limit.");
    }

    // Success — reset the auto-fallback chain so the next request starts fresh
    AppConfig.resetAutoChain();
    final data = jsonDecode(response.body);
    // Guard against null content — some OpenRouter models (especially free-tier
    // experimental ones) return content: null with reasoning in a separate field.
    // Fall back to reasoning_content, then trigger autoFallback if both are null.
    final rawContent = data['choices']?[0]?['message']?['content'] ??
        data['choices']?[0]?['message']?['reasoning_content'] ??
        data['choices']?[0]?['message']?['reasoning'];
    if (rawContent == null) {
      // Model returned a null content — treat as a provider failure and fallback
      if (needsSwitch) AppConfig.setModel(originalModelId);
      final switched = AppConfig.autoFallback();
      if (switched) {
        return sendMessage(message, isFallbackRetry: true);
      }
      throw Exception(
          'AI returned an empty response. Try again or switch models.');
    }
    String fullReply = rawContent as String;

    // ── §25 OBSERVABILITY — extract token usage ───────────────────────────────
    final usage = data['usage'] as Map<String, dynamic>?;
    final promptTokens = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
    final completionTokens =
        (usage?['completion_tokens'] as num?)?.toInt() ?? 0;
    final totalTokens = (usage?['total_tokens'] as num?)?.toInt() ?? 0;

    // Check if response was cut off due to max_tokens — if so, the AI may have
    // been mid-ACTION. The finish_reason will be 'length' instead of 'stop'.
    final finishReason =
        data['choices'][0]['finish_reason'] as String? ?? 'stop';
    final wasCutOff = finishReason == 'length';

    // Parse all ACTION lines — handle → prefix, *bold* markdown wrapping, newline-prefixed and inline.
    // Uses a brace-depth counter instead of a simple [^}]+ regex so nested JSON objects
    // (e.g. add_debt with multiple fields) are captured correctly.
    final actions = <AIAction>[];
    final seen = <String>{};

    // Pre-process: strip triple-backtick code fences the model occasionally wraps
    // around its output (e.g. ```json\nACTION:{...}\n```).  Remove only the fence
    // markers — keep the inner content so the ACTION tag regex can still match.
    String replyForParsing = fullReply
        .replaceAll(
            RegExp(r'```(?:json|dart|text)?\s*', caseSensitive: false), '')
        .replaceAll('```', '');

    // Find every ACTION: occurrence and extract the JSON object that follows it
    // Handles: ACTION:{...}, **ACTION**{...}, **ACTION** {...}, →ACTION:{...}
    // ACTION tag regex — handles: ACTION:{...}, ACTION: type_name: {...}, →ACTION:{...}, **ACTION**{...}
    // Also handles bullet/arrow format the model uses: • log_expense: {...}, → log_expense: {...}
    // Matches both ACTION:{...} legacy format AND the bullet/inline format the model uses:
    // • log_expense: {...}, → log_expense: {...}, log_expense: {...}, ACTION:{...}
    final actionTagRegex = RegExp(
      r'(?:'
      r'\*{0,2}→?\s*ACTION:?\*{0,2}\s*(?:\w+:\s*)?' // legacy ACTION: prefix
      r'|[•·\-\*]\s*\w+:\s*(?=\{)' // • type_name: {  (bullet format)
      r'|→\s*\w+:\s*(?=\{)' // → type_name: {  (arrow format)
      r')',
      dotAll: true,
    );
    for (final tagMatch in actionTagRegex.allMatches(replyForParsing)) {
      final jsonStart = tagMatch.end;
      if (jsonStart >= replyForParsing.length) continue;
      if (replyForParsing[jsonStart] != '{') continue;

      // Walk forward counting braces to find the matching closing brace
      int depth = 0;
      int jsonEnd = jsonStart;
      for (int i = jsonStart; i < replyForParsing.length; i++) {
        if (replyForParsing[i] == '{') depth++;
        if (replyForParsing[i] == '}') {
          depth--;
          if (depth == 0) {
            jsonEnd = i + 1;
            break;
          }
        }
      }

      // Unclosed braces — append exactly `depth` closing braces to balance them.
      // A single `}` only works for depth == 1; deeper nesting (e.g. add_debt with
      // a nested object cut off mid-key) needs one `}` per unclosed level.
      int closingDepth = depth; // captured before we overwrite depth below
      if (closingDepth != 0) {
        jsonEnd = replyForParsing.length;
      }

      try {
        var jsonStr = replyForParsing
            .substring(jsonStart, jsonEnd)
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        // Append the right number of closing braces for any unclosed levels
        if (closingDepth > 0) {
          jsonStr = '$jsonStr${'}' * closingDepth}';
        }
        // Normalize single-quoted JSON that some models emit.
        // Replace property-key single-quotes and value single-quotes with double-quotes
        // only when they are used as JSON delimiters (preceded by { , or : ).
        if (jsonStr.contains("'")) {
          jsonStr = jsonStr.replaceAllMapped(
            RegExp(
                r"(?<=[\{,:\[]\s*)'((?:[^'\\]|\\.)*)'"
                r"|(?<=^\s*)'((?:[^'\\]|\\.)*)'",
                dotAll: true),
            (m) =>
                '"${(m.group(1) ?? m.group(2) ?? '').replaceAll('"', r'\"')}"',
          );
        }
        if (seen.contains(jsonStr)) continue;
        seen.add(jsonStr);
        final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
        // Sanitize item name first so _resolveCategory uses the clean name
        if (parsed.containsKey('item_name')) {
          parsed['item_name'] =
              _sanitizeItemName(parsed['item_name'] as String);
        }
        if (parsed.containsKey('category') || parsed.containsKey('item_name')) {
          final aiCat = parsed['category'] as String? ?? '';
          final itemName = parsed['item_name'] as String? ?? '';
          // Apply evidence threshold: historical majority → AI suggestion → keyword
          parsed['category'] = await _resolveCategory(aiCat, itemName);
        }
        actions.add(AIAction(type: parsed['type'] as String, params: parsed));
      } catch (_) {}
    }

    // FALLBACK: If AI said "Logged:" but fired no/fewer ACTIONs, auto-generate log_expense
    // This handles the case where the model ignores the ACTION instruction
    // Now catches ALL "Logged:" lines, not just the first one
    // EXCLUDES: wallet balance updates, income updates, non-expense confirmations
    if (RegExp(r'Logged:?\s*.+₱\d', caseSensitive: false).hasMatch(fullReply)) {
      // Don't run fallback if a wallet balance was already set — prevents double-logging
      final hasWalletAction = actions.any((a) =>
          a.type == 'set_wallet_balance' ||
          a.type == 'transfer_wallet' ||
          a.type == 'set_income' ||
          a.type == 'add_income');
      if (!hasWalletAction) {
        final logMatches =
            RegExp(r'Logged:?\s*(.+?)\s*₱(\d+(?:\.\d+)?)', caseSensitive: false)
                .allMatches(fullReply);
        // Count how many log_expense actions we already have from proper ACTION parsing
        final existingLogCount =
            actions.where((a) => a.type == 'log_expense').length;
        // If AI mentioned more "Logged:" lines than it fired ACTIONs for, fill the gap
        if (logMatches.length > existingLogCount) {
          for (final logMatch in logMatches.skip(existingLogCount)) {
            final rawName =
                logMatch.group(1)?.replaceAll('*', '').trim() ?? 'Expense';
            final itemName = _sanitizeItemName(rawName);
            // Skip wallet/income-related items that sneak through
            final nameLower = itemName.toLowerCase();
            if (nameLower.contains('cash on hand') ||
                nameLower.contains('wallet') ||
                nameLower.contains('gcash') ||
                nameLower.contains('balance') ||
                nameLower.contains('income') ||
                nameLower.contains('allowance') ||
                nameLower.contains('salary')) {
              continue;
            }
            final amount = double.tryParse(logMatch.group(2) ?? '') ?? 0;
            if (amount > 0) {
              // Apply evidence threshold: historical majority → keyword fallback
              final category = await _resolveCategory('', itemName);
              const wantCategories = [
                'Shopping',
                'Entertainment',
                'Gaming',
                'Clothing',
                'Gifts',
                'Travel'
              ];
              final isWant = wantCategories.contains(category);
              actions.add(AIAction(type: 'log_expense', params: {
                'type': 'log_expense',
                'item_name': itemName,
                'category': category,
                'amount': amount,
                'is_want': isWant,
              }));
            }
          }
        }
      }
    }

    // ── FALLBACK: set_budget ─────────────────────────────────────────────────
    // If AI confirmed a budget set (e.g. "Budget set: Food ₱3,000" or
    // "Food budget updated to ₱3000") but the ACTION JSON failed to parse,
    // reconstruct the action from the confirmation text.
    // NOTE: The guard is per-category, NOT a blanket skip when any set_budget
    // action already parsed.  Multi-budget messages like "Food ₱3000, Transport
    // ₱1500" may partially parse — we fill in whichever categories are missing.
    {
      // Pattern: "Budget set: <category> → ₱<amount>" (our snackbar format)
      // Pattern: "<category> budget.*₱<amount>" (natural AI confirmation)
      final budgetFallbackMatches = RegExp(
              r'(?:Budget set:?\s+|budget(?:\s+set(?:\s+to)?)?:?\s*)([A-Za-z ]+?)\s*(?:→|to|:|-|–)?\s*₱(\d+(?:,\d+)?(?:\.\d+)?)',
              caseSensitive: false)
          .allMatches(fullReply);
      for (final m in budgetFallbackMatches) {
        final rawCat = m.group(1)?.trim() ?? '';
        final rawAmt = m.group(2)?.replaceAll(',', '') ?? '';
        final amount = double.tryParse(rawAmt) ?? 0;
        // Only add if no set_budget action for THIS specific category already exists
        final catNorm = _normalizeCategory(rawCat).isEmpty
            ? rawCat
            : _normalizeCategory(rawCat);
        final alreadyExists = actions.any((a) =>
            a.type == 'set_budget' &&
            (a.params['category'] as String?)
                    ?.toLowerCase()
                    .contains(rawCat.toLowerCase()) ==
                true);
        if (amount > 0 && rawCat.isNotEmpty && !alreadyExists) {
          actions.add(AIAction(type: 'set_budget', params: {
            'type': 'set_budget',
            'category': catNorm,
            'amount': amount,
          }));
        }
      }
    }

    // ── STRUCTURED OUTPUT VALIDATION (LLM Cheatsheet §11 / §19) ─────────────
    // Validate every parsed action has the required fields before we return it
    // to the executor. Invalid actions are dropped with a silent log so they
    // never corrupt the DB with partial data.
    final validatedActions = <AIAction>[];
    for (final action in actions) {
      if (_isActionValid(action)) {
        validatedActions.add(action);
      }
      // Invalid actions are silently discarded — corrupt JSON / missing fields
    }

    // Strip all ACTION blocks from the displayed reply.
    // Handles multiple formats: ACTION:{...}, ACTION: type_name: {...}, →ACTION:{...}
    final stripTagRegex = RegExp(
      r'(?:'
      r'\*{0,2}→?\s*ACTION:?\*{0,2}\s*(?:\w+:\s*)?\{'
      r'|[•·\-\*]\s*\w+:\s*\{'
      r'|→\s*\w+:\s*\{'
      r')',
      dotAll: true,
    );
    final buffer = StringBuffer();
    int pos = 0;
    for (final tagMatch in stripTagRegex.allMatches(fullReply)) {
      // Append everything before this ACTION tag
      buffer.write(fullReply.substring(pos, tagMatch.start));
      // Skip past the JSON object
      int depth = 0;
      int i = tagMatch.end - 1; // points at the opening '{'
      for (; i < fullReply.length; i++) {
        if (fullReply[i] == '{') depth++;
        if (fullReply[i] == '}') {
          depth--;
          if (depth == 0) {
            i++; // move past the closing '}'
            break;
          }
        }
      }
      pos = i;
    }
    buffer.write(fullReply.substring(pos));
    fullReply = buffer
        .toString()
        .replaceAll(RegExp(r'\nHere are the ACTION lines[^\n]*\n?'), '')
        .trim();

    // If response was cut off, append a note so user knows some items may be missing.
    // Show this even when no actions were parsed — the response may have been cut
    // off before the model could emit any ACTION lines at all.
    if (wasCutOff) {
      fullReply +=
          '\n\n_(Response was trimmed — some items may not have been logged. Send them again if needed.)_';
    }

    _history.add({"role": "assistant", "content": fullReply});

    // ── §25 OBSERVABILITY — write request trace ───────────────────────────────
    // Logs latency, token usage, retry count, action count, and task type
    // to a rolling DB setting. Visible in the next debug log export.
    // Cheatsheet §25: "You cannot improve what you cannot measure."
    try {
      final latencyMs = DateTime.now().difference(traceStart).inMilliseconds;
      // Reuse taskType computed above for model routing — no need to call
      // _detectTaskType(message) a second time here.
      final traceEntry = '${DateTime.now().toIso8601String().substring(0, 16)} '
          'latency=${latencyMs}ms '
          'tokens=${totalTokens}(p=$promptTokens/c=$completionTokens) '
          'retries=$attempt '
          'actions=${validatedActions.length} '
          'task=$taskType '
          'model=${AppConfig.activeModelId}';
      // Keep a rolling log of the last 5 traces (newline-separated)
      final prev = await DBService.getSetting('ai_request_trace') ?? '';
      final lines = prev.split('\n').where((l) => l.isNotEmpty).toList();
      lines.add(traceEntry);
      if (lines.length > 5) lines.removeRange(0, lines.length - 5);
      await DBService.setSetting('ai_request_trace', lines.join('\n'));
    } catch (_) {}

    // ── §16 EVAL CASCADE LAYER 1 — deterministic groundedness check ──────────
    // For financial advice responses: if the reply mentions money-related
    // advice keywords but contains zero numbers/amounts, flag it as
    // potentially ungrounded (the model gave generic advice without using
    // the user's actual financial data).
    // This is the cheap "deterministic floor" from the eval cascade pattern —
    // no extra API call needed.
    try {
      final isAdviceQuery = RegExp(
              r'\b(invest|plan|save|budget|debt|goal|sss|philhealth|bir|tax|contribut|amortiz|compound|retirement)\b',
              caseSensitive: false)
          .hasMatch(message);
      final hasNumbers =
          RegExp(r'₱\d|[0-9]+%|[0-9,]+\s*(pesos|peso|month|year|days?)')
              .hasMatch(fullReply);
      if (isAdviceQuery && !hasNumbers && fullReply.length > 100) {
        // Groundedness signal: advice reply with no figures = likely generic hallucination
        await DBService.setSetting(
          'last_ungrounded_advice',
          '${DateTime.now().toIso8601String().substring(0, 16)}|${message.length > 80 ? message.substring(0, 80) : message}',
        );
      }
    } catch (_) {}

    // ── DEBUG LOGGING (Cheatsheet §26 Step 4) ────────────────────────────────
    if (validatedActions.isEmpty &&
        RegExp(r'Logged:?\s*.+₱\d', caseSensitive: false).hasMatch(fullReply)) {
      try {
        await DBService.setSetting(
          'last_silent_action_fail',
          '${DateTime.now().toIso8601String()}|${fullReply.length > 200 ? fullReply.substring(0, 200) : fullReply}',
        );
      } catch (_) {}
    }

    return (fullReply, validatedActions);
  }

  /// Structured output validation (LLM Cheatsheet §11 / §19 Guardrails).
  /// Returns true only if the action has the minimum required fields.
  /// Prevents corrupted or hallucinated JSON from reaching the DB executor.
  static bool _isActionValid(AIAction action) {
    final p = action.params;
    switch (action.type) {
      case 'log_expense':
        // Must have item_name and a positive amount
        final name = p['item_name'];
        final amt = (p['amount'] as num?)?.toDouble() ?? 0;
        if (name == null || amt <= 0 || amt >= 10000000) return false;
        final nameStr = name.toString().trim();
        if (nameStr.isEmpty) return false;
        // Reject names that are clearly truncated or malformed
        if (nameStr.endsWith('(') ||
            nameStr.endsWith(',') ||
            nameStr.endsWith(' ')) return false;
        if (nameStr.length < 2) return false;
        // Reject names that are only prepositions/articles
        final loweredName = nameStr.toLowerCase();
        if (['for', 'the', 'a', 'an', 'my', 'your', 'of', 'in', 'at', 'on']
            .contains(loweredName)) return false;
        return true;
      case 'set_budget':
        return p['category'] != null &&
            (p['amount'] as num?)?.toDouble() != null;
      case 'set_income':
        final inc = (p['amount'] as num?)?.toDouble() ?? 0;
        return inc > 0;
      case 'add_income':
        final incAmt = (p['amount'] as num?)?.toDouble() ?? 0;
        if (incAmt <= 0) return false;
        final incTitle = p['title'];
        if (incTitle == null) return true; // title is optional for add_income
        final incTitleStr = incTitle.toString().trim();
        if (incTitleStr.endsWith('(') ||
            incTitleStr.endsWith(',') ||
            incTitleStr.endsWith(' ')) return false;
        if (incTitleStr.isNotEmpty && incTitleStr.length < 2) return false;
        final incTitleLower = incTitleStr.toLowerCase();
        if (['for', 'the', 'a', 'an', 'my', 'your', 'of', 'in', 'at', 'on']
            .contains(incTitleLower)) return false;
        return true;
      case 'set_wallet_balance':
        return p['wallet_name'] != null && (p['balance'] as num?) != null;
      case 'transfer_wallet':
        return p['from_wallet'] != null &&
            p['to_wallet'] != null &&
            (p['amount'] as num?)?.toDouble() != null;
      case 'update_goal':
        // Must identify at least name to find the goal; amount OR deadline required
        return p['name'] != null &&
            p['name'].toString().trim().isNotEmpty &&
            (p['amount'] != null || p['deadline'] != null);
      case 'update_debt':
        // Must identify at least person; payment OR due_date required
        return p['person'] != null &&
            (p['payment'] != null || p['due_date'] != null);
      case 'delete_expense':
        // Require explicit confirmation flag to prevent accidental deletes
        return p['item_name'] != null && p['confirmed'] == true;
      case 'add_goal':
        return p['name'] != null &&
            (p['target'] as num?)?.toDouble() != null &&
            (p['target'] as num).toDouble() > 0;
      case 'add_debt':
        return p['person'] != null && (p['amount'] as num?)?.toDouble() != null;
      case 'add_installment_plan':
        return p['title'] != null &&
            (p['total_amount'] as num?)?.toDouble() != null &&
            (p['monthly_payment'] as num?)?.toDouble() != null;
      case 'add_installment_rebate':
        return p['plan_title'] != null &&
            (p['amount'] as num?)?.toDouble() != null;
      // Actions that need no field validation — they are advisory/read-only
      case 'explain_fhs_breakdown':
      case 'generate_monthly_plan':
      case 'detect_subscriptions':
      case 'suggest_expense_cuts':
      case 'suggest_debt_payoff':
      case 'suggest_idle_money':
      case 'create_debt_payment_plan':
        return true;
      case 'set_spending_limit':
        final period = p['period'] as String?;
        final limitAmt = (p['amount'] as num?)?.toDouble() ?? -1;
        return period != null &&
            ['daily', 'weekly', 'monthly', 'yearly'].contains(period) &&
            limitAmt >= 0; // 0 = clear the limit
      case 'add_insurance_policy':
        return p['name'] != null &&
            (p['premium_amount'] as num?)?.toDouble() != null;
      // ── Additional explicit validators for riskier actions ──────────────────
      case 'delete_by_date':
        // Must have date range AND confirmed flag — same safety bar as delete_expense
        return p['confirmed'] == true &&
            p['start_date'] != null &&
            p['end_date'] != null;
      case 'delete_by_logged_date':
        return p['confirmed'] == true && p['logged_date'] != null;
      case 'split_expense':
        // Multi-write action: logs expense + creates debt — require all critical fields
        return p['split_with'] != null &&
            (p['your_share'] as num?)?.toDouble() != null &&
            ((p['your_share'] as num?)?.toDouble() ?? 0) > 0;
      case 'update_expense':
        // Must provide at least one identifier (id or item_name) to find the record
        if (p['id'] == null &&
            (p['item_name'] == null ||
                (p['item_name'] as String).trim().isEmpty)) return false;
        // If new_item_name is provided, validate it too
        final newName = p['new_item_name'];
        if (newName != null) {
          final newNameStr = newName.toString().trim();
          if (newNameStr.endsWith('(') ||
              newNameStr.endsWith(',') ||
              newNameStr.endsWith(' ')) return false;
          if (newNameStr.isNotEmpty && newNameStr.length < 2) return false;
          final newNameLower = newNameStr.toLowerCase();
          if (['for', 'the', 'a', 'an', 'my', 'your', 'of', 'in', 'at', 'on']
              .contains(newNameLower)) return false;
        }
        return true;
      case 'delete_goal':
        return p['name'] != null && (p['name'] as String).trim().isNotEmpty;
      case 'delete_recurring':
        return p['title'] != null && (p['title'] as String).trim().isNotEmpty;
      case 'add_recurring':
        return p['title'] != null &&
            (p['amount'] as num?)?.toDouble() != null &&
            ((p['amount'] as num?)?.toDouble() ?? 0) > 0;
      case 'plan_salary_split':
        final income = (p['income'] as num?)?.toDouble() ?? 0;
        return income > 0;
      case 'log_multiple_expenses':
        // Validate each item in the batch with the same guards as log_expense
        final items = p['items'];
        if (items == null || items is! List || (items as List).isEmpty) {
          return false;
        }
        for (final item in items as List) {
          if (item is! Map) return false;
          final itemName = item['item_name'];
          final itemAmt = (item['amount'] as num?)?.toDouble() ?? 0;
          if (itemName == null || itemAmt <= 0 || itemAmt >= 10000000) {
            return false;
          }
          final itemNameStr = itemName.toString().trim();
          if (itemNameStr.isEmpty || itemNameStr.length < 2) return false;
          if (itemNameStr.endsWith('(') ||
              itemNameStr.endsWith(',') ||
              itemNameStr.endsWith(' ')) return false;
          final itemNameLower = itemNameStr.toLowerCase();
          if (['for', 'the', 'a', 'an', 'my', 'your', 'of', 'in', 'at', 'on']
              .contains(itemNameLower)) return false;
        }
        return true;
      default:
        // Unknown action type — allow through (forward-compatible with new actions)
        return true;
    }
  }

  /// Summarize the current conversation history and store it.
  /// Called every 10 messages — fire-and-forget (non-blocking).
  static Future<void> _summarizeHistory() async {
    if (_history.length < 6) return;
    try {
      // Take the older half of history to summarize
      final toSummarize = _history.take(_history.length - 4).toList();
      final conversationText = toSummarize
          .map((m) => "${m['role'] == 'user' ? 'User' : 'AI'}: ${m['content']}")
          .join("\n");

      final response = await http
          .post(
            Uri.parse(_groqUrl),
            headers: {
              "Content-Type": "application/json",
              "Authorization": "Bearer ${_groqKey}",
            },
            body: jsonEncode({
              "model": AppConfig.groqModel,
              "messages": [
                {
                  "role": "system",
                  "content":
                      "Summarize this conversation in 3-5 bullet points. Focus only on: expenses logged, budgets discussed, financial goals mentioned, user preferences, important financial decisions. Be very concise. Ignore small talk."
                },
                {"role": "user", "content": conversationText}
              ],
              "temperature": 0.1,
              "max_tokens": 200,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final summary = (data['choices']?[0]?['message']?['content'] ??
            data['choices']?[0]?['message']?['reasoning_content'] ??
            '') as String;
        await DBService.saveConversationSummary(summary, _history.length);
        // Trim history to last 4 messages now that older ones are summarized
        if (_history.length > 4) {
          _history.removeRange(0, _history.length - 4);
        }
      }
    } catch (_) {} // fail silently — summarization is optional
  }

  /// Redact Philippine PII from text before sending to a cloud LLM.
  /// Removes: GCash/Maya mobile numbers (09XX format), bank account fragments,
  /// OTP/reference numbers, and full name patterns from receipts.
  /// This is a best-effort pre-processing step for RA 10173 data minimization —
  /// it does not guarantee complete redaction of all PII.
  static String _redactPii(String text) {
    // Philippine mobile numbers: 09XX-XXX-XXXX or 09XXXXXXXXX or +639XXXXXXXXX
    text = text.replaceAll(RegExp(r'\+?63[-\s]?9\d{2}[-\s]?\d{3}[-\s]?\d{4}'),
        '[REDACTED_MOBILE]');
    text = text.replaceAll(
        RegExp(r'\b09\d{2}[-\s]?\d{3}[-\s]?\d{4}\b'), '[REDACTED_MOBILE]');
    // GCash/bank reference numbers: typically 12–18 digit sequences
    text = text.replaceAll(RegExp(r'\b\d{12,18}\b'), '[REDACTED_REF]');
    // OTP patterns: 4–8 digit standalone numbers near "OTP", "code", "pin"
    text = text.replaceAllMapped(
        RegExp(r'(?:OTP|otp|code|Code|PIN|pin)[:\s]+(\d{4,8})\b'),
        (m) => '${m.group(0)!.replaceAll(RegExp(r'\d'), '*')}');
    // Bank account numbers: XX-XXXXX-X or similar formatted account strings
    text = text.replaceAll(
        RegExp(r'\b\d{2,4}-\d{5,9}-\d{1,2}\b'), '[REDACTED_ACCOUNT]');
    return text;
  }

  static void clearHistory() {
    _history.clear();
    _messagesSinceLastSummary = 0;
    _fullContext = "";
    _userRules = [];
    _sessionActionLog.clear();
    _sessionSkippedLog.clear();
    _lastResponseItems.clear();
    // Clear summaries on explicit chat clear
    DBService.clearConversationSummaries().catchError((_) {});
  }

  static void restoreHistory(List<Map<String, dynamic>> saved) {
    _history.clear();
    for (final msg in saved) {
      final role = msg['role'] as String;
      String content = msg['message'] as String;
      // Strip persisted error metadata prefix before feeding into LLM context.
      // Format: "||ERR:{...json...}||<display text>"
      if (content.startsWith('||ERR:')) {
        final sepIdx = content.indexOf('||', 6);
        if (sepIdx != -1) content = content.substring(sepIdx + 2);
      }
      _history.add({
        "role": role == 'ai' ? 'assistant' : 'user',
        "content": content,
      });
    }
  }
}
