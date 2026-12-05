import 'package:flutter/material.dart';
import 'dart:async';
import '../l10n/app_localizations.dart';
import '../services/db_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_voice_service.dart';
import '../services/currency_service.dart';
import '../services/category_service.dart';
import '../services/recurring_detector.dart';
import '../widgets/peso_mascot.dart';
import '../services/event_bus.dart';
import '../widgets/info_button.dart';
import 'budget_screen.dart';

const _frequencies = [
  'daily',
  'weekly',
  'biweekly',
  'monthly',
  'quarterly',
  'yearly',
  'every_n_days',
];

class RecurringScreen extends StatefulWidget {
  const RecurringScreen({super.key});

  @override
  State<RecurringScreen> createState() => _RecurringScreenState();
}

class _RecurringScreenState extends State<RecurringScreen> {
  List<Map<String, dynamic>> _items = [];
  List<RecurringSuggestion> _suggestions = [];
  bool _loading = true;
  List<String> _categories = CategoryService.builtIn;
  StreamSubscription<AppEvent>? _eventSub;

  @override
  void initState() {
    super.initState();
    PesoContextService.setScreen('recurring');
    _load();
    // Auto-refresh when AI actions add/remove recurring transactions
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.expenseChanged) _load();
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final items = await DBService.getRecurring();
    final cats = await CategoryService.getAll();
    final suggestions = await RecurringDetector.analyzeExpenses();
    setState(() {
      _items = items;
      _categories = cats;
      _suggestions = suggestions;
      _loading = false;
    });
  }

  void _showAddDialog(
      {Map<String, dynamic>? existing,
      String? prefillTitle,
      double? prefillAmount}) {
    final titleCtrl =
        TextEditingController(text: existing?['title'] ?? prefillTitle ?? '');
    final amountCtrl = TextEditingController(
        text: existing != null
            ? (existing['amount'] as double).toStringAsFixed(0)
            : prefillAmount != null
                ? prefillAmount.toStringAsFixed(0)
                : '');
    final nDaysCtrl = TextEditingController(
        text: (existing?['every_n_days_interval'] ?? 1).toString());
    String category = existing?['category'] ?? 'Bills';
    String frequency = existing?['frequency'] ?? 'monthly';
    bool isExpense = (existing?['is_expense'] ?? 1) == 1;
    String nextDate = existing?['next_date'] ??
        DateTime.now()
            .add(const Duration(days: 30))
            .toIso8601String()
            .substring(0, 10);
    String startDate = existing?['start_date'] ??
        DateTime.now().toIso8601String().substring(0, 10);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(existing == null ? "Add Recurring" : "Edit Recurring",
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                        value: true,
                        label: Text("Expense"),
                        icon: Icon(Icons.arrow_upward)),
                    ButtonSegment(
                        value: false,
                        label: Text("Income / Allowance"),
                        icon: Icon(Icons.arrow_downward)),
                  ],
                  selected: {isExpense},
                  onSelectionChanged: (s) =>
                      setSheet(() => isExpense = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: InputDecoration(
                    labelText: "Title",
                    hintText: "e.g. Netflix, Rent, Salary",
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: "Amount",
                    prefixText: "${CurrencyService.symbol} ",
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _categories.contains(category)
                            ? category
                            : _categories.first,
                        decoration: InputDecoration(
                          labelText: "Category",
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        items: _categories
                            .map((c) =>
                                DropdownMenuItem(value: c, child: Text(c)))
                            .toList(),
                        onChanged: (v) => setSheet(() => category = v!),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _frequencies.contains(frequency)
                            ? frequency
                            : 'monthly',
                        decoration: InputDecoration(
                          labelText: "Frequency",
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        items: _frequencies
                            .map((f) => DropdownMenuItem(
                                value: f, child: Text(_freqLabel(f))))
                            .toList(),
                        onChanged: (v) => setSheet(() => frequency = v!),
                      ),
                    ),
                  ],
                ),
                if (frequency == 'every_n_days') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: nDaysCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: "Repeat every N days",
                      hintText: "e.g. 10",
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                // Start date picker
                OutlinedButton.icon(
                  icon: const Icon(Icons.play_circle_outline, size: 16),
                  label: Text("Starts: $startDate"),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate:
                          DateTime.tryParse(startDate) ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (picked != null) {
                      setSheet(() => startDate =
                          picked.toIso8601String().substring(0, 10));
                    }
                  },
                ),
                const SizedBox(height: 8),
                // Next due date picker
                OutlinedButton.icon(
                  icon: const Icon(Icons.event, size: 16),
                  label: Text("Next due: $nextDate"),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate:
                          DateTime.tryParse(nextDate) ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (picked != null) {
                      setSheet(() =>
                          nextDate = picked.toIso8601String().substring(0, 10));
                    }
                  },
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () async {
                    final title = titleCtrl.text.trim();
                    final amount = double.tryParse(amountCtrl.text);
                    if (title.isEmpty || amount == null || amount <= 0) return;

                    final nDays = frequency == 'every_n_days'
                        ? (int.tryParse(nDaysCtrl.text) ?? 1).clamp(1, 999)
                        : 1;

                    final data = {
                      if (existing != null) 'id': existing['id'],
                      'title': title,
                      'amount': amount,
                      'category': category,
                      'frequency': frequency,
                      'next_date': nextDate,
                      'start_date': startDate,
                      'is_expense': isExpense ? 1 : 0,
                      'every_n_days_interval': nDays,
                    };

                    if (existing == null) {
                      await DBService.insertRecurring(data);
                      // RC-2: Suggest creating a budget for this category if none exists
                      if (isExpense && mounted) {
                        final budgets = await DBService.getBudgets();
                        final hasBudget =
                            budgets.any((b) => b.category == category);
                        if (!hasBudget) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(
                                '💡 No budget set for $category — want to add one?'),
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(seconds: 5),
                            action: SnackBarAction(
                              label: "Add Budget",
                              onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const BudgetScreen())),
                            ),
                          ));
                        }
                      }
                    } else {
                      await DBService.updateRecurring(data);
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    _load();
                  },
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(existing == null ? "Add" : "Save"),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _freqLabel(String f) {
    switch (f) {
      case 'daily':
        return 'Daily';
      case 'weekly':
        return 'Weekly';
      case 'biweekly':
        return 'Biweekly';
      case 'monthly':
        return 'Monthly';
      case 'quarterly':
        return 'Quarterly';
      case 'yearly':
        return 'Yearly';
      case 'every_n_days':
        return 'Every N Days';
      default:
        return f[0].toUpperCase() + f.substring(1);
    }
  }

  Future<void> _logAllDue() async {
    final due = _items.where((r) {
      // Skip indefinitely paused items
      final pausedUntil = r['paused_until'] as String?;
      if (pausedUntil == '9999-12-31') return false;
      try {
        final d = DateTime.parse(r['next_date'] as String);
        return !d.isAfter(DateTime.now());
      } catch (_) {
        return false;
      }
    }).toList();
    if (due.isEmpty) return;
    for (final item in due) {
      await _logNow(item, silent: true);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            "${due.length} recurring item${due.length == 1 ? '' : 's'} logged"),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.green,
      ));
      _load();
    }
  }

  DateTime _advanceDate(DateTime current, String frequency, int nDaysInterval) {
    switch (frequency) {
      case 'daily':
        return current.add(const Duration(days: 1));
      case 'weekly':
        return current.add(const Duration(days: 7));
      case 'biweekly':
        return current.add(const Duration(days: 14));
      case 'quarterly':
        final qMonth = current.month + 3;
        final qYear = current.year + (qMonth > 12 ? 1 : 0);
        final adjMonth = qMonth > 12 ? qMonth - 12 : qMonth;
        final lastDay = DateTime(qYear, adjMonth + 1, 0).day;
        return DateTime(qYear, adjMonth, current.day.clamp(1, lastDay));
      case 'yearly':
        final targetYear = current.year + 1;
        final lastDay = DateTime(targetYear, current.month + 1, 0).day;
        return DateTime(
            targetYear, current.month, current.day.clamp(1, lastDay));
      case 'every_n_days':
        final n = nDaysInterval.clamp(1, 999);
        return current.add(Duration(days: n));
      default: // monthly
        final nextMonth = current.month == 12 ? 1 : current.month + 1;
        final nextYear = current.month == 12 ? current.year + 1 : current.year;
        final lastDay = DateTime(nextYear, nextMonth + 1, 0).day;
        return DateTime(nextYear, nextMonth, current.day.clamp(1, lastDay));
    }
  }

  Future<void> _logNow(Map<String, dynamic> item, {bool silent = false}) async {
    final isExpense = (item['is_expense'] as int) == 1;
    final now = DateTime.now();
    final nowStr = now.toIso8601String();
    int logCount = 0;
    final nDaysInterval = (item['every_n_days_interval'] as int?) ?? 1;
    final freq = item['frequency'] as String? ?? 'monthly';

    try {
      DateTime current = DateTime.parse(item['next_date'] as String);

      // R-1: Check if this period is being skipped (paused_until set to next_date)
      final pausedUntil = item['paused_until'] as String?;
      if (pausedUntil != null &&
          pausedUntil != '9999-12-31' &&
          pausedUntil.isNotEmpty) {
        final pausedUntilDate = DateTime.tryParse(pausedUntil);
        if (pausedUntilDate != null && !pausedUntilDate.isBefore(now)) {
          // Skip this occurrence: advance next_date without logging
          final nextCurrent = _advanceDate(current, freq, nDaysInterval);
          final skipCount = ((item['skip_count'] as int?) ?? 0) + 1;
          await DBService.updateRecurring({
            ...item,
            'next_date': nextCurrent.toIso8601String().substring(0, 10),
            'paused_until': null,
            'skip_count': skipCount,
          });
          // Log the skip in recurring_log
          await DBService.insertRecurringLog({
            'recurring_id': item['id'],
            'logged_date': current.toIso8601String().substring(0, 10),
            'amount': (item['amount'] as num).toDouble(),
            'expense_id': null,
            'skipped': 1,
            'created_at': nowStr,
          });
          if (mounted && !silent) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text("Skipped ${item['title']}"),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Colors.orange,
            ));
            _load();
          }
          return;
        }
      }

      while (!current.isAfter(now)) {
        final logDate = current.toIso8601String().substring(0, 10);
        int? expenseId;
        if (isExpense) {
          expenseId = await DBService.insertExpenseAndReturnId({
            'item_name': item['title'],
            'category': item['category'],
            'amount': item['amount'],
            'date': logDate,
            'time': now.toIso8601String().substring(11, 16),
            'payment_method': 'Cash',
            'notes': 'Logged from recurring: ${item['title']}',
            'ai_generated': 0,
            'confidence_score': 1.0,
          });
        } else {
          await DBService.insertIncome({
            'title': item['title'],
            'amount': item['amount'],
            'category':
                item['category'] == 'Bills' ? 'Salary' : item['category'],
            'date': logDate,
            'is_recurring': 1,
          });
        }
        // R-2: log entry for history
        await DBService.insertRecurringLog({
          'recurring_id': item['id'],
          'logged_date': logDate,
          'amount': (item['amount'] as num).toDouble(),
          'expense_id': expenseId,
          'skipped': 0,
          'created_at': nowStr,
        });
        logCount++;
        current = _advanceDate(current, freq, nDaysInterval);
      }

      await DBService.updateRecurring({
        ...item,
        'next_date': current.toIso8601String().substring(0, 10),
        'paused_until': null,
      });
    } catch (_) {}

    if (mounted && !silent) {
      final label = logCount > 1
          ? "Logged $logCount payments for ${item['title']}"
          : "${item['title']} logged as ${isExpense ? 'expense' : 'income'}";
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(label),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green,
        ),
      );
      _load();
    }
  }

  Future<void> _skipNext(Map<String, dynamic> item) async {
    // Set paused_until to next_date so the next _logNow call skips it
    final nextDate = item['next_date'] as String;
    await DBService.updateRecurring({
      ...item,
      'paused_until': nextDate,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text("Next occurrence of ${item['title']} will be skipped"),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.orange,
      ));
      _load();
    }
  }

  Future<void> _togglePause(Map<String, dynamic> item) async {
    final pausedUntil = item['paused_until'] as String?;
    final isIndefinitelyPaused = pausedUntil == '9999-12-31';
    await DBService.updateRecurring({
      ...item,
      'paused_until': isIndefinitelyPaused ? null : '9999-12-31',
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(isIndefinitelyPaused
            ? "${item['title']} resumed"
            : "${item['title']} paused indefinitely"),
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            isIndefinitelyPaused ? Colors.green : Colors.deepOrange,
      ));
      _load();
    }
  }

  void _showHistory(Map<String, dynamic> item) async {
    final logs = await DBService.getRecurringLog(item['id'] as int);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  const Icon(Icons.assignment_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "History: ${item['title']}",
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (logs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text("No history yet")),
              )
            else
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: logs.length,
                  itemBuilder: (_, idx) {
                    final log = logs[idx];
                    final skipped = (log['skipped'] as int) == 1;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        skipped ? Icons.skip_next : Icons.check_circle_outline,
                        color: skipped ? Colors.orange : Colors.green,
                        size: 20,
                      ),
                      title: Text(log['logged_date'] as String),
                      subtitle: Text(skipped ? "Skipped" : "Logged"),
                      trailing: Text(
                        CurrencyService.format(
                            (log['amount'] as num).toDouble()),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: skipped ? Colors.orange : Colors.green,
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _nextDateLabel(String dateStr) {
    try {
      final d = DateTime.parse(dateStr);
      final diff = d.difference(DateTime.now()).inDays;
      if (diff == 0) return "Today";
      if (diff == 1) return "Tomorrow";
      if (diff < 0) return "Overdue";
      return "In $diff days";
    } catch (_) {
      return dateStr;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.recurringScreenTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PesoMascot(
              size: 30,
              mood: PesoMood.thinking,
              tapMood: PesoMood.winking,
              idleSpeeches: PesoVoiceService.getAll(PesoContext.idleRecurring),
              onTap: () {
                PesoSoundService.playTalk();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoContextService.getTip(screen: 'recurring')),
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
            title: "Recurring Transactions",
            body:
                "Recurring transactions are bills, subscriptions, or income that repeat on a schedule — internet, Netflix, salary, allowance.\n\n"
                "• The app tracks when each one is due and sends a notification\n"
                "• Tap any item → Log Now to record it as an actual expense or income\n"
                "• Swipe left on a card to skip next occurrence or pause indefinitely\n"
                "• Tap 📋 on a card to see its full execution history\n"
                "• 'Log All Due' logs all overdue items at once\n"
                "• Tap the + icon in the top bar for SSS, PhilHealth, and Pag-IBIG presets",
          ),
          // Government contribution presets
          PopupMenuButton<String>(
            icon: const Icon(Icons.add_circle_outline),
            tooltip: "Add preset",
            onSelected: (val) async {
              final now = DateTime.now();
              final nextMonth = now.month == 12 ? 1 : now.month + 1;
              final nextYear = now.month == 12 ? now.year + 1 : now.year;
              final nextDate = DateTime(nextYear, nextMonth, 1)
                  .toIso8601String()
                  .substring(0, 10);
              final presets = {
                'sss': {
                  'title': 'SSS Contribution',
                  'amount': 1125.0,
                  'category': 'Bills',
                  'frequency': 'monthly',
                  'next_date': nextDate,
                  'start_date': now.toIso8601String().substring(0, 10),
                  'is_expense': 1,
                },
                'philhealth': {
                  'title': 'PhilHealth Contribution',
                  'amount': 500.0,
                  'category': 'Bills',
                  'frequency': 'monthly',
                  'next_date': nextDate,
                  'start_date': now.toIso8601String().substring(0, 10),
                  'is_expense': 1,
                },
                'pagibig': {
                  'title': 'Pag-IBIG Contribution',
                  'amount': 200.0,
                  'category': 'Bills',
                  'frequency': 'monthly',
                  'next_date': nextDate,
                  'start_date': now.toIso8601String().substring(0, 10),
                  'is_expense': 1,
                },
              };
              final data = presets[val];
              if (data != null) {
                await DBService.insertRecurring(data);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text("${data['title']} added"),
                    backgroundColor: Colors.green,
                    behavior: SnackBarBehavior.floating,
                  ));
                  _load();
                }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'sss',
                child: Row(children: [
                  Icon(Icons.account_balance, size: 16),
                  SizedBox(width: 8),
                  Text("SSS Contribution"),
                ]),
              ),
              const PopupMenuItem(
                value: 'philhealth',
                child: Row(children: [
                  Icon(Icons.local_hospital_outlined, size: 16),
                  SizedBox(width: 8),
                  Text("PhilHealth Contribution"),
                ]),
              ),
              const PopupMenuItem(
                value: 'pagibig',
                child: Row(children: [
                  Icon(Icons.home_outlined, size: 16),
                  SizedBox(width: 8),
                  Text("Pag-IBIG Contribution"),
                ]),
              ),
            ],
          ),
          if (_items.any((r) {
            final pausedUntil = r['paused_until'] as String?;
            if (pausedUntil == '9999-12-31') return false;
            try {
              final d = DateTime.parse(r['next_date'] as String);
              return !d.isAfter(DateTime.now());
            } catch (_) {
              return false;
            }
          }))
            TextButton.icon(
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: Text(AppLocalizations.of(context)!.logAllDue),
              onPressed: _logAllDue,
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_recurring',
        onPressed: () => _showAddDialog(),
        icon: const Icon(Icons.add),
        label: Text(AppLocalizations.of(context)!.addRecurring),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    16, 16, 16, 80 + MediaQuery.of(context).viewPadding.bottom),
                children: [
                  // Smart Suggestions section
                  if (_suggestions.isNotEmpty) ...[
                    const Text(
                      '💡 Smart Suggestions',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    ..._suggestions.map((suggestion) {
                      return Dismissible(
                        key: Key(suggestion.merchant),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) async {
                          await RecurringDetector.dismissMerchant(
                              suggestion.merchant);
                          setState(() => _suggestions.remove(suggestion));
                        },
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child:
                              const Icon(Icons.close, color: Colors.redAccent),
                        ),
                        child: Card(
                          elevation: 2,
                          shadowColor: Colors.black.withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16)),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '💡 Looks like you pay '
                                        '${CurrencyService.format(suggestion.avgAmount)} '
                                        'to ${suggestion.merchant} every '
                                        '${suggestion.frequency} — add as recurring bill?',
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${suggestion.confidence == 'high' ? '✅ High' : '⚠️ Medium'} confidence',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color:
                                                suggestion.confidence == 'high'
                                                    ? Colors.green
                                                    : Colors.orange),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap),
                                      onPressed: () => _showAddDialog(
                                        prefillTitle: suggestion.merchant,
                                        prefillAmount: suggestion.avgAmount,
                                      ),
                                      child: const Text('Add Bill',
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          foregroundColor: Colors.grey),
                                      onPressed: () async {
                                        await RecurringDetector.dismissMerchant(
                                            suggestion.merchant);
                                        setState(() =>
                                            _suggestions.remove(suggestion));
                                      },
                                      child: const Text('Dismiss',
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                  ],
                  // Existing bills or empty state
                  if (_items.isEmpty)
                    SizedBox(
                      height: MediaQuery.of(context).size.height * 0.5,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PesoMascot.withSpeech(
                              size: 64,
                              mood: PesoMood.winking,
                              text:
                                  'No recurring bills yet! 🔁\nAdd Netflix, GCash load, Meralco — I\'ll remind you before they\'re due!',
                            ),
                            const SizedBox(height: 12),
                            const Text("No recurring transactions yet",
                                style: TextStyle(
                                    color: Colors.grey,
                                    fontWeight: FontWeight.w500)),
                            const SizedBox(height: 4),
                            const Text(
                                "Add subscriptions, bills, or recurring income.",
                                style: TextStyle(
                                    color: Colors.grey, fontSize: 12)),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              icon: const Icon(Icons.add),
                              label: Text(
                                  AppLocalizations.of(context)!.addRecurring),
                              onPressed: () => _showAddDialog(),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._items.asMap().entries.map((entry) {
                      final item = entry.value;
                      final isExpense = (item['is_expense'] as int) == 1;
                      final nextLabel =
                          _nextDateLabel(item['next_date'] as String);
                      final isOverdue = nextLabel == "Overdue";
                      final pausedUntil = item['paused_until'] as String?;
                      final isIndefinitelyPaused = pausedUntil == '9999-12-31';
                      final isSkipPending = pausedUntil != null &&
                          pausedUntil != '9999-12-31' &&
                          pausedUntil.isNotEmpty;

                      return Dismissible(
                        key: Key('rec_${item['id']}'),
                        direction: DismissDirection.endToStart,
                        confirmDismiss: (_) async {
                          // Show context menu instead of deleting
                          await _showSwipeMenu(item);
                          return false; // never actually dismiss
                        },
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          decoration: BoxDecoration(
                            color: Colors.orange.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.more_horiz, color: Colors.orange),
                              SizedBox(height: 2),
                              Text("Options",
                                  style: TextStyle(
                                      fontSize: 10, color: Colors.orange)),
                            ],
                          ),
                        ),
                        child: Card(
                          elevation: 2,
                          shadowColor: Colors.black.withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16)),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                CircleAvatar(
                                  backgroundColor: isIndefinitelyPaused
                                      ? Colors.grey.withValues(alpha: 0.15)
                                      : isExpense
                                          ? Colors.redAccent
                                              .withValues(alpha: 0.12)
                                          : Colors.green
                                              .withValues(alpha: 0.12),
                                  child: Icon(
                                    isExpense
                                        ? Icons.arrow_upward
                                        : Icons.arrow_downward,
                                    color: isIndefinitelyPaused
                                        ? Colors.grey
                                        : isExpense
                                            ? Colors.redAccent
                                            : Colors.green,
                                    size: 18,
                                  ),
                                ),
                                if (isIndefinitelyPaused)
                                  const Positioned(
                                    right: -4,
                                    top: -4,
                                    child: CircleAvatar(
                                      radius: 8,
                                      backgroundColor: Colors.deepOrange,
                                      child: Icon(Icons.pause,
                                          size: 10, color: Colors.white),
                                    ),
                                  ),
                              ],
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(item['title'] as String,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isIndefinitelyPaused
                                              ? Colors.grey
                                              : null)),
                                ),
                                if (isIndefinitelyPaused)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.deepOrange
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'PAUSED',
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: Colors.deepOrange,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  )
                                else if (isSkipPending)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.orange.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'SKIP NEXT',
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: Colors.orange,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: Text(
                              "${item['category']}  •  ${_freqLabel(item['frequency'] as String)}"
                              "${item['start_date'] != null ? '  •  Since ${item['start_date']}' : ''}",
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  "${isExpense ? '-' : '+'}${CurrencyService.format((item['amount'] as num).toDouble())}",
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: isIndefinitelyPaused
                                          ? Colors.grey
                                          : isExpense
                                              ? Colors.redAccent
                                              : Colors.green),
                                ),
                                Text(
                                  isIndefinitelyPaused ? "Paused" : nextLabel,
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: isIndefinitelyPaused
                                          ? Colors.deepOrange
                                          : isOverdue
                                              ? Colors.red
                                              : cs.onSurface
                                                  .withValues(alpha: 0.5)),
                                ),
                                // R-2: History button
                                InkWell(
                                  onTap: () => _showHistory(item),
                                  borderRadius: BorderRadius.circular(4),
                                  child: const Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 2),
                                    child: Text("📋",
                                        style: TextStyle(fontSize: 14)),
                                  ),
                                ),
                                // Context menu — skip/pause/edit/delete
                                PopupMenuButton<String>(
                                  icon: const Icon(Icons.more_vert, size: 16),
                                  padding: EdgeInsets.zero,
                                  tooltip: 'Options',
                                  onSelected: (value) {
                                    if (value == 'skip') {
                                      _showSwipeMenu(item);
                                    } else if (value == 'pause') {
                                      _togglePause(item);
                                    } else if (value == 'edit') {
                                      _showAddDialog(existing: item);
                                    } else if (value == 'delete') {
                                      showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text("Delete Recurring"),
                                          content: Text(
                                              "Delete \"${item['title']}\"? It will stop recurring."),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: const Text("Cancel"),
                                            ),
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, true),
                                              child: const Text("Delete",
                                                  style: TextStyle(
                                                      color: Colors.red)),
                                            ),
                                          ],
                                        ),
                                      ).then((confirm) async {
                                        if (confirm == true) {
                                          await DBService.deleteRecurring(
                                              item['id'] as int);
                                          _load();
                                        }
                                      });
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'skip',
                                      child: Row(children: [
                                        const Icon(Icons.skip_next_outlined,
                                            size: 16),
                                        const SizedBox(width: 8),
                                        Text(isSkipPending
                                            ? 'Cancel skip'
                                            : 'Skip next'),
                                      ]),
                                    ),
                                    PopupMenuItem(
                                      value: 'pause',
                                      child: Row(children: [
                                        Icon(
                                            isIndefinitelyPaused
                                                ? Icons.play_arrow_outlined
                                                : Icons.pause_outlined,
                                            size: 16),
                                        const SizedBox(width: 8),
                                        Text(isIndefinitelyPaused
                                            ? 'Resume'
                                            : 'Pause'),
                                      ]),
                                    ),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Row(children: [
                                        Icon(Icons.edit_outlined, size: 16),
                                        SizedBox(width: 8),
                                        Text('Edit'),
                                      ]),
                                    ),
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Row(children: [
                                        Icon(Icons.delete_outline,
                                            size: 16, color: Colors.red),
                                        SizedBox(width: 8),
                                        Text('Delete',
                                            style:
                                                TextStyle(color: Colors.red)),
                                      ]),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            onLongPress: () => _showAddDialog(existing: item),
                            onTap: () => showDialog(
                              context: context,
                              builder: (_) => AlertDialog(
                                title: Text(item['title'] as String),
                                content: Builder(builder: (ctx) {
                                  final amt =
                                      (item['amount'] as num).toDouble();
                                  final freq =
                                      item['frequency'] as String? ?? 'monthly';
                                  final startDate =
                                      item['start_date'] as String?;
                                  // RC-1: Total cost calculation
                                  String totalCostStr = '';
                                  if (startDate != null) {
                                    try {
                                      final start = DateTime.parse(startDate);
                                      final monthsElapsed = (DateTime.now()
                                                  .difference(start)
                                                  .inDays /
                                              30)
                                          .floor()
                                          .clamp(0, 999);
                                      double monthlyAmt = amt;
                                      if (freq == 'weekly') {
                                        monthlyAmt = amt * 4.33;
                                      }
                                      if (freq == 'biweekly') {
                                        monthlyAmt = amt * 2.17;
                                      }
                                      if (freq == 'quarterly') {
                                        monthlyAmt = amt / 3;
                                      }
                                      if (freq == 'yearly') {
                                        monthlyAmt = amt / 12;
                                      }
                                      final totalPaid =
                                          monthlyAmt * monthsElapsed;
                                      if (monthsElapsed > 0) {
                                        totalCostStr =
                                            '\nTotal paid so far: ${CurrencyService.format(totalPaid)} ($monthsElapsed months)';
                                      }
                                    } catch (_) {}
                                  }
                                  return Text(
                                      "Amount: ${CurrencyService.format(amt)}\n"
                                      "Next: ${_nextDateLabel(item['next_date'] as String)} (${item['next_date']})\n"
                                      "Frequency: ${_freqLabel(freq)}\n"
                                      "Starts: ${startDate ?? 'N/A'}"
                                      "$totalCostStr");
                                }),
                                actions: [
                                  if ((item['is_expense'] as int) == 1)
                                    ElevatedButton.icon(
                                      icon: const Icon(Icons.add_circle_outline,
                                          size: 16),
                                      label: const Text("Log Now"),
                                      onPressed: () {
                                        Navigator.pop(context);
                                        // BT-5: Pre-fill amount for editing before logging
                                        final amtCtrl = TextEditingController(
                                            text: (item['amount'] as num)
                                                .toStringAsFixed(0));
                                        showModalBottomSheet(
                                          context: context,
                                          isScrollControlled: true,
                                          shape: const RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.vertical(
                                                      top:
                                                          Radius.circular(20))),
                                          builder: (_) => Padding(
                                            padding: EdgeInsets.fromLTRB(
                                                24,
                                                20,
                                                24,
                                                MediaQuery.of(context)
                                                        .viewInsets
                                                        .bottom +
                                                    24),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Text("Log: ${item['title']}",
                                                    style: const TextStyle(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.bold)),
                                                const SizedBox(height: 4),
                                                const Text(
                                                    "Adjust amount if needed (e.g. variable bills like electricity)",
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey)),
                                                const SizedBox(height: 14),
                                                TextField(
                                                  controller: amtCtrl,
                                                  keyboardType:
                                                      TextInputType.number,
                                                  autofocus: true,
                                                  decoration: InputDecoration(
                                                    labelText: "Amount",
                                                    prefixText:
                                                        "${CurrencyService.symbol} ",
                                                    border: OutlineInputBorder(
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(12)),
                                                  ),
                                                ),
                                                const SizedBox(height: 14),
                                                ElevatedButton(
                                                  onPressed: () async {
                                                    final amt = double.tryParse(
                                                        amtCtrl.text);
                                                    if (amt == null || amt <= 0)
                                                      return;
                                                    Navigator.pop(context);
                                                    await _logNow({
                                                      ...item,
                                                      'amount': amt
                                                    });
                                                  },
                                                  style: ElevatedButton.styleFrom(
                                                      backgroundColor:
                                                          Colors.green,
                                                      foregroundColor:
                                                          Colors.white,
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          vertical: 14),
                                                      shape:
                                                          RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          12))),
                                                  child: const Text(
                                                      "Confirm & Log"),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.green,
                                        foregroundColor: Colors.white,
                                      ),
                                    ),
                                  TextButton(
                                    onPressed: () async {
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text("Delete Recurring"),
                                          content: Text(
                                              "Delete \"${item['title']}\"? It will stop recurring."),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: const Text("Cancel"),
                                            ),
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, true),
                                              child: const Text("Delete",
                                                  style: TextStyle(
                                                      color: Colors.red)),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirm == true) {
                                        await DBService.deleteRecurring(
                                            item['id'] as int);
                                        if (mounted) Navigator.pop(context);
                                        _load();
                                      }
                                    },
                                    child: const Text("Delete",
                                        style: TextStyle(color: Colors.red)),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.pop(context),
                                    child: const Text("Close"),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }

  Future<void> _showSwipeMenu(Map<String, dynamic> item) async {
    final pausedUntil = item['paused_until'] as String?;
    final isIndefinitelyPaused = pausedUntil == '9999-12-31';
    final isSkipPending = pausedUntil != null &&
        pausedUntil != '9999-12-31' &&
        pausedUntil.isNotEmpty;

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.skip_next_outlined),
              title: Text(isSkipPending
                  ? "Cancel skip next occurrence"
                  : "Skip next occurrence"),
              subtitle: isSkipPending
                  ? const Text("Remove the pending skip")
                  : const Text("Log once without an expense"),
              onTap: () {
                Navigator.pop(context);
                if (isSkipPending) {
                  // Cancel the skip
                  DBService.updateRecurring({...item, 'paused_until': null})
                      .then((_) => _load());
                } else {
                  _skipNext(item);
                }
              },
            ),
            ListTile(
              leading: Icon(isIndefinitelyPaused
                  ? Icons.play_arrow_outlined
                  : Icons.pause_outlined),
              title: Text(isIndefinitelyPaused
                  ? "Resume recurring"
                  : "Pause indefinitely"),
              subtitle: Text(isIndefinitelyPaused
                  ? "Start tracking again"
                  : "Stop until manually resumed"),
              onTap: () {
                Navigator.pop(context);
                _togglePause(item);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text("Edit"),
              onTap: () {
                Navigator.pop(context);
                _showAddDialog(existing: item);
              },
            ),
          ],
        ),
      ),
    );
  }
}
