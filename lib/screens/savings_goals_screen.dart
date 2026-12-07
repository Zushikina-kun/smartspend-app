import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_localizations.dart';
import '../services/db_service.dart';
import '../services/notification_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_voice_service.dart';
import '../services/currency_service.dart';
import '../services/event_bus.dart';
import '../widgets/info_button.dart';
import '../widgets/history_sheet.dart';
import '../widgets/peso_mascot.dart';
import '../widgets/peso_screen_tip.dart';

class SavingsGoalsScreen extends StatefulWidget {
  const SavingsGoalsScreen({super.key});

  @override
  State<SavingsGoalsScreen> createState() => _SavingsGoalsScreenState();
}

class _SavingsGoalsScreenState extends State<SavingsGoalsScreen> {
  List<Map<String, dynamic>> _goals = [];
  bool _loading = true;
  StreamSubscription<AppEvent>? _eventSub;
  // G-2: monthly contributions per goal (goal_id -> total this month)
  Map<int, double> _monthlyContributions = {};
  // GROUP 4B: round-up totals per goal, loaded once per _load cycle.
  // Round-ups are already applied to each goal's current_amount when the
  // expense is logged, so the progress bar includes them; this map powers
  // the "includes ₱X from round-ups" breakdown chip.
  Map<int, double> _roundUpTotals = {};

  @override
  void initState() {
    super.initState();
    PesoContextService.setScreen('goals');
    _load();
    // Auto-refresh when AI actions add/update/delete goals
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.goalChanged) _load();
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final goals = await DBService.getGoals();

    // G-2: compute this-month contributions per goal
    final now = DateTime.now();
    final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final Map<int, double> monthlyContribs = {};

    // GROUP 4B: bulk-fetch all round-up totals in one query instead of
    // issuing one query per goal. getGoalContributionHistory cannot be batched
    // across goals because each goal may have a different count of rows and
    // the history is used for per-goal monthly-contribution filtering below;
    // a single cross-goal history query would require post-filtering in Dart
    // and offer little gain given the typical goal count is small (< 20).
    final Map<int, double> roundUpTotals =
        await DBService.getRoundUpTotalsForAllGoals();

    for (final g in goals) {
      final id = g['id'] as int;
      try {
        final history =
            await DBService.getGoalContributionHistory(id, limit: 200);
        double total = 0;
        for (final h in history) {
          // History rows are stamped with `timestamp` and record the net
          // `delta` of each contribution (reversals carry a negative delta).
          final dateStr = h['timestamp'] as String? ?? '';
          if (dateStr.startsWith(monthKey)) {
            total += (h['delta'] as num?)?.toDouble() ?? 0;
          }
        }
        monthlyContribs[id] = total;
      } catch (_) {}
    }

    setState(() {
      _goals = goals;
      _monthlyContributions = monthlyContribs;
      _roundUpTotals = roundUpTotals;
      _loading = false;
    });

