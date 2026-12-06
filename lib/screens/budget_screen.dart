import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import '../models/budget.dart';
import '../services/db_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_voice_service.dart';
import '../services/currency_service.dart';
import '../services/category_service.dart';
import '../services/budget_period_util.dart';
import '../widgets/history_sheet.dart';
import '../widgets/info_button.dart';
import '../widgets/peso_screen_tip.dart';
import '../widgets/peso_mascot.dart';
import 'transactions_screen.dart';
import 'ai_screen.dart';

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  List<Budget> _budgets = [];
  Map<String, double> _spent = {};
  Map<String, double> _rolloverCredits = {};
  // Memoized per-category rollover toggle (re-query guard).
  Map<String, bool> _rolloverEnabled = {};
  bool _loading = true;
  double _monthlyIncome = 0;
  List<String> _categories = CategoryService.builtIn;
  // U8: first-run suggestions — top categories from last 30 days
  Map<String, double> _suggestedAmounts = {};

  final _currentMonth = DateFormat('yyyy-MM').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    PesoContextService.setScreen('budget');
    _loadData();
  }

  Future<void> _loadData() async {
    // B-3: Apply monthly rollover on month boundary
    final appliedMonth =
        await DBService.getSetting('rollover_applied_month') ?? '';
    if (appliedMonth != _currentMonth) {
      // Compute previous calendar month string (e.g. '2025-01')
      final now = DateTime.now();
      final prevMonthDate = DateTime(now.year, now.month - 1, 1);
      final previousMonth =
          '${prevMonthDate.year}-${prevMonthDate.month.toString().padLeft(2, '0')}';
      await DBService.applyMonthlyRollover(previousMonth);
      await DBService.setSetting('rollover_applied_month', _currentMonth);
    }

    final budgets = await DBService.getBudgets();
    // Load all expenses for the current month (broadest window); period
    // filtering below will narrow further per-budget as needed.
    final expenses = await DBService.getExpenses(month: _currentMonth);
    // For weekly/daily budgets compute the earliest window needed and use a
    // date-range query instead of fetching all-time data.
    final now = DateTime.now();
    String nonMonthlyStart = now.toIso8601String().substring(0, 10);
    for (final b in budgets) {
      if (b.period != 'monthly') {
        final (start, _) = budgetWindowForPeriod(now, b.period);
        if (start.compareTo(nonMonthlyStart) < 0) nonMonthlyStart = start;
      }
    }
    // Always fetch at least 90 days back for the suggestion-card totals
    final suggestionStart = DateTime.now()
        .subtract(const Duration(days: 90))
        .toIso8601String()
        .substring(0, 10);
    final windowStart = suggestionStart.compareTo(nonMonthlyStart) < 0
        ? suggestionStart
        : nonMonthlyStart;
    final allCurrentExpenses =
        await DBService.getExpenses(startDate: windowStart);
    final income = await DBService.getMonthlyIncome();
    final cats = await CategoryService.getAll();
    // U8: build category totals for suggestion card (all-time for richer data)
    final catTotals = <String, double>{};
    for (final e in allCurrentExpenses) {
      catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
    }

    // B-1: Per-budget period-aware spending calculation
    final spent = <String, double>{};
    for (final b in budgets) {
      final (start, end) = budgetWindowForPeriod(now, b.period);
      // For monthly budgets also respect the payday cycle
      String effectiveStart = start;
      if (b.period == 'monthly') {
        final incomeFreq =
            await DBService.getSetting('income_frequency') ?? 'monthly';
        final cycleStart = budgetPeriodStart(now, incomeFreq)
            .toIso8601String()
            .substring(0, 10);
        if (cycleStart.compareTo(start) > 0) effectiveStart = cycleStart;
      }
      // Pick the right source list: for monthly use pre-filtered list; others need all
      final src = (b.period == 'monthly') ? expenses : allCurrentExpenses;
      double catSpent = 0;
      for (final e in src) {
        if (e.category == b.category &&
            e.date.compareTo(effectiveStart) >= 0 &&
            e.date.compareTo(end) <= 0) {
          catSpent += e.amount;
        }
      }
      spent[b.category] = catSpent;
    }

    // U8: compute monthly averages for suggestion (total ÷ months of data)
    Map<String, double> suggestions = {};
    if (allCurrentExpenses.isNotEmpty && budgets.isEmpty) {
      // Find date range to compute months of data
      final dates = allCurrentExpenses.map((e) => e.date).toList()..sort();
      final firstDate = DateTime.tryParse(dates.first) ?? DateTime.now();
      final months =
          (DateTime.now().difference(firstDate).inDays / 30).clamp(1.0, 24.0);
      // Round each average to nearest 50 for clean numbers
      catTotals.forEach((cat, total) {
        final avg = total / months;
        if (avg >= 50) {
          final rounded = ((avg / 50).round() * 50).toDouble();
          suggestions[cat] = rounded;
        }
      });
      // Sort by value desc, take top 5 categories
      final sorted = suggestions.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      suggestions = Map.fromEntries(sorted.take(5));
    }

    // Load rollover credits for all budgets
    final rolloverCredits = <String, double>{};
    final rolloverEnabled = <String, bool>{};
    for (final b in budgets) {
      final credit = await DBService.getBudgetRolloverCredit(b.category);
      if (credit > 0) rolloverCredits[b.category] = credit;
      // Re-query guard: memoize the per-category rollover toggle so the
      // list doesn't re-run the lookup on every rebuild.
      rolloverEnabled[b.category] =
          await DBService.getBudgetRollover(b.category);
    }

    setState(() {
      _budgets = budgets;
      _spent = spent;
      _rolloverCredits = rolloverCredits;
      _rolloverEnabled = rolloverEnabled;
      _monthlyIncome = income;
      _categories = cats;
      _suggestedAmounts = suggestions;
      _loading = false;
    });
  }

  void _showSetBudgetDialog({Budget? existing}) {
    final category = existing?.category;
    String selectedCategory = category ?? _categories.first;
    final amountController = TextEditingController(
        text: existing != null ? existing.amount.toStringAsFixed(0) : '');
    bool isPercentage = existing?.isPercentage ?? false;
    final percentCtrl = TextEditingController(
        text: existing != null && existing.isPercentage
            ? existing.percentageValue.toStringAsFixed(0)
            : '');
    String selectedPeriod = existing?.period ?? 'monthly';

    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? "Set Budget" : "Edit Budget"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (existing == null)
                  DropdownButtonFormField<String>(
                    initialValue: _categories.contains(selectedCategory)
                        ? selectedCategory
                        : _categories.first,
                    decoration: const InputDecoration(labelText: "Category"),
                    items: _categories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) =>
                        setDialogState(() => selectedCategory = v!),
                  ),
                if (existing != null)
                  Text(existing.category,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                // % of income toggle
                if (_monthlyIncome > 0) ...[
                  Row(
                    children: [
                      const Text("Mode:", style: TextStyle(fontSize: 13)),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text("Fixed ₱"),
                        selected: !isPercentage,
                        onSelected: (_) =>
                            setDialogState(() => isPercentage = false),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text("% of income"),
                        selected: isPercentage,
                        onSelected: (_) =>
                            setDialogState(() => isPercentage = true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (!isPercentage)
                  TextField(
                    controller: amountController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: "Monthly Budget (${CurrencyService.symbol})",
                      prefixText: "${CurrencyService.symbol} ",
                    ),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: percentCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: "% of monthly income",
                          suffixText: "%",
                        ),
                        onChanged: (v) {
                          final pct = double.tryParse(v) ?? 0;
                          amountController.text =
                              (pct / 100 * _monthlyIncome).toStringAsFixed(0);
                          setDialogState(() {});
                        },
                      ),
                      if (percentCtrl.text.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            "= ${CurrencyService.format((double.tryParse(percentCtrl.text) ?? 0) / 100 * _monthlyIncome)}",
                            style: const TextStyle(
                                fontSize: 13, color: Colors.grey),
                          ),
                        ),
                    ],
                  ),
                // B-1: Period dropdown
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: selectedPeriod,
                  decoration: const InputDecoration(labelText: 'Period'),
                  items: const [
                    DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
                    DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                    DropdownMenuItem(
                        value: 'biweekly',
                        child: Text('Biweekly (1st & 15th)')),
                    DropdownMenuItem(value: 'daily', child: Text('Daily')),
                  ],
                  onChanged: (v) =>
                      setDialogState(() => selectedPeriod = v ?? 'monthly'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text("Cancel")),
            ElevatedButton(
              onPressed: () async {
                double amount;
                double pctValue = 0;
                if (isPercentage) {
                  pctValue = double.tryParse(percentCtrl.text) ?? 0;
                  if (pctValue <= 0 || pctValue > 100) return;
                  amount = pctValue / 100 * _monthlyIncome;
                } else {
                  amount = double.tryParse(amountController.text) ?? 0;
                  if (amount <= 0) return;
                }

                // Warn if total budgets would exceed income
                if (_monthlyIncome > 0 && !isPercentage) {
                  final currentTotal = _budgets
                      .where((b) => b.category != (existing?.category ?? ''))
                      .fold<double>(0, (s, b) => s + b.amount);
                  final newTotal = currentTotal + amount;
                  if (newTotal > _monthlyIncome) {
                    final proceed = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text("Over Budget Warning"),
                        content: Text(
                          "Your total budgets (${CurrencyService.format(newTotal)}) would exceed "
                          "your monthly income (${CurrencyService.format(_monthlyIncome)}).\n\n"
                          "This means you're planning to spend more than you earn. Continue?",
                        ),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text("Cancel")),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.orange,
                                foregroundColor: Colors.white),
                            child: const Text("Set Anyway"),
                          ),
                        ],
                      ),
                    );
                    if (proceed != true) return;
                  }
                }

                await DBService.setBudget(
                    existing?.category ?? selectedCategory, amount,
                    isPercentage: isPercentage,
                    percentageValue: pctValue,
                    period: selectedPeriod);
                if (mounted) Navigator.pop(ctx);
                _loadData();
              },
              child: const Text("Save"),
            ),
          ],
        ),
      ),
    );
  }

  Color _progressColor(double ratio, BuildContext context) {
    if (ratio >= 1.0) return Colors.red;
    if (ratio >= 0.8) return Colors.orange;
    return Theme.of(context).colorScheme.primary;
  }

  Widget _summaryItem(String label, String value, Color color) {
    return Column(
      children: [
        Text(value,
            style: TextStyle(
                color: color, fontWeight: FontWeight.bold, fontSize: 16)),
        const SizedBox(height: 2),
        Text(label,
            style: const TextStyle(color: Colors.white60, fontSize: 11)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.budgetsScreenTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PesoMascot(
              size: 30,
              mood: PesoMood.proud,
              tapMood: PesoMood.winking,
              idleSpeeches: PesoVoiceService.getAll(PesoContext.idleBudget),
              onTap: () {
                PesoSoundService.playTalk();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoContextService.getTip(screen: 'budget')),
                ));
              },
              onLongPress: () {
                PesoSoundService.playCelebrate();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoVoiceService.get(PesoContext.holdGreeting)),
                ));
              },
            ),
          ),
          const InfoButton(
            title: "How Budgets Work",
            body:
                "Set a monthly spending limit per category. The progress bar fills as you spend — green is on track, orange means 80%+ used, red means exceeded.\n\n"
                "Pace indicator: based on how far through the month you are, it tells you if you're spending faster or slower than expected.\n\n"
                "You can set budgets as a fixed ₱ amount or as a % of your income.",
          ),
          // GROUP 8: Ask Peso shortcut for budget help
          IconButton(
            icon: const Icon(Icons.smart_toy_outlined),
            tooltip: 'Ask Peso',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AIScreen(
                  initialMessage:
                      'Help me optimize my budgets and reduce overspending',
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_budget',
        onPressed: () => _showSetBudgetDialog(),
        icon: const Icon(Icons.add),
        label: Text(AppLocalizations.of(context)!.addBudget),
      ),
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: _budgets.isEmpty
                      ? ListView(
                          children: [
                            // U8: Smart budget suggestions when ≥5 expenses logged
                            if (_suggestedAmounts.isNotEmpty)
                              _buildSuggestionsCard(context),
                            SizedBox(
                              height: MediaQuery.of(context).size.height * 0.6,
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.pie_chart_outline,
                                        size: 64, color: Colors.grey[300]),
                                    const SizedBox(height: 12),
                                    const Text("No budgets set yet",
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                            color: Colors.grey)),
                                    const SizedBox(height: 8),
                                    const Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 40),
                                      child: Text(
                                        "Budgets help you control spending per category. Set a monthly limit and the app will warn you when you're close to exceeding it.",
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: Colors.grey,
                                            fontSize: 13,
                                            height: 1.5),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 40),
                                      child: Text(
                                        "💡 Tip: Ask the AI to set up budgets for you — just say \"Set up budgets based on my income\"",
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: Colors.grey[600],
                                            fontSize: 12,
                                            height: 1.5),
                                      ),
                                    ),
                                    const SizedBox(height: 20),
                                    ElevatedButton.icon(
                                      icon: const Icon(Icons.add),
                                      label:
                                          const Text("Add Your First Budget"),
                                      onPressed: () => _showSetBudgetDialog(),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: EdgeInsets.fromLTRB(16, 16, 16,
                              80 + MediaQuery.of(context).viewPadding.bottom),
                          itemCount:
                              _budgets.length + 1, // +1 for summary header
                          itemBuilder: (_, i) {
                            // Summary card at top
                            if (i == 0) {
                              final totalBudgeted = _budgets.fold<double>(
                                  0, (s, b) => s + b.amount);
                              final totalSpent = _spent.values
                                  .fold<double>(0, (s, v) => s + v);
                              // D8: time-aware context
                              final now = DateTime.now();
                              final daysInMonth =
                                  DateUtils.getDaysInMonth(now.year, now.month);
                              final monthPct =
                                  (now.day / daysInMonth * 100).round();
                              final isOverIncome = _monthlyIncome > 0 &&
                                  totalBudgeted > _monthlyIncome;
                              final overBy = totalBudgeted - _monthlyIncome;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceAround,
                                        children: [
                                          _summaryItem(
                                              AppLocalizations.of(context)!
                                                  .budgeted,
                                              CurrencyService.format(
                                                  totalBudgeted),
                                              Colors.white70),
                                          _summaryItem(
                                              AppLocalizations.of(context)!
                                                  .spent,
                                              CurrencyService.format(
                                                  totalSpent),
                                              Colors.white),
                                          if (_monthlyIncome > 0)
                                            _summaryItem(
                                                AppLocalizations.of(context)!
                                                    .income,
                                                CurrencyService.format(
                                                    _monthlyIncome),
                                                Colors.greenAccent),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    // D8: month progress hint
                                    Text(
                                      "Day ${now.day} of $daysInMonth — $monthPct% of month elapsed",
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey[500]),
                                    ),
                                    // Over-income warning banner
                                    if (isOverIncome) ...[
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: Colors.orange
                                              .withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                              color: Colors.orange
                                                  .withValues(alpha: 0.4)),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                                Icons.warning_amber_rounded,
                                                color: Colors.orange,
                                                size: 16),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                "Total budgets exceed your income by ${CurrencyService.format(overBy)}. Consider reducing some limits.",
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: Colors.orange),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            }

                            final b = _budgets[i - 1];
                            final spentAmt = _spent[b.category] ?? 0;
                            final ratio = (spentAmt / b.amount).clamp(0.0, 1.0);
                            final over = spentAmt > b.amount;

                            return GestureDetector(
                              onLongPress: () async {
                                final history =
                                    await DBService.getBudgetHistory(
                                        b.category);
                                if (context.mounted) {
                                  HistorySheet.show(
                                    context,
                                    title: '${b.category} Budget History',
                                    subtitle:
                                        '${history.length} change${history.length == 1 ? '' : 's'} recorded',
                                    titleIcon: Icons.bar_chart_outlined,
                                    history: history,
                                  );
                                }
                              },
                              child: Card(
                                elevation: 2,
                                shadowColor:
                                    Colors.black.withValues(alpha: 0.08),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16)),
                                margin: const EdgeInsets.only(bottom: 12),
                                child: Container(
                                  decoration: over
                                      ? BoxDecoration(
                                          border: Border(
                                            left: BorderSide(
                                                color: Colors.red, width: 4),
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(16),
                                        )
                                      : null,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Row(
                                                children: [
                                                  Text(b.category,
                                                      style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          fontSize: 15)),
                                                  if (b.isPercentage) ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 6,
                                                          vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: Theme.of(context)
                                                            .colorScheme
                                                            .primary
                                                            .withValues(
                                                                alpha: 0.12),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(8),
                                                      ),
                                                      child: Text(
                                                        "${b.percentageValue.toStringAsFixed(0)}% of income",
                                                        style: TextStyle(
                                                            fontSize: 10,
                                                            color: Theme.of(
                                                                    context)
                                                                .colorScheme
                                                                .primary,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w500),
                                                      ),
                                                    ),
                                                  ],
                                                  // B-1: period label (only for non-monthly)
                                                  if (b.period !=
                                                      'monthly') ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 6,
                                                          vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: Colors.teal
                                                            .withValues(
                                                                alpha: 0.12),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(8),
                                                        border: Border.all(
                                                            color: Colors.teal
                                                                .withValues(
                                                                    alpha:
                                                                        0.3)),
                                                      ),
                                                      child: Text(
                                                        b.period == 'weekly'
                                                            ? 'Weekly'
                                                            : b.period ==
                                                                    'biweekly'
                                                                ? 'Biweekly'
                                                                : 'Daily',
                                                        style: const TextStyle(
                                                            fontSize: 10,
                                                            color: Colors.teal,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w500),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 18),
                                              onPressed: () =>
                                                  _showSetBudgetDialog(
                                                      existing: b),
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints(),
                                              tooltip: "Edit budget",
                                            ),
                                            const SizedBox(width: 8),
                                            // Rollover toggle (state is
                                            // memoized in _loadData)
                                            Builder(builder: (_) {
                                              final enabled = _rolloverEnabled[
                                                      b.category] ??
                                                  false;
                                              return Tooltip(
                                                message: enabled
                                                    ? "Rollover ON — underspend carries to next month"
                                                    : "Rollover OFF — tap to enable",
                                                child: GestureDetector(
                                                  onTap: () async {
                                                    await DBService
                                                        .setBudgetRollover(
                                                            b.category,
                                                            !enabled);
                                                    setState(() {
                                                      _rolloverEnabled[b
                                                          .category] = !enabled;
                                                    });
                                                  },
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: enabled
                                                          ? Colors.green
                                                              .withValues(
                                                                  alpha: 0.12)
                                                          : Colors.grey
                                                              .withValues(
                                                                  alpha: 0.1),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              8),
                                                      border: Border.all(
                                                          color: enabled
                                                              ? Colors.green
                                                                  .withValues(
                                                                      alpha:
                                                                          0.4)
                                                              : Colors.grey
                                                                  .withValues(
                                                                      alpha:
                                                                          0.3)),
                                                    ),
                                                    child: Text(
                                                      "↪",
                                                      style: TextStyle(
                                                          fontSize: 13,
                                                          color: enabled
                                                              ? Colors.green
                                                              : Colors.grey),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            }),
                                            const SizedBox(width: 8),
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.delete_outline,
                                                  size: 18,
                                                  color: Colors.grey),
                                              onPressed: () async {
                                                final confirm =
                                                    await showDialog<bool>(
                                                  context: context,
                                                  builder: (ctx) => AlertDialog(
                                                    title: const Text(
                                                        "Remove Budget"),
                                                    content: Text(
                                                        "Remove the \"${b.category}\" budget? Your expenses in this category won't be deleted."),
                                                    actions: [
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                                ctx, false),
                                                        child: const Text(
                                                            "Cancel"),
                                                      ),
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                                ctx, true),
                                                        child: const Text(
                                                            "Remove",
                                                            style: TextStyle(
                                                                color: Colors
                                                                    .red)),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                                if (confirm == true) {
                                                  await DBService.deleteBudget(
                                                      b.category);
                                                  _loadData();
                                                }
                                              },
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints(),
                                              tooltip: "Remove budget",
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        // B-3: Rollover credit note
                                        if ((_rolloverCredits[b.category] ??
                                                0) >
                                            0)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 6),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                    Icons
                                                        .arrow_circle_right_outlined,
                                                    size: 13,
                                                    color: Colors.green),
                                                const SizedBox(width: 4),
                                                Text(
                                                  "₱${CurrencyService.format(_rolloverCredits[b.category]!)} rollover credit applied",
                                                  style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.green,
                                                      fontWeight:
                                                          FontWeight.w500),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: LinearProgressIndicator(
                                            value: ratio,
                                            minHeight: 8,
                                            backgroundColor: Colors.grey[200],
                                            valueColor: AlwaysStoppedAnimation(
                                                _progressColor(ratio, context)),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              "Spent: ${CurrencyService.format(spentAmt)}",
                                              style: TextStyle(
                                                  color: over
                                                      ? Colors.red
                                                      : Colors.grey[600],
                                                  fontSize: 12),
                                            ),
                                            Text(
                                              "Limit: ${CurrencyService.format(b.amount)}",
                                              style: TextStyle(
                                                  color: Colors.grey[600],
                                                  fontSize: 12),
                                            ),
                                            if (over)
                                              const Text("⚠️ Over budget",
                                                  style: TextStyle(
                                                      color: Colors.red,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 12))
                                            else
                                              Text(
                                                "${CurrencyService.format(b.amount - spentAmt)} left",
                                                style: const TextStyle(
                                                    color: Colors.green,
                                                    fontSize: 12,
                                                    fontWeight:
                                                        FontWeight.w500),
                                              ),
                                          ],
                                        ),
                                        // GROUP 8: "Ask Peso →" chip on over-budget cards
                                        if (over)
                                          Align(
                                            alignment: Alignment.centerRight,
                                            child: ActionChip(
                                              label: const Text('Ask Peso →',
                                                  style:
                                                      TextStyle(fontSize: 11)),
                                              avatar: const Icon(
                                                  Icons.smart_toy_outlined,
                                                  size: 14),
                                              backgroundColor: Colors.red
                                                  .withValues(alpha: 0.08),
                                              side: BorderSide(
                                                  color: Colors.red
                                                      .withValues(alpha: 0.3)),
                                              onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => AIScreen(
                                                    initialMessage:
                                                        'My ${b.category} budget is over — help me cut spending',
                                                  ),
                                                ),
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                      vertical: 0),
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                          ),
                                        // Pace indicator
                                        Builder(builder: (ctx) {
                                          final now = DateTime.now();
                                          final daysInMonth =
                                              DateUtils.getDaysInMonth(
                                                  now.year, now.month);
                                          final monthPct =
                                              now.day / daysInMonth;
                                          final expectedSpend =
                                              b.amount * monthPct;
                                          if (over)
                                            return const SizedBox.shrink();
                                          final ahead =
                                              spentAmt > expectedSpend;
                                          final diff =
                                              (spentAmt - expectedSpend).abs();
                                          if (diff < 10)
                                            return const SizedBox.shrink();
                                          return Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Text(
                                              ahead
                                                  ? "⚠️ ${CurrencyService.format(diff)} ahead of expected pace"
                                                  : "✓ ${CurrencyService.format(diff)} under expected pace",
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: ahead
                                                      ? Colors.orange[700]
                                                      : Colors.green[600]),
                                            ),
                                          );
                                        }),
                                        // GROUP 4A: "View transactions →" link
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton(
                                            onPressed: () => Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    TransactionsScreen(
                                                        initialCategory:
                                                            b.category),
                                              ),
                                            ),
                                            style: TextButton.styleFrom(
                                                foregroundColor:
                                                    Theme.of(context)
                                                        .colorScheme
                                                        .primary,
                                                padding: EdgeInsets.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap),
                                            child: const Text(
                                                'View transactions →',
                                                style: TextStyle(fontSize: 11)),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ), // Container (over-budget border)
                              ), // Card
                            ); // GestureDetector
                          },
                        ),
                ),
          PesoScreenTip(
            screenKey: 'tip_budgets',
            tipText:
                'Set a limit per category — I\'ll warn you at 80% and 100%! 💡',
            mood: PesoMood.winking,
          ),
        ],
      ),
    );
  }

  // U8: Budget first-run suggestion card
  Widget _buildSuggestionsCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.primary.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, color: cs.primary, size: 16),
                const SizedBox(width: 8),
                const Text('Smart Budget Suggestions',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const Spacer(),
                Text('Based on your spending history',
                    style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurface.withValues(alpha: 0.5))),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Tap any to set it as your monthly budget.',
              style: TextStyle(
                  fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6)),
            ),
            const SizedBox(height: 12),
            ..._suggestedAmounts.entries.map((entry) {
              final cat = entry.key;
              final amt = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(cat,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 12)),
                          Text(
                            '≈ ${CurrencyService.format(amt)}/month avg',
                            style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurface.withValues(alpha: 0.55)),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: () async {
                        await DBService.setBudget(cat, amt);
                        await _loadData();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(
                                'Budget set: $cat — ${CurrencyService.format(amt)}/mo'),
                            behavior: SnackBarBehavior.floating,
                          ));
                        }
                      },
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text('Set ${CurrencyService.format(amt)}',
                          style: const TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () async {
                  for (final e in _suggestedAmounts.entries) {
                    await DBService.setBudget(e.key, e.value);
                  }
                  await _loadData();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('All suggested budgets applied!'),
                      behavior: SnackBarBehavior.floating,
                    ));
                  }
                },
                child: const Text('Apply All Suggestions'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
