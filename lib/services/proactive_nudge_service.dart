import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../models/budget.dart';
import 'db_service.dart';
import 'currency_service.dart';
import 'notification_service.dart';

/// Proactive AI nudge notifications — Rowan-style forward-looking alerts.
///
/// Runs once per day on app open. Checks 5 trigger conditions and fires
/// a local push notification when something actionable is detected.
/// Each condition has its own "last notified" key to prevent repeat nudges.
///
/// Gated by 'show_proactive_nudges' setting (default: true).
/// Separate from startup alerts (reactive). These are forward-looking.
class ProactiveNudgeService {
  static const _channelId = 'proactive_nudges';
  static const _channelName = 'Smart Suggestions';
  static const _channelDesc =
      'Forward-looking tips: upcoming bills, pace alerts, goal milestones';

  static const _idSubscriptionDue = 2001;
  static const _idPaceHigh = 2002;
  static const _idGoalClose = 2003;
  static const _idIncomeStale = 2004;
  static const _idShortfallRisk = 2005;
  static const _idSavingsMilestone = 2006;
  static const _idWeeklyCheckIn = 2007; // 12A

  static Future<void> check() async {
    try {
      final enabled =
          (await DBService.getSetting('show_proactive_nudges')) != 'false';
      if (!enabled) return;

      // Rate limit: only run once per day
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final lastCheck =
          await DBService.getSetting('last_proactive_nudge_check');
      if (lastCheck == today) return;
      await DBService.setSetting('last_proactive_nudge_check', today);

      await NotificationService.init();

      final now = DateTime.now();
      final currentMonth =
          '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final recurring = await DBService.getRecurring();
      final goals = await DBService.getGoals();
      final income = await DBService.getMonthlyIncome();
      final expenses = await DBService.getExpenses(month: currentMonth);
      final wallets = await DBService.getWallets();
      final walletTotal =
          wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
      final incomeWalletMode = await DBService.getIncomeWalletMode();
      final accountType =
          await DBService.getSetting('account_type') ?? 'general';

      await _checkUpcomingBill(recurring, now);

      if (incomeWalletMode && income > 0) {
        await _checkHighPace(expenses, income, now);
      }

      await _checkGoalMilestone(goals);

      // FIX G: goal momentum (on-track / off-track / completed)
      await _checkGoalMomentum(goals, expenses, now);

      if (accountType == 'student' || accountType == 'general') {
        await _checkStaleIncome(income, now);
      }

      if (incomeWalletMode && income > 0 && walletTotal > 0) {
        await _checkShortfallRisk(expenses, income, walletTotal, now);
      }

      // Positive reinforcement — only fires when things are going well
      if (incomeWalletMode && income > 0) {
        await _checkSavingsMilestone(expenses, income, now);
      }

      // 12A: Weekly spending accountability check-in — fires on Sundays (weekday == 7)
      // or the last day of the week if the user opened the app then
      final budgets = await DBService.getBudgets();
      if (budgets.isNotEmpty) {
        await _checkWeeklyAccountability(expenses, budgets, income, now);
      }
    } catch (_) {
      // Best-effort — never crash the app
    }
  }

  // ── Trigger 1: Recurring bill due in 3 days ─────────────────────────────
  static Future<void> _checkUpcomingBill(
      List<Map<String, dynamic>> recurring, DateTime now) async {
    final today = DateFormat('yyyy-MM-dd').format(now);
    final lastKey = 'nudge_sub_due_$today';
    if (await DBService.getSetting(lastKey) != null) return;

    for (final r in recurring) {
      if ((r['is_expense'] as int? ?? 1) != 1) continue;
      try {
        final nextDate = DateTime.parse(r['next_date'] as String);
        final daysUntil = nextDate.difference(now).inDays;
        if (daysUntil >= 0 && daysUntil <= 3) {
          final title = r['title'] as String;
          final amount = (r['amount'] as num).toDouble();
          await DBService.setSetting(lastKey, 'true');
          await _show(
            _idSubscriptionDue,
            '📅 Bill due ${daysUntil == 0 ? 'today' : 'in $daysUntil day${daysUntil == 1 ? '' : 's'}'}',
            '$title — ${CurrencyService.format(amount)}. Tap to review.',
          );
          return;
        }
      } catch (_) {}
    }
  }