    // G-2: schedule auto-remind notifications for goals with auto_remind=1
    // Only fire when current-month contributions are below the monthly target.
    if (!kIsWeb) {
      for (final g in goals) {
        final autoRemind = (g['auto_remind'] as int? ?? 0) == 1;
        if (autoRemind) {
          final target = (g['monthly_target'] as num?)?.toDouble() ?? 0;
          final contributed = monthlyContribs[g['id']] ?? 0.0;
          if (target > 0 && contributed < target) {
            _scheduleMonthlyGoalReminder(g);
          }
        }
      }
    }
  }

  // G-2: Schedule a monthly notification at start of month for goal contributions
  Future<void> _scheduleMonthlyGoalReminder(Map<String, dynamic> goal) async {
    if (kIsWeb) return;
    try {
      final target = (goal['monthly_target'] as num?)?.toDouble() ?? 0;
      if (target <= 0) return;
      final contributed = _monthlyContributions[goal['id']] ?? 0.0;
      final shortfall = target - contributed;
      if (shortfall <= 0) return;
      // Month-guard: schedule at most once per goal per calendar month, no
      // matter how many times _load() runs (screen revisits, event reloads).
      final now = DateTime.now();
      final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final guardKey = 'goal_reminder_sent_${goal['id']}_$monthKey';
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(guardKey) == true) return;
      await NotificationService.scheduleGoalReminder(
        goalId: goal['id'] as int,
        goalName: goal['name'] as String,
        shortfall: shortfall,
      );
      await prefs.setBool(guardKey, true);
    } catch (_) {}
  }

  void _showEmergencyFundDialog() async {
    // Check if emergency fund already exists
    final existing = _goals
        .where((g) => (g['name'] as String).toLowerCase().contains('emergency'))
        .firstOrNull;
    if (existing != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("You already have an emergency fund goal!"),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }

    // Get monthly expenses to calculate recommended target
    final income = await DBService.getMonthlyIncome();
    final currentMonth = DateTime.now().toIso8601String().substring(0, 7);
    final expenses = await DBService.getExpenses(month: currentMonth);
    final monthlySpend = expenses.fold<double>(0, (s, e) => s + e.amount);
    final base =
        monthlySpend > 0 ? monthlySpend : (income > 0 ? income * 0.5 : 5000.0);
    final recommended3 = base * 3;
    final recommended6 = base * 6;

    if (!mounted) return;
    int months = 3;
    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text("Emergency Fund"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "An emergency fund covers unexpected expenses — job loss, medical bills, repairs. "
                "Experts recommend 3–6 months of living expenses.",
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 16),
              const Text("Recommended target:",
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setD(() => months = 3),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: months == 3
                              ? Theme.of(ctx)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.15)
                              : Colors.grey.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: months == 3
                                ? Theme.of(ctx).colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          children: [
                            const Text("3 months",
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text(CurrencyService.format(recommended3),
                                style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setD(() => months = 6),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: months == 6
                              ? Theme.of(ctx)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.15)
                              : Colors.grey.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: months == 6
                                ? Theme.of(ctx).colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          children: [
                            const Text("6 months",
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text(CurrencyService.format(recommended6),
                                style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text("Cancel")),
            ElevatedButton(
              onPressed: () async {
                final target = months == 3 ? recommended3 : recommended6;
                await DBService.insertGoal({
                  'name': 'Emergency Fund',
                  'purpose': '$months-month emergency buffer',
                  'target_amount': target,
                  'current_amount': 0.0,
                  'start_date':
                      DateTime.now().toIso8601String().substring(0, 10),
                  'created_at': DateTime.now().toIso8601String(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(
                        "Emergency fund goal created: ${CurrencyService.format(months == 3 ? recommended3 : recommended6)}"),
                    backgroundColor: Colors.green,
                    behavior: SnackBarBehavior.floating,
                  ));
                }
              },
              child: const Text("Create Goal"),
            ),
          ],
        ),
      ),
    );
  }

  /// G-3: Adjust goal balance with +/- delta and confirmation dialog.
  void _showAdjustBalanceDialog(Map<String, dynamic> goal) {
    final deltaCtrl = TextEditingController();
    bool isAdd = true;

    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text("Adjust Balance — ${goal['name']}"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "Current balance: ${CurrencyService.format((goal['current_amount'] as num).toDouble())}",
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setDlg(() => isAdd = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: isAdd
                              ? Colors.green.withValues(alpha: 0.15)
                              : Colors.grey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isAdd
                                ? Colors.green.withValues(alpha: 0.5)
                                : Colors.transparent,
                          ),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add, color: Colors.green, size: 18),
                            SizedBox(width: 4),
                            Text("Add",
                                style: TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setDlg(() => isAdd = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: !isAdd
                              ? Colors.orange.withValues(alpha: 0.15)
                              : Colors.grey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: !isAdd
                                ? Colors.orange.withValues(alpha: 0.5)
                                : Colors.transparent,
                          ),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.remove, color: Colors.orange, size: 18),
                            SizedBox(width: 4),
                            Text("Withdraw",
                                style: TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: deltaCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                autofocus: true,
                decoration: InputDecoration(
                  labelText: "Amount",
                  prefixText: "${CurrencyService.symbol} ",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                final delta = double.tryParse(deltaCtrl.text);
                if (delta == null || delta <= 0) return;
                final oldAmount = (goal['current_amount'] as num).toDouble();
                final target = (goal['target_amount'] as num).toDouble();
                final newAmount = isAdd
                    ? (oldAmount + delta).clamp(0.0, target)
                    : (oldAmount - delta).clamp(0.0, target);
                final action = isAdd
                    ? "Add ${CurrencyService.symbol}${delta.toStringAsFixed(0)} to this goal?"
                    : "Withdraw ${CurrencyService.symbol}${delta.toStringAsFixed(0)} from this goal?";
                // Confirmation dialog
                if (!ctx.mounted) return;
                final confirm = await showDialog<bool>(
                  context: ctx,
                  builder: (c2) => AlertDialog(
                    title: const Text("Confirm Adjustment"),
                    content: Text(action),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c2, false),
                          child: const Text("Cancel")),
                      ElevatedButton(
                          onPressed: () => Navigator.pop(c2, true),
                          child: const Text("Confirm")),
                    ],
                  ),
                );
                if (confirm != true) return;
                await DBService.updateGoal(
                    {...goal, 'current_amount': newAmount},
                    source: isAdd ? 'manual' : 'withdrawal');
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                await _checkGoalMilestone(newAmount, target,
                    goal['name'] as String, goal['id'] as int);
              },
              child: const Text("Apply"),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddDialog({Map<String, dynamic>? existing}) {
    final nameCtrl = TextEditingController(text: existing?['name'] ?? '');
    final purposeCtrl = TextEditingController(text: existing?['purpose'] ?? '');
    final targetCtrl = TextEditingController(
        text: existing != null
            ? (existing['target_amount'] as double).toStringAsFixed(0)
            : '');
    final savedCtrl = TextEditingController(
        text: existing != null
            ? (existing['current_amount'] as double).toStringAsFixed(0)
            : '0');
    // G-2: monthly target and auto-remind
    final monthlyTargetCtrl = TextEditingController(
        text: existing != null
            ? ((existing['monthly_target'] as num?)?.toDouble() ?? 0) > 0
                ? ((existing['monthly_target'] as num).toDouble())
                    .toStringAsFixed(0)
                : ''
            : '');
    bool autoRemind =
        existing != null ? (existing['auto_remind'] as int? ?? 0) == 1 : false;
    String? startDate = existing?['start_date'] ??
        DateTime.now().toIso8601String().substring(0, 10);
    String? deadline = existing?['deadline'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(existing == null ? "New Savings Goal" : "Edit Goal",
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: "Goal Name",
                  hintText: "e.g. New Phone, Vacation, Emergency Fund",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: purposeCtrl,
                decoration: InputDecoration(
                  labelText: "Purpose / Reason (optional)",
                  hintText: "e.g. Emergency backup, Loan repayment, Trip",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: targetCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: "Target Amount",
                        prefixText: "${CurrencyService.symbol} ",
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // G-3: "Already Saved" is read-only when editing; use Adjust Balance for changes
                  Expanded(
                    child: TextField(
                      controller: savedCtrl,
                      keyboardType: TextInputType.number,
                      readOnly: existing != null,
                      decoration: InputDecoration(
                        labelText: "Already Saved",
                        prefixText: "${CurrencyService.symbol} ",
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        filled: existing != null,
                        fillColor: existing != null
                            ? Colors.grey.withValues(alpha: 0.08)
                            : null,
                        helperText: existing != null ? "Use ± to adjust" : null,
                        helperStyle: existing != null
                            ? const TextStyle(fontSize: 10)
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
              // G-3: Adjust Balance shortcut when editing
              if (existing != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.tune, size: 16),
                  label: const Text("Adjust Balance (+ / −)",
                      style: TextStyle(fontSize: 13)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showAdjustBalanceDialog(existing);
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
              // G-2: Monthly target and auto-remind
              const SizedBox(height: 12),
              TextField(
                controller: monthlyTargetCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: "Monthly target (optional)",
                  hintText: "e.g. 1000",
                  prefixText: "${CurrencyService.symbol} ",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  helperText: "Shows behind-schedule alert if under target",
                  helperStyle: const TextStyle(fontSize: 10),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Checkbox(
                    value: autoRemind,
                    onChanged: (v) => setSheet(() => autoRemind = v ?? false),
                  ),
                  const Expanded(
                    child: Text("Monthly reminder notification",
                        style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.play_arrow, size: 16),
                      label: Text(startDate != null
                          ? "Start: $startDate"
                          : "Set Start Date"),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: DateTime.now(),
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (picked != null) {
                          setSheet(() => startDate =
                              picked.toIso8601String().substring(0, 10));
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.flag, size: 16),
                      label: Text(deadline ?? "Set Deadline"),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate:
                              DateTime.now().add(const Duration(days: 30)),
                          firstDate: DateTime(DateTime.now().year - 1),
                          lastDate: DateTime(2030),
                        );
                        if (picked != null) {
                          setSheet(() => deadline =
                              picked.toIso8601String().substring(0, 10));
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  final target = double.tryParse(targetCtrl.text);
                  final saved = double.tryParse(savedCtrl.text) ?? 0;
                  if (name.isEmpty || target == null || target <= 0) return;

                  final data = {
                    if (existing != null) 'id': existing['id'],
                    'name': name,
                    'purpose': purposeCtrl.text.trim().isEmpty
                        ? null
                        : purposeCtrl.text.trim(),
                    'target_amount': target,
                    'current_amount': saved,
                    'start_date': startDate,
                    'deadline': deadline,
                    // G-2: monthly target and auto-remind
                    'monthly_target':
                        double.tryParse(monthlyTargetCtrl.text) ?? 0.0,
                    'auto_remind': autoRemind ? 1 : 0,
                    'created_at': existing?['created_at'] ??
                        DateTime.now().toIso8601String(),
                  };

                  if (existing == null) {
                    await DBService.insertGoal(data);
                  } else {
                    await DBService.updateGoal(data);
                  }

                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();

                  // Show contribution tip AFTER sheet closes (on main context)
                  if (deadline != null && target > saved) {
                    try {
                      final deadlineDate = DateTime.parse(deadline!);
                      final monthsLeft =
                          deadlineDate.difference(DateTime.now()).inDays / 30;
                      if (monthsLeft > 0 && mounted) {
                        final monthly = (target - saved) / monthsLeft;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(
                              "💡 Save ${CurrencyService.format(monthly)}/month to reach your goal by deadline"),
                          behavior: SnackBarBehavior.floating,
                          duration: const Duration(seconds: 4),
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                        ));
                      }
                    } catch (_) {}
                  }
                },
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(existing == null ? "Create Goal" : "Save Changes"),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _checkGoalMilestone(double savedAmount, double targetAmount,
      String goalName, int goalId) async {
    if (targetAmount <= 0) return;
    final pct = (savedAmount / targetAmount * 100).round();

    String? message;
    PesoMood mood = PesoMood.celebrating;

    final prefs = await SharedPreferences.getInstance();

    // Check milestones from highest to lowest so we only show one at a time
    // per invocation, and use per-goal-id per-milestone keys as specified.
    final milestones = [100, 75, 50, 25];
    int? triggeredMilestone;
    for (final m in milestones) {
      if (pct >= m) {
        final key = 'goal_milestone_${goalId}_$m';
        final alreadyShown = prefs.getBool(key) ?? false;
        if (!alreadyShown) {
          triggeredMilestone = m;
          await prefs.setBool(key, true);
          break;
        }
      }
    }

    if (triggeredMilestone == null) return;

    switch (triggeredMilestone) {
      case 100:
        message = '🏆 100% milestone reached for $goalName!\nGoal complete!';
        mood = PesoMood.excited;
        break;
      case 75:
        message =
            '🎉 75% milestone reached for $goalName!\nAlmost there — isang push na lang! 💪';
        mood = PesoMood.celebrating;
        break;
      case 50:
        message =
            '🎉 50% milestone reached for $goalName!\nKalahati na — hindi na malayo! 🔥';
        mood = PesoMood.celebrating;
        break;
      case 25:
        message =
            '🎯 25% milestone reached for $goalName!\nSimula palang — kaya mo!';
        mood = PesoMood.happy;
        break;
    }

    if (message == null || !mounted) return;

    final finalMood = mood;
    final finalMsg = message;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) {
        final cs = Theme.of(context).colorScheme;
        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              // ignore: prefer_const_constructors
              PesoMascot(size: 80, mood: finalMood),
              const SizedBox(height: 16),
              Text(
                finalMsg,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Salamat Peso! 💚'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Derive estimated monthly contribution rate from goal history / created_at.
  /// Returns null if rate cannot be determined.
  double? _deriveMonthlyRate(Map<String, dynamic> goal) {
    // First check for explicit monthly_contribution field (future-proofing)
    final explicit = goal['monthly_contribution'];
    if (explicit != null) {
      final v = (explicit as num).toDouble();
      if (v > 0) return v;
    }

    // Derive from (current_amount / months since created_at)
    final current = (goal['current_amount'] as num).toDouble();
    if (current <= 0) return null;

    final createdStr = goal['created_at'] as String?;
    if (createdStr == null) return null;

    try {
      final created = DateTime.parse(createdStr);
      final months = DateTime.now().difference(created).inDays / 30.0;
      if (months < 0.5) return null; // too early to derive meaningful rate
      return current / months;
    } catch (_) {
      return null;
    }
  }

  /// Return estimated completion month as "MMM yyyy" string, or null.
  String? _estimatedCompletion(Map<String, dynamic> goal) {
    final target = (goal['target_amount'] as num).toDouble();
    final current = (goal['current_amount'] as num).toDouble();
    if (current >= target) return null; // already done

    // If deadline is set, use that for the monthly rate calculation
    final deadlineStr = goal['deadline'] as String?;
    if (deadlineStr != null) {
      try {
        final deadline = DateTime.parse(deadlineStr);
        final monthsLeft = deadline.difference(DateTime.now()).inDays / 30.0;
        if (monthsLeft > 0) return null; // deadline already shows days-left
      } catch (_) {}
    }

    final rate = _deriveMonthlyRate(goal);
    if (rate == null || rate <= 0) return null;

    final monthsNeeded = (target - current) / rate;
    final completionDate =
        DateTime.now().add(Duration(days: (monthsNeeded * 30).round()));

    // Format as "MMM yyyy"
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return '${months[completionDate.month - 1]} ${completionDate.year}';
  }

  void _addContribution(Map<String, dynamic> goal) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text("Add to ${goal['name']}"),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: "Amount to add",
            prefixText: "${CurrencyService.symbol} ",
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final add = double.tryParse(ctrl.text);
              if (add == null || add <= 0) return;
              final target = (goal['target_amount'] as num).toDouble();
              final prevAmount = (goal['current_amount'] as num).toDouble();
              final newAmount = (prevAmount + add).clamp(0.0, target);
              await DBService.updateGoal({...goal, 'current_amount': newAmount},
                  source: 'manual');
              if (mounted) Navigator.pop(context);
              _load();

              // GM-4: Peso milestone celebrations (non-retroactive, SharedPreferences-gated)
              await _checkGoalMilestone(
                  newAmount, target, goal['name'] as String, goal['id'] as int);
            },
            child: const Text("Add"),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.savingsGoalsScreenTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PesoMascot(
              size: 30,
              mood: PesoMood.excited,
              tapMood: PesoMood.celebrating,
              idleSpeeches: PesoVoiceService.getAll(PesoContext.idleGoals),
              onTap: () {
                PesoSoundService.playTalk();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoContextService.getTip(screen: 'goals')),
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
            title: "Savings Goals",
            body:
                "A savings goal is a target amount you want to save up for — a new phone, a trip, an emergency fund, etc.\n\n"
                "Set a target amount and optional deadline. The app calculates how much you need to save per month to reach it.\n\n"
                "Tap the shield icon to auto-calculate an Emergency Fund based on your actual monthly spending.",
          ),
          IconButton(
            icon: const Icon(Icons.emergency_outlined),
            tooltip: "Emergency Fund",
            onPressed: _showEmergencyFundDialog,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_savings_goals',
        onPressed: () => _showAddDialog(),
        icon: const Icon(Icons.add),
        label: Text(AppLocalizations.of(context)!.newGoal),
      ),
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : _goals.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        children: [
                          SizedBox(
                            height: MediaQuery.of(context).size.height * 0.6,
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  PesoMascot.withSpeech(
                                    size: 64,
                                    mood: PesoMood.thinking,
                                    text:
                                        "Wala pang savings goal!\nSabi mo gusto mo ng laptop? Start iyon! 🎯",
                                  ),
                                  const SizedBox(height: 12),
                                  const Text("No savings goals yet",
                                      style: TextStyle(
                                          color: Colors.grey,
                                          fontWeight: FontWeight.w500)),
                                  const SizedBox(height: 4),
                                  const Text(
                                      "Tap + or tell Peso what you're saving for.",
                                      style: TextStyle(
                                          color: Colors.grey, fontSize: 12)),
                                  const SizedBox(height: 20),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.add),
                                    label: const Text("Create a Goal"),
                                    onPressed: () => _showAddDialog(),
                                  ),
                                  const SizedBox(height: 8),
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.shield_outlined,
                                        size: 16),
                                    label: const Text("Start Emergency Fund"),
                                    onPressed: _showEmergencyFundDialog,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: EdgeInsets.fromLTRB(16, 16, 16,
                            80 + MediaQuery.of(context).viewPadding.bottom),
                        itemCount: _goals.length,
                        itemBuilder: (_, i) {
                          final g = _goals[i];
                          final target = (g['target_amount'] as num).toDouble();
                          final current =
                              (g['current_amount'] as num).toDouble();
                          final ratio = (current / target).clamp(0.0, 1.0);
                          final done = current >= target;
                          final deadline = g['deadline'] as String?;

                          String? daysLeft;
                          if (deadline != null && !done) {
                            try {
                              final d = DateTime.parse(deadline);
                              final diff = d.difference(DateTime.now()).inDays;
                              daysLeft =
                                  diff > 0 ? "$diff days left" : "Overdue";
                            } catch (_) {}
                          }

                          return Card(
                            elevation: 2,
                            shadowColor: Colors.black.withValues(alpha: 0.08),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16)),
                            margin: const EdgeInsets.only(bottom: 12),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            if (done)
                                              const Icon(Icons.check_circle,
                                                  color: Colors.green,
                                                  size: 20),
                                            if (done) const SizedBox(width: 6),
                                            if (!done &&
                                                (g['name'] as String)
                                                    .toLowerCase()
                                                    .contains('emergency'))
                                              const Icon(Icons.shield,
                                                  color: Colors.teal, size: 20),
                                            if (!done &&
                                                (g['name'] as String)
                                                    .toLowerCase()
                                                    .contains('emergency'))
                                              const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(g['name'] as String,
                                                  style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 16,
                                                      color: (g['name']
                                                                  as String)
                                                              .toLowerCase()
                                                              .contains(
                                                                  'emergency')
                                                          ? Colors.teal
                                                          : null)),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                                Icons.add_circle_outline,
                                                size: 20),
                                            onPressed: done
                                                ? null
                                                : () => _addContribution(g),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                            tooltip: "Add contribution",
                                          ),
                                          const SizedBox(width: 4),
                                          IconButton(
                                            icon: const Icon(Icons.history,
                                                size: 18,
                                                color: Colors.blueGrey),
                                            onPressed: () async {
                                              final h = await DBService
                                                  .getGoalContributionHistory(
                                                      g['id'] as int);
                                              if (context.mounted) {
                                                HistorySheet.show(
                                                  context,
                                                  title:
                                                      '${g['name']} — Contributions',
                                                  subtitle:
                                                      '${h.length} contribution${h.length == 1 ? '' : 's'}',
                                                  titleIcon:
                                                      Icons.savings_outlined,
                                                  history: h,
                                                );
                                              }
                                            },
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                            tooltip:
                                                "View contribution history",
                                          ),
                                          const SizedBox(width: 4),
                                          IconButton(
                                            icon: const Icon(Icons.edit,
                                                size: 18),
                                            onPressed: () =>
                                                _showAddDialog(existing: g),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                          ),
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
                                                  title:
                                                      const Text("Delete Goal"),
                                                  content: Text(
                                                      "Delete \"${g['name']}\"? This cannot be undone."),
                                                  actions: [
                                                    TextButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              ctx, false),
                                                      child:
                                                          const Text("Cancel"),
                                                    ),
                                                    TextButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              ctx, true),
                                                      child: const Text(
                                                          "Delete",
                                                          style: TextStyle(
                                                              color:
                                                                  Colors.red)),
                                                    ),
                                                  ],
                                                ),
                                              );
                                              if (confirm == true) {
                                                await DBService.deleteGoal(
                                                    g['id'] as int);
                                                _load();
                                              }
                                            },
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  // Show purpose if set
                                  if (g['purpose'] != null &&
                                      (g['purpose'] as String).isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Text(
                                        g['purpose'] as String,
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: cs.onSurface
                                                .withValues(alpha: 0.55),
                                            fontStyle: FontStyle.italic),
                                      ),
                                    ),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: TweenAnimationBuilder<double>(
                                      tween:
                                          Tween<double>(begin: 0.0, end: ratio),
                                      duration:
                                          const Duration(milliseconds: 500),
                                      curve: Curves.easeInOut,
                                      builder: (context, animValue, _) {
                                        return LinearProgressIndicator(
                                          value: animValue,
                                          minHeight: 10,
                                          backgroundColor:
                                              cs.surfaceContainerHighest,
                                          valueColor: AlwaysStoppedAnimation(
                                              done
                                                  ? Colors.green
                                                  : Theme.of(context)
                                                      .colorScheme
                                                      .primary),
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  // ₱X more needed
                                  if (!done)
                                    Text(
                                      '${CurrencyService.format(target - current)} more needed',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: cs.onSurface
                                              .withValues(alpha: 0.6),
                                          fontWeight: FontWeight.w500),
                                    ),
                                  // G-2: Behind-schedule banner
                                  if (!done)
                                    Builder(builder: (_) {
                                      final monthlyTarget =
                                          (g['monthly_target'] as num?)
                                                  ?.toDouble() ??
                                              0;
                                      if (monthlyTarget <= 0)
                                        return const SizedBox.shrink();
                                      final thisMonthTotal =
                                          _monthlyContributions[
                                                  g['id'] as int] ??
                                              0;
                                      if (thisMonthTotal >= monthlyTarget)
                                        return const SizedBox.shrink();
                                      final shortfall =
                                          monthlyTarget - thisMonthTotal;
                                      return Container(
                                        margin: const EdgeInsets.only(top: 6),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: Colors.orange
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border: Border.all(
                                              color: Colors.orange
                                                  .withValues(alpha: 0.4)),
                                        ),
                                        child: Row(children: [
                                          const Icon(
                                              Icons.warning_amber_rounded,
                                              size: 14,
                                              color: Colors.orange),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Behind schedule – ₱${shortfall.toStringAsFixed(2)} short',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.orange,
                                                  fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                        ]),
                                      );
                                    }),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        "${CurrencyService.format(current)} / ${CurrencyService.format(target)}",
                                        style: TextStyle(
                                            color: cs.onSurface
                                                .withValues(alpha: 0.7),
                                            fontSize: 13),
                                      ),
                                      Row(
                                        children: [
                                          if (daysLeft != null)
                                            Text(daysLeft,
                                                style: TextStyle(
                                                    fontSize: 12,
                                                    color: daysLeft == "Overdue"
                                                        ? Colors.red
                                                        : cs.onSurface
                                                            .withValues(
                                                                alpha: 0.5))),
                                          if (done)
                                            const Text("Goal reached! 🎉",
                                                style: TextStyle(
                                                    color: Colors.green,
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 12)),
                                        ],
                                      ),
                                    ],
                                  ),
                                  if (!done)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            "${(ratio * 100).toStringAsFixed(0)}% — ${CurrencyService.format(target - current)} to go",
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurface
                                                    .withValues(alpha: 0.5)),
                                          ),
                                          if (g['start_date'] != null)
                                            Text(
                                              "Since ${g['start_date']}",
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  color: cs.onSurface
                                                      .withValues(alpha: 0.4)),
                                            ),
                                        ],
                                      ),
                                    ),
                                  // Estimated completion date
                                  if (!done)
                                    Builder(builder: (ctx) {
                                      final estDate = _estimatedCompletion(g);
                                      if (estDate != null) {
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(top: 3),
                                          child: Text(
                                            'Est. completion: $estDate',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurface
                                                    .withValues(alpha: 0.5)),
                                          ),
                                        );
                                      }
                                      // No rate derivable and no deadline set
                                      if (g['deadline'] == null) {
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(top: 3),
                                          child: Text(
                                            'Set a monthly contribution to see estimate',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: cs.onSurface
                                                    .withValues(alpha: 0.38),
                                                fontStyle: FontStyle.italic),
                                          ),
                                        );
                                      }
                                      return const SizedBox.shrink();
                                    }),
                                  if (!done)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: OutlinedButton.icon(
                                          onPressed: () => _addContribution(g),
                                          icon: const Icon(Icons.add, size: 16),
                                          label: const Text("Add Contribution",
                                              style: TextStyle(fontSize: 13)),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 8),
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                        ),
                                      ),
                                    ),
                                  // NI-2: Goal pace indicator (only when deadline set)
                                  if (!done && deadline != null)
                                    Builder(
                                      builder: (ctx) {
                                        try {
                                          final deadlineDate =
                                              DateTime.parse(deadline);
                                          final monthsLeft = deadlineDate
                                                  .difference(DateTime.now())
                                                  .inDays /
                                              30;
                                          if (monthsLeft <= 0) {
                                            return const SizedBox.shrink();
                                          }
                                          final needed =
                                              (target - current) / monthsLeft;
                                          // Estimate monthly contribution from income
                                          // We don't have income here, so just show the needed amount
                                          return Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Text(
                                              "💡 Save ${CurrencyService.format(needed)}/month to reach goal by deadline",
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: cs.primary
                                                      .withValues(alpha: 0.7),
                                                  fontWeight: FontWeight.w500),
                                            ),
                                          );
                                        } catch (_) {
                                          return const SizedBox.shrink();
                                        }
                                      },
                                    ),
                                  // Deadline nudge — tapping opens edit dialog to set deadline
                                  if (!done &&
                                      deadline == null &&
                                      current < target * 0.05)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: GestureDetector(
                                        onTap: () =>
                                            _showAddDialog(existing: g),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: Colors.amber
                                                .withValues(alpha: 0.09),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                                color: Colors.amber
                                                    .withValues(alpha: 0.3)),
                                          ),
                                          child: const Row(children: [
                                            Icon(Icons.flag_outlined,
                                                size: 13, color: Colors.amber),
                                            SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                "Tap to set a deadline — unlocks monthly contribution suggestions",
                                                style: TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.amber),
                                              ),
                                            ),
                                            Icon(Icons.chevron_right,
                                                size: 14, color: Colors.amber),
                                          ]),
                                        ),
                                      ),
                                    ),
                                  // GROUP 4B: Round-up contributions chip.
                                  // current_amount already includes
                                  // round-ups, so this is a breakdown, not
                                  // an extra amount.
                                  // Hidden on completed goals (current_amount >= target).
                                  Builder(builder: (_) {
                                    if (done) return const SizedBox.shrink();
                                    final roundUp =
                                        _roundUpTotals[g['id'] as int] ?? 0.0;
                                    if (roundUp <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: ActionChip(
                                        label: Text(
                                          'includes ₱${roundUp.toStringAsFixed(2)} from round-ups',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        avatar: const Icon(
                                            Icons.savings_outlined,
                                            size: 14),
                                        backgroundColor: Colors.green
                                            .withValues(alpha: 0.08),
                                        side: BorderSide(
                                            color: Colors.green
                                                .withValues(alpha: 0.3)),
                                        onPressed: () {
                                          showDialog(
                                            context: context,
                                            builder: (_) => AlertDialog(
                                              title: const Text(
                                                  'Round-Up Savings'),
                                              content: Text(
                                                  '₱${roundUp.toStringAsFixed(2)} of this goal\'s progress comes from round-up savings, and is already included in the saved amount shown above. '
                                                  'Round-ups are the small amounts added to reach the next whole number when you log an expense.'),
                                              actions: [
                                                TextButton(
                                                    onPressed: () =>
                                                        Navigator.pop(context),
                                                    child: const Text('OK')),
                                              ],
                                            ),
                                          );
                                        },
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4, vertical: 0),
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    );
                                  }),
                                ], // closes Column children
                              ), // closes Column
                            ), // closes Card Padding
                          ); // closes Card
                        }, // closes itemBuilder
                      ), // closes ListView.builder
                    ), // closes outer widget
          const PesoScreenTip(
            screenKey: 'tip_goals',
            tipText:
                'Set goals with deadlines — I\'ll track your monthly contribution needed! 🎯',
            mood: PesoMood.excited,
          ),
        ],
      ),
    );
  }
}