  // ── Trigger 2: Spending pace 40%+ above weekly budget ──────────────────
  static Future<void> _checkHighPace(
      List<Expense> expenses, double income, DateTime now) async {
    final weekKey = 'nudge_pace_${DateFormat('yyyy-ww').format(now)}';
    if (await DBService.getSetting(weekKey) != null) return;

    final weekStart = now.subtract(const Duration(days: 7));
    double weekTotal = 0;
    final catTotals = <String, double>{};
    for (final e in expenses) {
      try {
        final d = DateTime.parse(e.date);
        if (!d.isBefore(weekStart)) {
          weekTotal += e.amount;
          catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
        }
      } catch (_) {}
    }
    if (weekTotal == 0) return;

    final weeklyBudget = income / 4.33;
    if (weekTotal > weeklyBudget * 1.4) {
      final topCat = catTotals.isEmpty
          ? null
          : (catTotals.entries.toList()
                ..sort((a, b) => b.value.compareTo(a.value)))
              .first;
      final overage = ((weekTotal / weeklyBudget - 1) * 100).toStringAsFixed(0);
      await DBService.setSetting(weekKey, 'true');
      await _show(
        _idPaceHigh,
        '⚠️ Spending ${overage}% above your usual this week',
        topCat != null
            ? '${topCat.key} is your biggest driver — ${CurrencyService.format(topCat.value)}. Tap to review.'
            : 'You\'ve spent ${CurrencyService.format(weekTotal)} this week.',
      );
    }
  }

  // ── Trigger 3: Goal within ₱500 of target ──────────────────────────────
  static Future<void> _checkGoalMilestone(
      List<Map<String, dynamic>> goals) async {
    final monthKey = DateTime.now().toIso8601String().substring(0, 7);
    for (final g in goals) {
      final target = (g['target_amount'] as num).toDouble();
      final current = (g['current_amount'] as num).toDouble();
      if (current >= target) continue;
      final gap = target - current;
      if (gap <= 500 && gap > 0) {
        final milestoneKey = 'nudge_goal_${g['id']}_$monthKey';
        if (await DBService.getSetting(milestoneKey) != null) continue;
        await DBService.setSetting(milestoneKey, 'true');
        await _show(
          _idGoalClose,
          '🎯 Almost there — ${g['name']}',
          'Only ${CurrencyService.format(gap)} away from your goal! Tap to add a contribution.',
        );
        return;
      }
    }
  }

  // ── Trigger 4: Income not logged in 30+ days ───────────────────────────
  static Future<void> _checkStaleIncome(double income, DateTime now) async {
    if (income <= 0) return;
    final monthKey = DateFormat('yyyy-MM').format(now);
    final staleKey = 'nudge_stale_income_$monthKey';
    if (await DBService.getSetting(staleKey) != null) return;

    final allIncome = await DBService.getIncome();
    if (allIncome.isEmpty) return;

    try {
      final lastDate = DateTime.parse(allIncome.first['date'] as String);
      final daysSince = now.difference(lastDate).inDays;
      if (daysSince >= 30) {
        await DBService.setSetting(staleKey, 'true');
        await _show(
          _idIncomeStale,
          '💸 No allowance logged in $daysSince days',
          'Have you received money recently? Log it to keep your Financial Health Score accurate.',
        );
      }
    } catch (_) {}
  }

  // ── Trigger 5: Shortfall risk before end of month ──────────────────────
  static Future<void> _checkShortfallRisk(List<Expense> expenses, double income,
      double walletTotal, DateTime now) async {
    final monthKey = DateFormat('yyyy-MM').format(now);
    final riskKey = 'nudge_shortfall_$monthKey';
    if (await DBService.getSetting(riskKey) != null) return;

    final daysElapsed = now.day.toDouble();
    if (daysElapsed < 5) return; // too early in the month
    final totalSpent = expenses.fold<double>(0, (s, e) => s + e.amount);
    final dailyRate = totalSpent / daysElapsed;
    final daysLeft = DateTime(now.year, now.month + 1, 0).day - now.day;
    final projectedRemaining = walletTotal - (dailyRate * daysLeft);

    if (projectedRemaining < 0) {
      final shortfall = -projectedRemaining;
      await DBService.setSetting(riskKey, 'true');
      await _show(
        _idShortfallRisk,
        '📉 At this pace, you may run short',
        'Projected shortfall: ${CurrencyService.format(shortfall)} before month end. Tap to check your spending.',
      );
    }
  }

  // ── Trigger 6: Positive — savings milestone (saving ≥20% of income) ──────
  static Future<void> _checkSavingsMilestone(
      List<Expense> expenses, double income, DateTime now) async {
    final monthKey = DateFormat('yyyy-MM').format(now);
    final milestoneKey = 'nudge_savings_milestone_$monthKey';
    if (await DBService.getSetting(milestoneKey) != null) return;

    // Only fire mid-month (day 15+) so we have enough data
    if (now.day < 15) return;

    final totalSpent = expenses.fold<double>(0, (s, e) => s + e.amount);
    final saved = income - totalSpent;
    final savingsRate = income > 0 ? saved / income : 0;

    // Fire if saving ≥20% AND absolute amount is meaningful (≥₱200)
    if (savingsRate >= 0.20 && saved >= 200) {
      await DBService.setSetting(milestoneKey, 'true');
      final pct = (savingsRate * 100).toStringAsFixed(0);
      await _show(
        _idSavingsMilestone,
        '🎉 Great progress — you\'ve saved ${pct}% this month!',
        'You\'ve spent ${CurrencyService.format(totalSpent)} out of '
            '${CurrencyService.format(income)} — '
            '${CurrencyService.format(saved)} saved so far. Keep it up!',
      );
    }
  }

  // ── Trigger 7: Weekly spending accountability check-in (12A) ─────────────
  // Fires once per week (ISO week key) regardless of day, but the message is
  // framed as a Sunday wrap-up. Shows top category vs weekly budget target.
  static Future<void> _checkWeeklyAccountability(List<Expense> expenses,
      List<Budget> budgets, double monthlyIncome, DateTime now) async {
    final weekKey = 'nudge_accountability_${DateFormat('yyyy-ww').format(now)}';
    if (await DBService.getSetting(weekKey) != null) return;

    // Compute this week's spending by category
    final weekStart = now.subtract(Duration(days: now.weekday - 1));
    final catTotals = <String, double>{};
    double weekTotal = 0;
    for (final e in expenses) {
      try {
        final d = DateTime.parse(e.date);
        if (!d.isBefore(weekStart)) {
          catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
          weekTotal += e.amount;
        }
      } catch (_) {}
    }
    if (weekTotal == 0) return; // nothing spent this week — skip

    // Find top category
    final sortedCats = catTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topCat = sortedCats.isEmpty ? null : sortedCats.first;

    // Compute weekly budget (monthly ÷ 4.33)
    final weeklyBudget = monthlyIncome > 0 ? monthlyIncome / 4.33 : 0.0;
    final isUnder = weeklyBudget > 0 && weekTotal <= weeklyBudget;

    String title;
    String body;

    if (isUnder) {
      final saved = weeklyBudget - weekTotal;
      title = '✅ Great week — you stayed under budget!';
      body = 'You spent ${CurrencyService.format(weekTotal)} this week '
          '(budget: ${CurrencyService.format(weeklyBudget)}). '
          '${CurrencyService.format(saved)} to spare. 🎉';
    } else if (topCat != null) {
      title = '📊 Week Check-In';
      body = '${topCat.key} was your biggest spend this week: '
          '${CurrencyService.format(topCat.value)}. '
          'Total: ${CurrencyService.format(weekTotal)}. '
          '${weeklyBudget > 0 ? 'Weekly target: ${CurrencyService.format(weeklyBudget)}.' : 'Set a budget to track progress.'}';
    } else {
      return; // not enough data
    }

    await DBService.setSetting(weekKey, 'true');
    await _show(_idWeeklyCheckIn, title, body);
  }

  // ── FIX G: Savings goal momentum alerts ──────────────────────────────────
  // After day 15, for each goal with a monthly_target:
  //   on-track (contributions ≥ target): encouragement, once per month
  //   off-track (< 50% of target): nudge, once per month
  //   completed (current ≥ target): celebration, once ever
  static Future<void> _checkGoalMomentum(List<Map<String, dynamic>> goals,
      List<Expense> expenses, DateTime now) async {
    if (goals.isEmpty) return;
    final monthKey = DateFormat('yyyy-MM').format(now);

    for (final g in goals) {
      try {
        final goalId = g['id'] as int;
        final goalName = g['name'] as String;
        final targetAmount = (g['target_amount'] as num).toDouble();
        final currentAmount = (g['current_amount'] as num).toDouble();

        // Completed check — fires once ever
        if (currentAmount >= targetAmount) {
          final completedKey = 'goal_complete_$goalId';
          final fired = await DBService.getSetting(completedKey);
          if (fired == null) {
            await DBService.setSetting(completedKey, 'true');
            await _show(
              ('goal_complete_$goalId').hashCode,
              '🎉 Goal reached: $goalName!',
              'You\'ve hit your ₱${targetAmount.toStringAsFixed(0)} target! Congratulations! 🥳',
            );
          }
          continue; // skip on-track/off-track for completed goals
        }

        // Only fire momentum alerts after day 15
        if (now.day < 15) continue;

        // Derive monthly_target: use column if set, else compute from deadline
        double monthlyTarget = ((g['monthly_target'] as num?)?.toDouble() ?? 0);
        if (monthlyTarget <= 0) {
          final deadlineStr = g['deadline'] as String?;
          if (deadlineStr != null && deadlineStr.isNotEmpty) {
            try {
              final deadline = DateTime.parse(deadlineStr);
              final monthsLeft = (deadline.year - now.year) * 12 +
                  (deadline.month - now.month);
              final remaining = targetAmount - currentAmount;
              monthlyTarget = remaining / (monthsLeft < 1 ? 1 : monthsLeft);
            } catch (_) {}
          }
        }
        if (monthlyTarget <= 0) continue;

        // Sum goal contributions this month from goal_contribution_history
        final db = await DBService.getDB();
        final rows = await db.rawQuery('''
          SELECT COALESCE(SUM(delta), 0) as total
          FROM goal_contribution_history
          WHERE goal_id = ? AND strftime('%Y-%m', timestamp) = ?
        ''', [goalId, monthKey]);
        final contributed = (rows.first['total'] as num).toDouble();

        final onTrackKey = 'goal_ontrack_${goalId}_$monthKey';
        final offTrackKey = 'goal_offtrack_${goalId}_$monthKey';

        if (contributed >= monthlyTarget) {
          final fired = await DBService.getSetting(onTrackKey);
          if (fired == null) {
            await DBService.setSetting(onTrackKey, 'true');
            await _show(
              ('goal_ontrack_${goalId}_$monthKey').hashCode,
              '🎯 On track — $goalName!',
              'You\'ve contributed ₱${contributed.toStringAsFixed(0)} this month — right on target. Keep it up!',
            );
          }
        } else if (contributed < monthlyTarget * 0.5) {
          final fired = await DBService.getSetting(offTrackKey);
          if (fired == null) {
            await DBService.setSetting(offTrackKey, 'true');
            await _show(
              ('goal_offtrack_${goalId}_$monthKey').hashCode,
              '💡 $goalName needs attention',
              'Halfway through the month but only ₱${contributed.toStringAsFixed(0)} saved toward $goalName. Target: ₱${monthlyTarget.toStringAsFixed(0)}/month.',
            );
          }
        }
      } catch (_) {}
    }
  }

  // ── Internal: fire a local push notification ────────────────────────────
  static Future<void> _show(int id, String title, String body) async {
    const android = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    await NotificationService.plugin.show(
      id,
      title,
      body,
      const NotificationDetails(android: android),
    );
  }
}
