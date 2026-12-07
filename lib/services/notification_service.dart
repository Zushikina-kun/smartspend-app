import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'db_service.dart';

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();

  /// Public access for services that need to fire their own notifications.
  static FlutterLocalNotificationsPlugin get plugin => _plugin;
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb) {
      _initialized = true;
      return;
    }
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (NotificationResponse response) async {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'peso_notification_tap_payload',
            response.payload ?? response.notificationResponseType.name,
          );

          // Handle bill reminder actions
          final actionId = response.actionId ?? '';
          if (actionId.startsWith('mark_paid_')) {
            final billIdStr = actionId.replaceFirst('mark_paid_', '');
            final billId = int.tryParse(billIdStr);
            if (billId != null) {
              await _handleMarkBillAsPaid(billId);
            }
          }
        } catch (_) {}
      },
    );

    // Request notification permission on Android 13+ (API 33+)
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();

    _initialized = true;

    // Schedule the weekly fuel price alert (Tuesday 06:05 PHT)
    // Fire-and-forget: runs after init so it doesn't block startup
    scheduleFuelPriceAlert();
  }

  /// Show a weekly spending summary notification
  static Future<void> showWeeklySummary() async {
    await init();
    if (kIsWeb) return;

    final now = DateTime.now();
    // Use a rolling 7-day window ending yesterday so the summary covers a
    // complete past week rather than the current (partial) week.
    final weekEnd = now.subtract(const Duration(days: 1));
    final weekStart = now.subtract(const Duration(days: 7));
    // Store the Sunday date as the key (not Monday) to match checkAndNotify
    final weekKey = DateFormat('yyyy-MM-dd').format(now);

    // Get this week's expenses
    final allExpenses = await DBService.getExpenses();
    final weekExpenses = allExpenses.where((e) {
      try {
        final d = DateTime.parse(e.date);
        return !d.isBefore(weekStart) && !d.isAfter(weekEnd);
      } catch (_) {
        return false;
      }
    }).toList();

    if (weekExpenses.isEmpty) return;

    final total = weekExpenses.fold<double>(0, (s, e) => s + e.amount);

    // Find top category
    final catTotals = <String, double>{};
    for (final e in weekExpenses) {
      catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
    }
    final topCat =
        catTotals.entries.reduce((a, b) => a.value > b.value ? a : b).key;

    const android = AndroidNotificationDetails(
      'weekly_summary',
      'Weekly Summary',
      channelDescription: 'Weekly spending summary',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );

    await _plugin.show(
      1,
      '💚 Peso' 's Weekly Recap',
      'You spent ₱${total.toStringAsFixed(0)} this week. $topCat ang pinaka! Kamusta? 😊',
      const NotificationDetails(android: android),
    );

    await DBService.setSetting('last_weekly_notif', weekKey);
  }

  /// Check if weekly notification should be shown (every Sunday)
  static Future<void> checkAndNotify() async {
    await init();
    if (kIsWeb) return;
    final now = DateTime.now();
    if (now.weekday != DateTime.sunday) return;

    final lastKey = await DBService.getSetting('last_weekly_notif');
    // Use the Sunday date itself as the key (not Monday)
    final thisWeekKey = DateFormat('yyyy-MM-dd').format(now);

    if (lastKey != thisWeekKey) {
      await showWeeklySummary();
      await checkWeeklyBehavioralSummary();
    }
  }

  /// Weekly AI Behavioral Summary — fires every Sunday with FHS component breakdown.
  /// "Your week in review: Savings Rate 38%, 2 days over budget, logged 5/7 days."
  static Future<void> checkWeeklyBehavioralSummary() async {
    await init();
    if (kIsWeb) return;
    try {
      final now = DateTime.now();
      // Rolling 7-day window (past 7 complete days, not the current calendar week)
      final weekStart = now.subtract(const Duration(days: 7));
      final weekEnd = now.subtract(const Duration(days: 1));
      final allExpenses = await DBService.getExpenses();
      final income = await DBService.getMonthlyIncome();

      // This week's expenses
      final weekExpenses = allExpenses.where((e) {
        try {
          final d = DateTime.parse(e.date);
          return !d.isBefore(weekStart) && !d.isAfter(weekEnd);
        } catch (_) {
          return false;
        }
      }).toList();

      if (weekExpenses.isEmpty) return;

      final totalSpent = weekExpenses.fold<double>(0, (s, e) => s + e.amount);
      final weeklyIncome = income / 4.33; // approximate weekly income
      final savingsRate = weeklyIncome > 0
          ? ((weeklyIncome - totalSpent) / weeklyIncome * 100).clamp(0.0, 100.0)
          : 0.0;

      // Count days over daily budget
      final dailyBudget = income > 0 ? income / 30 : 0.0;
      final dailySpend = <String, double>{};
      for (final e in weekExpenses) {
        dailySpend[e.date.substring(0, 10)] =
            (dailySpend[e.date.substring(0, 10)] ?? 0) + e.amount;
      }
      final overDays = dailyBudget > 0
          ? dailySpend.values.where((v) => v > dailyBudget).length
          : 0;

      // Logged days this week
      final loggedDays = dailySpend.length;
      final activeDays = now.weekday; // days elapsed this week

      // Build summary message
      final savingsStr = savingsRate >= 20
          ? "Savings Rate ${savingsRate.toStringAsFixed(0)}% ✓"
          : "Savings Rate ${savingsRate.toStringAsFixed(0)}% (target: 20%)";
      final overStr = overDays == 0
          ? "No days over budget ✓"
          : "$overDays day${overDays == 1 ? '' : 's'} over daily budget";
      final logStr = "Logged $loggedDays/$activeDays days";

      const android = AndroidNotificationDetails(
        'weekly_behavioral',
        'Weekly Behavioral Summary',
        channelDescription: 'Weekly AI behavioral insights',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );

      await _plugin.show(
        998,
        '💚 Peso: Your Week in Review',
        '$savingsStr · $overStr · $logStr',
        const NotificationDetails(android: android),
      );
    } catch (_) {}
  }

  /// Proactive anomaly detection — checks weekly for unusual spending spikes.
  /// "You spent ₱1,200 on Transport this week — that's 3x your usual ₱400."
  /// Runs locally, no AI call needed. Only fires once per week.
  static Future<void> checkAnomalyDetection() async {
    await init();
    if (kIsWeb) return;
    try {
      final now = DateTime.now();
      // Only run on Sunday (same day as weekly summary)
      if (now.weekday != DateTime.sunday) return;

      final lastKey = await DBService.getSetting('last_anomaly_check');
      // Use Sunday date as key (consistent with checkAndNotify)
      final thisWeekKey = DateFormat('yyyy-MM-dd').format(now);
      if (lastKey == thisWeekKey) return; // already ran this week
      await DBService.setSetting('last_anomaly_check', thisWeekKey);
      final weekStart = now.subtract(const Duration(days: 7));
      final allExpenses = await DBService.getExpenses();

      // This week's spending by category
      final thisWeekCats = <String, double>{};
      for (final e in allExpenses) {
        try {
          final d = DateTime.parse(e.date);
          if (!d.isBefore(weekStart)) {
            thisWeekCats[e.category] =
                (thisWeekCats[e.category] ?? 0) + e.amount;
          }
        } catch (_) {}
      }

      if (thisWeekCats.isEmpty) return;

      // Last 4 weeks average by category (excluding this week)
      final fourWeeksAgo = now.subtract(const Duration(days: 28));
      final historyCats = <String, List<double>>{};
      for (final e in allExpenses) {
        try {
          final d = DateTime.parse(e.date);
          if (d.isBefore(weekStart) && !d.isBefore(fourWeeksAgo)) {
            historyCats[e.category] = historyCats[e.category] ?? [];
            historyCats[e.category]!.add(e.amount);
          }
        } catch (_) {}
      }

      // Find anomalies: this week > 2.5x the weekly average
      for (final entry in thisWeekCats.entries) {
        final cat = entry.key;
        final thisWeek = entry.value;
        final history = historyCats[cat];
        if (history == null || history.isEmpty) continue;
        final weeklyAvg = history.fold<double>(0, (s, v) => s + v) / 4;
        if (weeklyAvg > 0 && thisWeek > weeklyAvg * 2.5) {
          const android = AndroidNotificationDetails(
            'anomaly_detection',
            'Spending Anomaly',
            channelDescription: 'Unusual spending pattern alerts',
            importance: Importance.high,
            priority: Priority.high,
          );
          await _plugin.show(
            ('anomaly_$cat').hashCode,
            '⚠️ Unusual spending: $cat',
            'You spent ₱${thisWeek.toStringAsFixed(0)} on $cat this week — '
                '${(thisWeek / weeklyAvg).toStringAsFixed(1)}x your usual ₱${weeklyAvg.toStringAsFixed(0)}',
            const NotificationDetails(android: android),
          );
          break; // only one anomaly alert per week
        }
      }
    } catch (_) {}
  }

  /// Show budget alert notification — with loss aversion framing linked to top savings goal.
  /// "₱800 over in Food = ₱800 less toward your New Laptop goal."
  static Future<void> showBudgetAlert(
      String category, double spent, double budget) async {
    await init();
    if (kIsWeb) return;
    const android = AndroidNotificationDetails(
      'budget_alerts',
      'Budget Alerts',
      channelDescription: 'Budget limit warnings',
      importance: Importance.high,
      priority: Priority.high,
    );

    final pct = (spent / budget * 100).toStringAsFixed(0);
    final over = spent - budget;

    // Loss aversion framing: link overspend to top savings goal
    String body;
    if (over > 0) {
      // Over budget — show goal impact
      final goals = await DBService.getGoals();
      final topGoal = goals.isEmpty
          ? null
          : goals.firstWhere(
              (g) => (g['current_amount'] as num) < (g['target_amount'] as num),
              orElse: () => goals.first,
            );
      if (topGoal != null) {
        final goalName = topGoal['name'] as String;
        body =
            '₱${over.toStringAsFixed(0)} over your $category budget = ₱${over.toStringAsFixed(0)} less toward "$goalName".';
      } else {
        body =
            'You\'ve used $pct% of your $category budget (₱${spent.toStringAsFixed(0)} / ₱${budget.toStringAsFixed(0)})';
      }
    } else {
      // Approaching limit (80%)
      body =
          'You\'ve used $pct% of your $category budget — ₱${(budget - spent).toStringAsFixed(0)} remaining.';
    }

    await _plugin.show(
      category.hashCode,
      over > 0 ? '⚠️ $category budget exceeded' : '💡 $category at $pct%',
      body,
      const NotificationDetails(android: android),
    );
  }

  /// Show daily spending limit alert
  static Future<void> showDailyLimitAlert(double spent, double limit) async {
    await init();
    if (kIsWeb) return;
    const android = AndroidNotificationDetails(
      'daily_limit',
      'Daily Limit',
      channelDescription: 'Daily spending limit alerts',
      importance: Importance.high,
      priority: Priority.high,
    );
    final isOver = spent >= limit;
    await _plugin.show(
      9999,
      isOver
          ? '🚨 Peso: Daily limit exceeded!'
          : '⚠️ Peso: Daily limit warning',
      isOver
          ? 'You\'ve spent ₱${spent.toStringAsFixed(0)} today — ₱${(spent - limit).toStringAsFixed(0)} over your ₱${limit.toStringAsFixed(0)} limit'
          : 'You\'ve used ${(spent / limit * 100).toStringAsFixed(0)}% of your ₱${limit.toStringAsFixed(0)} daily limit',
      const NotificationDetails(android: android),
    );
  }

  /// Period-aware spending limit alert — works for daily/weekly/monthly/yearly limits.
  /// Fires at 80% (warning) and 100%+ (over). Call this whenever a new expense is logged.
  static Future<void> checkSpendingLimitAlert({
    required double spent,
    required double limit,
    required String period,
  }) async {
    if (limit <= 0) return;
    final ratio = spent / limit;
    if (ratio < 0.8) return; // below warning threshold — nothing to do

    await init();
    if (kIsWeb) return;
    final isOver = ratio >= 1.0;
    final periodLabel = {
          'daily': 'daily',
          'weekly': 'weekly',
          'monthly': 'monthly',
          'yearly': 'yearly',
        }[period] ??
        'spending';

    final title = isOver
        ? '🚨 ${periodLabel[0].toUpperCase()}${periodLabel.substring(1)} limit exceeded'
        : '⚠️ ${periodLabel[0].toUpperCase()}${periodLabel.substring(1)} limit at ${(ratio * 100).toStringAsFixed(0)}%';

    final body = isOver
        ? 'You\'ve spent ₱${spent.toStringAsFixed(0)} — ₱${(spent - limit).toStringAsFixed(0)} over your ₱${limit.toStringAsFixed(0)} $periodLabel limit'
        : '₱${(limit - spent).toStringAsFixed(0)} left of your ₱${limit.toStringAsFixed(0)} $periodLabel budget';

    await _plugin.show(
      ('spending_limit_$period').hashCode,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'spending_limit',
          'Spending Limit',
          channelDescription: 'Period-based spending limit alerts',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }

  /// 3-tier escalating budget warning based on decay days.
  /// Day 1: Gentle nudge
  /// Day 2: Strong alert with spending comparison
  /// Day 3: Critical warning with projected overspend
  static Future<void> showDecayWarning({
    required int decayDays,
    required String category,
    required double spent,
    required double budget,
    double monthlyIncome = 0,
  }) async {
    if (decayDays <= 0) return;
    await init();
    if (kIsWeb) return;

    String title;
    String body;
    Importance importance;

    final over = spent - budget;
    final overStr = '₱${over.toStringAsFixed(0)}';
    final pct = (spent / budget * 100).toStringAsFixed(0);

    switch (decayDays) {
      case 1:
        title = '💡 Budget tip: $category';
        body =
            'You\'re $overStr over your $category budget ($pct%). Consider adjusting your spending today.';
        importance = Importance.defaultImportance;
        break;
      case 2:
        title = '⚠️ Budget warning: $category';
        body = 'You\'ve exceeded your $category budget for 2 days in a row. '
            'Spent: ₱${spent.toStringAsFixed(0)} vs limit ₱${budget.toStringAsFixed(0)}. '
            'Your Financial Health Score is being affected.';
        importance = Importance.high;
        break;
      default: // day 3+
        final projected = monthlyIncome > 0
            ? '₱${(over * 30 / DateTime.now().day).toStringAsFixed(0)} projected overspend this month'
            : 'Continued overspending will lower your score further';
        title = '🚨 Critical: $category budget exceeded 3+ days';
        body = 'Your $category spending is $overStr over budget. $projected. '
            'Financial Health Score penalty: −15 pts.';
        importance = Importance.max;
    }

    await _plugin.show(
      ('decay_$category').hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          'budget_decay',
          'Budget Decay Warnings',
          channelDescription: 'Escalating budget warning notifications',
          importance: importance,
          priority: decayDays >= 3 ? Priority.max : Priority.high,
        ),
      ),
    );
  }

  /// Check for overdue or due-today recurring transactions and notify
  static Future<List<Map<String, dynamic>>> checkRecurringDue() async {
    await init();
    if (kIsWeb) return [];
    final recurring = await DBService.getRecurring();
    final due = <Map<String, dynamic>>[];

    for (final r in recurring) {
      final nextDate = r['next_date'] as String? ?? '';
      if (nextDate.isEmpty) continue;
      try {
        final d = DateTime.parse(nextDate);
        final diff = d.difference(DateTime.now()).inDays;
        if (diff <= 0) {
          // Overdue or due today
          due.add(r);
          const android = AndroidNotificationDetails(
            'recurring_due',
            'Recurring Due',
            channelDescription: 'Recurring transaction reminders',
            importance: Importance.high,
            priority: Priority.high,
          );
          final label = diff == 0 ? 'due today' : 'overdue';
          await _plugin.show(
            r['id'].hashCode,
            '🔁 ${r['title']} $label',
            '₱${(r['amount'] as num).toStringAsFixed(0)} — tap to log it',
            const NotificationDetails(android: android),
          );
        } else if (diff <= 3) {
          // Due in 1–3 days — advance warning
          due.add(r);
          const android = AndroidNotificationDetails(
            'recurring_due',
            'Recurring Due',
            channelDescription: 'Recurring transaction reminders',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          );
          await _plugin.show(
            ('advance_${r['id']}').hashCode,
            '🔁 ${r['title']} due in $diff day${diff == 1 ? '' : 's'}',
            '₱${(r['amount'] as num).toStringAsFixed(0)} ${r['frequency']}',
            const NotificationDetails(android: android),
          );
        }
      } catch (_) {}
    }
    return due;
  }

  /// Check for upcoming or overdue debts and notify
  static Future<void> checkDebtsDue() async {
    await init();
    if (kIsWeb) return;
    final debts = await DBService.getDebts();

    for (final d in debts) {
      final dueDate = d['due_date'] as String?;
      if (dueDate == null || dueDate.isEmpty) continue;
      final remaining = (d['amount'] as num) - (d['paid_amount'] as num);
      if (remaining <= 0) continue; // already paid

      try {
        final due = DateTime.parse(dueDate);
        final diff = due.difference(DateTime.now()).inDays;
        final isOwe = d['type'] == 'owe';
        final person = d['person'] as String;
        final title = d['title'] as String;
        final amtStr = '₱${remaining.toStringAsFixed(0)}';

        if (diff < 0) {
          // Overdue
          await _plugin.show(
            ('debt_${d['id']}').hashCode,
            isOwe
                ? '⚠️ Overdue payment to $person'
                : '⚠️ $person hasn\'t paid you back',
            '$title — $amtStr overdue',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'debt_alerts',
                'Debt Alerts',
                channelDescription: 'Debt and lending reminders',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
          );
        } else if (diff == 0) {
          await _plugin.show(
            ('debt_${d['id']}').hashCode,
            isOwe
                ? '💳 Peso: Payment due today!'
                : '💰 Peso: Payment expected today',
            '$title — $amtStr to ${isOwe ? person : 'receive from $person'}',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'debt_alerts',
                'Debt Alerts',
                channelDescription: 'Debt and lending reminders',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
          );
        } else if (diff <= 7) {
          // Due within a week
          await _plugin.show(
            ('debt_${d['id']}').hashCode,
            isOwe
                ? '📅 Payment due in $diff day${diff == 1 ? '' : 's'}'
                : '📅 Expected payment in $diff day${diff == 1 ? '' : 's'}',
            '$title — $amtStr to ${isOwe ? person : 'receive from $person'}',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'debt_alerts',
                'Debt Alerts',
                channelDescription: 'Debt and lending reminders',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
            ),
          );
        }
      } catch (_) {}
    }
  }

  /// Check savings goals approaching deadline
  static Future<void> checkGoalDeadlines() async {
    await init();
    if (kIsWeb) return;
    final goals = await DBService.getGoals();

    for (final g in goals) {
      final deadline = g['deadline'] as String?;
      if (deadline == null || deadline.isEmpty) continue;
      final current = (g['current_amount'] as num).toDouble();
      final target = (g['target_amount'] as num).toDouble();
      if (current >= target) continue; // already reached

      try {
        final due = DateTime.parse(deadline);
        final diff = due.difference(DateTime.now()).inDays;
        final name = g['name'] as String;
        final remaining = target - current;

        if (diff < 0) {
          await _plugin.show(
            ('goal_${g['id']}').hashCode,
            '🎯 Goal deadline passed: $name',
            '₱${remaining.toStringAsFixed(0)} still needed',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'goal_alerts',
                'Goal Alerts',
                channelDescription: 'Savings goal reminders',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
            ),
          );
        } else if (diff <= 7) {
          await _plugin.show(
            ('goal_${g['id']}').hashCode,
            '🎯 Goal deadline in $diff day${diff == 1 ? '' : 's'}: $name',
            '₱${remaining.toStringAsFixed(0)} still needed to reach ₱${target.toStringAsFixed(0)}',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'goal_alerts',
                'Goal Alerts',
                channelDescription: 'Savings goal reminders',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
            ),
          );
        }
      } catch (_) {}
    }
  }

  /// Category velocity alert — fires monthly when a category grows faster than income.
  /// "Food spending up 25% month-over-month while income is flat — early warning."
  /// Runs once per month on app open.
  static Future<void> checkCategoryVelocity() async {
    await init();
    if (kIsWeb) return;
    try {
      final now = DateTime.now();
      final monthKey = DateFormat('yyyy-MM').format(now);
      final lastKey = await DBService.getSetting('last_velocity_check');
      if (lastKey == monthKey) return; // already ran this month
      await DBService.setSetting('last_velocity_check', monthKey);

      final allExpenses = await DBService.getExpenses();
      final income = await DBService.getMonthlyIncome();

      final thisMonthKey = DateFormat('yyyy-MM').format(now);
      final lastMonthKey =
          DateFormat('yyyy-MM').format(DateTime(now.year, now.month - 1));

      final thisCats = <String, double>{};
      final lastCats = <String, double>{};
      for (final e in allExpenses) {
        if (e.date.startsWith(thisMonthKey)) {
          thisCats[e.category] = (thisCats[e.category] ?? 0) + e.amount;
        } else if (e.date.startsWith(lastMonthKey)) {
          lastCats[e.category] = (lastCats[e.category] ?? 0) + e.amount;
        }
      }

      if (lastCats.isEmpty) return;

      // Guard: require at least 5 last-month expenses so a near-empty month
      // (e.g. user barely logged) doesn't produce a misleading 300%+ spike.
      final lastMonthCount =
          await DBService.getExpenseCountForMonth(lastMonthKey);
      if (lastMonthCount < 5) return;

      // Find categories growing >25% month-over-month
      for (final entry in thisCats.entries) {
        final cat = entry.key;
        final thisAmt = entry.value;
        final lastAmt = lastCats[cat] ?? 0;
        if (lastAmt < 100) continue; // ignore tiny categories
        final growth = lastAmt > 0 ? (thisAmt - lastAmt) / lastAmt : 0.0;
        if (growth >= 0.25) {
          final pct = (growth * 100).toStringAsFixed(0);
          final incomeNote = income > 0 ? ' while income is flat' : '';
          await _plugin.show(
            ('velocity_$cat').hashCode,
            '📈 $cat spending up $pct%',
            '$cat is ₱${(thisAmt - lastAmt).toStringAsFixed(0)} higher than last month$incomeNote. Consider reviewing.',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'velocity_alerts',
                'Spending Velocity',
                channelDescription: 'Category growth rate alerts',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
            ),
          );
          break; // one alert per month max
        }
      }
    } catch (_) {}
  }

  /// WN-2: Want/Need insight — fires when Want spending is unusually high this month.
  /// Only runs once per month.
  static Future<void> checkWantSpendingAlert() async {
    await init();
    if (kIsWeb) return;
    try {
      final now = DateTime.now();
      final monthKey = DateFormat('yyyy-MM').format(now);
      final lastKey = await DBService.getSetting('last_want_alert');
      if (lastKey == monthKey) return;

      final expenses = await DBService.getExpenses();
      final thisMonth =
          expenses.where((e) => e.date.startsWith(monthKey)).toList();
      if (thisMonth.isEmpty) return;

      final wantTotal = thisMonth
          .where((e) => e.isWant == true)
          .fold(0.0, (s, e) => s + e.amount);
      final total = thisMonth.fold(0.0, (s, e) => s + e.amount);
      if (total <= 0) return;

      final wantPct = wantTotal / total * 100;
      if (wantPct >= 40) {
        await DBService.setSetting('last_want_alert', monthKey);
        await _plugin.show(
          9998,
          '🛍️ High discretionary spending',
          '${wantPct.toStringAsFixed(0)}% of your spending this month is on Wants. Consider reviewing.',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'want_alerts',
              'Want Spending Alerts',
              channelDescription: 'Alerts when discretionary spending is high',
              importance: Importance.defaultImportance,
              priority: Priority.defaultPriority,
            ),
          ),
        );
      }
    } catch (_) {}
  }

  /// GM-6: Financial Health Level-Up notification.
  /// Fires when FHS crosses 60, 70, 80, or 90 for the first time.
  static Future<void> checkLevelUp(int newScore) async {
    await init();
    if (kIsWeb) return;
    final thresholds = [60, 70, 80, 90];
    for (final t in thresholds) {
      final key = 'level_up_$t';
      final already = await DBService.getSetting(key);
      if (already == null && newScore >= t) {
        await DBService.setSetting(key, 'true');
        final label = t >= 80 ? 'Good 🟢' : 'Fair 🟡';
        await _plugin.show(
          ('levelup_$t').hashCode,
          '🎉 Peso: Score Level Up!',
          'Your score reached $t/100 — $label! Keep it up.',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'level_up',
              'Level Up',
              channelDescription: 'Financial health milestone notifications',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
        break; // one notification per app open
      }
    }
  }

  /// Daily morning briefing — shows remaining budget and upcoming bills
  /// Call this on app open; only fires once per day between 6AM-10AM
  static Future<void> checkDailyBriefing() async {
    await init();
    if (kIsWeb) return;
    final now = DateTime.now();
    // Only show between 6AM and 10AM
    if (now.hour < 6 || now.hour >= 10) return;

    final todayKey = DateFormat('yyyy-MM-dd').format(now);
    final lastKey = await DBService.getSetting('last_daily_briefing');
    if (lastKey == todayKey) return; // already shown today

    // Mark as shown NOW — before any async work — so even if income = 0 or
    // notification fails, the key is written and we don't retry every open.
    await DBService.setSetting('last_daily_briefing', todayKey);

    try {
      final income = await DBService.getMonthlyIncome();
      // Skip the notification if no income is set, but the key is already
      // written above so we won't re-attempt today.
      if (income <= 0) return;

      final currentMonth = DateFormat('yyyy-MM').format(now);
      final expenses = await DBService.getExpenses(month: currentMonth);
      final spent = expenses.fold<double>(0, (s, e) => s + e.amount);
      final remaining = income - spent;

      final recurring = await DBService.getRecurring();
      final upcomingCount = recurring.where((r) {
        try {
          final d = DateTime.parse(r['next_date'] as String? ?? '');
          return d.difference(now).inDays <= 7 && d.difference(now).inDays >= 0;
        } catch (_) {
          return false;
        }
      }).length;

      final remainingStr = remaining >= 0
          ? '₱${remaining.toStringAsFixed(0)} remaining this month'
          : 'Over budget by ₱${(-remaining).toStringAsFixed(0)}';

      final billsStr = upcomingCount > 0
          ? ' · $upcomingCount bill${upcomingCount == 1 ? '' : 's'} due this week'
          : '';

      const android = AndroidNotificationDetails(
        'daily_briefing',
        'Daily Briefing',
        channelDescription: 'Morning financial summary',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );

      await _plugin.show(
        999,
        '☀️ Magandang umaga! Peso here 👋',
        '$remainingStr$billsStr',
        const NotificationDetails(android: android),
      );
    } catch (_) {}
  }

  /// Schedule 3 timezone-aware bill reminder notifications:
  ///   - 3 days before dueDate at 09:00 AM local time  (id: billId * 10 + 0)
  ///   - 1 day before dueDate at 06:00 PM local time   (id: billId * 10 + 1)
  ///   - On dueDate at 08:00 AM local time              (id: billId * 10 + 2)
  /// Each notification includes a 'Mark as Paid' quick action.
  static Future<void> scheduleBillReminder(
    int billId,
    String billTitle,
    double amount,
    DateTime dueDate,
  ) async {
    await init();
    if (kIsWeb) return;

    final location = tz.local;
    final now = tz.TZDateTime.now(location);

    final threeDaysBefore = dueDate.subtract(const Duration(days: 3));
    final oneDayBefore = dueDate.subtract(const Duration(days: 1));

    final markPaidAction = AndroidNotificationAction(
      'mark_paid_$billId',
      'Mark as Paid',
      showsUserInterface: true,
    );

    // ── 3 days before at 09:00 AM ──────────────────────────────────────────
    final schedule0 = tz.TZDateTime(
      location,
      threeDaysBefore.year,
      threeDaysBefore.month,
      threeDaysBefore.day,
      9, // 09:00 AM
    );
    if (schedule0.isAfter(now)) {
      await _plugin.zonedSchedule(
        billId * 10 + 0,
        '📅 Bill due in 3 days: $billTitle',
        '₱${amount.toStringAsFixed(0)} — Plan ahead',
        schedule0,
        NotificationDetails(
          android: AndroidNotificationDetails(
            'bill_reminders',
            'Bill Reminders',
            channelDescription: 'Bill payment reminders',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            actions: [markPaidAction],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'bill_id:$billId',
      );
    }

    // ── 1 day before at 06:00 PM ───────────────────────────────────────────
    final schedule1 = tz.TZDateTime(
      location,
      oneDayBefore.year,
      oneDayBefore.month,
      oneDayBefore.day,
      18, // 06:00 PM
    );
    if (schedule1.isAfter(now)) {
      await _plugin.zonedSchedule(
        billId * 10 + 1,
        '⚠️ Bill due tomorrow: $billTitle',
        '₱${amount.toStringAsFixed(0)} — Don\'t forget!',
        schedule1,
        NotificationDetails(
          android: AndroidNotificationDetails(
            'bill_reminders',
            'Bill Reminders',
            channelDescription: 'Bill payment reminders',
            importance: Importance.high,
            priority: Priority.high,
            actions: [markPaidAction],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'bill_id:$billId',
      );
    }

    // ── On due date at 08:00 AM ────────────────────────────────────────────
    final schedule2 = tz.TZDateTime(
      location,
      dueDate.year,
      dueDate.month,
      dueDate.day,
      8, // 08:00 AM
    );
    if (schedule2.isAfter(now)) {
      await _plugin.zonedSchedule(
        billId * 10 + 2,
        '🚨 Bill due today: $billTitle',
        '₱${amount.toStringAsFixed(0)} — Pay now to avoid late fees',
        schedule2,
        NotificationDetails(
          android: AndroidNotificationDetails(
            'bill_reminders',
            'Bill Reminders',
            channelDescription: 'Bill payment reminders',
            importance: Importance.max,
            priority: Priority.max,
            actions: [markPaidAction],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'bill_id:$billId',
      );
    }
  }

  /// Check and schedule bill reminders for recurring entries whose next_date
  /// falls within the next 7 days. Guarded by SharedPreferences key
  /// 'bill_reminder_last_check' — runs at most once per calendar day.
  static Future<void> checkAndScheduleBillReminders() async {
    await init();
    if (kIsWeb) return;

    final prefs = await SharedPreferences.getInstance();
    final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
    if (prefs.getString('bill_reminder_last_check') == todayKey) return;
    await prefs.setString('bill_reminder_last_check', todayKey);

    try {
      final now = DateTime.now();
      final windowEnd = now.add(const Duration(days: 7));
      final recurring = await DBService.getRecurring();

      for (final r in recurring) {
        final nextDateStr = r['next_date'] as String?;
        if (nextDateStr == null || nextDateStr.isEmpty) continue;
        try {
          final nextDate = DateTime.parse(nextDateStr);
          if (!nextDate.isBefore(now) && !nextDate.isAfter(windowEnd)) {
            await scheduleBillReminder(
              r['id'] as int,
              r['title'] as String,
              (r['amount'] as num).toDouble(),
              nextDate,
            );
          }
        } catch (_) {
          continue;
        }
      }
    } catch (_) {}
  }

  /// Handle "Mark as Paid" action from notification
  static Future<void> _handleMarkBillAsPaid(int billId) async {
    try {
      // Get the bill details
      final recurring = await DBService.getRecurring();
      final bill = recurring.firstWhere(
        (r) => r['id'] == billId,
        orElse: () => <String, dynamic>{},
      );

      if (bill.isEmpty) return;

      final amount = (bill['amount'] as num).toDouble();
      final category = bill['category'] as String? ?? 'Bills';
      final title = bill['title'] as String;
      final frequency = bill['frequency'] as String? ?? 'monthly';

      // Create expense record for the bill amount
      await DBService.insertExpense({
        'item_name': title,
        'amount': amount,
        'category': category,
        'date': DateTime.now().toIso8601String(),
        'is_want': 0,
        'notes': 'Auto-logged from bill reminder',
      });

      // Advance next_date by frequency
      final nextDateStr = bill['next_date'] as String?;
      if (nextDateStr != null && nextDateStr.isNotEmpty) {
        final currentDate = DateTime.parse(nextDateStr);
        DateTime newNextDate;

        switch (frequency) {
          case 'daily':
            newNextDate = currentDate.add(const Duration(days: 1));
            break;
          case 'weekly':
            newNextDate = currentDate.add(const Duration(days: 7));
            break;
          case 'yearly':
            newNextDate = DateTime(
              currentDate.year + 1,
              currentDate.month,
              currentDate.day,
            );
            break;
          case 'monthly':
          default:
            newNextDate = DateTime(
              currentDate.year,
              currentDate.month + 1,
              currentDate.day,
            );
            break;
        }

        // Update the recurring bill's next_date
        await DBService.updateRecurring({
          'id': billId,
          'next_date': newNextDate.toIso8601String().substring(0, 10),
        });

        // Reschedule reminders for the new date
        await cancelBillReminders(billId);
        await scheduleBillReminder(
          billId,
          title,
          amount,
          newNextDate,
        );
      }

      // Show confirmation notification
      await _plugin.show(
        ('bill_paid_confirm_$billId').hashCode,
        '✅ Bill marked as paid',
        '$title — ₱${amount.toStringAsFixed(0)} logged',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'bill_confirmations',
            'Bill Confirmations',
            channelDescription: 'Bill payment confirmations',
            importance: Importance.low,
            priority: Priority.low,
          ),
        ),
      );
    } catch (_) {}
  }

  /// Cancel all scheduled reminders for a specific bill
  static Future<void> cancelBillReminders(int billId) async {
    await init();
    if (kIsWeb) return;
    await _plugin.cancel(billId * 10 + 0);
    await _plugin.cancel(billId * 10 + 1);
    await _plugin.cancel(billId * 10 + 2);
  }

  /// G-2: Show a monthly reminder to contribute to a savings goal (immediate).
  static Future<void> showGoalMonthlyReminder({
    required int goalId,
    required String goalName,
    required double monthlyTarget,
  }) async {
    await init();
    if (kIsWeb) return;
    final fmt = NumberFormat('#,##0.00');
    await _plugin.show(
      ('goal_remind_$goalId').hashCode,
      '💰 Goal reminder: $goalName',
      'Monthly contribution target: ₱${fmt.format(monthlyTarget)}',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'goal_reminders',
          'Goal Reminders',
          channelDescription: 'Monthly savings goal contribution reminders',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
    );
  }

  /// G-3: Schedule a goal contribution reminder for the 5th of the current month
  /// at 09:00 AM. If the 5th has already passed, fires immediately instead.
  /// [shortfall] is the amount still needed to meet the monthly target.
  static Future<void> scheduleGoalReminder({
    required int goalId,
    required String goalName,
    required double shortfall,
  }) async {
    await init();
    if (kIsWeb) return;
    final fmt = NumberFormat('#,##0.00');
    final notifId = ('goal_sched_$goalId').hashCode;
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'goal_reminders',
        'Goal Reminders',
        channelDescription: 'Monthly savings goal contribution reminders',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );
    final title = '💰 Goal reminder: $goalName';
    final body = 'Still ₱${fmt.format(shortfall)} to go this month';

    final location = tz.local;
    final now = tz.TZDateTime.now(location);
    final fifth = tz.TZDateTime(location, now.year, now.month, 5, 9, 0);

    if (fifth.isAfter(now)) {
      await _plugin.zonedSchedule(
        notifId,
        title,
        body,
        fifth,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'goal_id:$goalId',
      );
    } else {
      // Already past the 5th — fire immediately so the user sees the reminder.
      await _plugin.show(notifId, title, body, details);
    }
  }

  /// P-2: Show a price spike notification when a product's price rises above threshold.
  static Future<void> showPriceSpikeAlert({
    required String itemName,
    required double oldPrice,
    required double newPrice,
    required double pctIncrease,
  }) async {
    await init();
    if (kIsWeb) return;
    final fmt = NumberFormat('#,##0.00');
    await _plugin.show(
      ('price_spike_$itemName').hashCode,
      '📈 Price spike: $itemName',
      '₱${fmt.format(newPrice)} (+${pctIncrease.toStringAsFixed(0)}%) vs last ₱${fmt.format(oldPrice)}',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'price_spikes',
          'Price Spikes',
          channelDescription: 'Alerts when item prices rise significantly',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }

  // ── FIX B: Fuel price weekly push notification ────────────────────────────

  /// Schedule a weekly fuel price alert every Tuesday at 06:05 Asia/Manila.
  /// ID: 3001. Channel: fuel_price_alerts.
  /// Gate: fuel_alerts_enabled setting (default: true).
  static Future<void> scheduleFuelPriceAlert() async {
    await init();
    if (kIsWeb) return;
    try {
      final enabled =
          (await DBService.getSetting('fuel_alerts_enabled')) != 'false';
      if (!enabled) return;

      final location = tz.getLocation('Asia/Manila');
      final now = tz.TZDateTime.now(location);

      // Find next Tuesday 06:05
      tz.TZDateTime nextTuesday =
          tz.TZDateTime(location, now.year, now.month, now.day, 6, 5);
      // Advance to Tuesday (weekday 2 in Dart)
      int daysUntilTuesday = (DateTime.tuesday - now.weekday + 7) % 7;
      if (daysUntilTuesday == 0 && now.isAfter(nextTuesday)) {
        daysUntilTuesday = 7;
      }
      nextTuesday = nextTuesday.add(Duration(days: daysUntilTuesday));

      await _plugin.zonedSchedule(
        3001,
        '⛽ Weekly Fuel Price Update',
        'DOE reference: RON 91 ₱62–68/L · Diesel ₱59–65/L · Kerosene ₱62–68/L. Verify at the pump.',
        nextTuesday,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'fuel_price_alerts',
            'Fuel Price Updates',
            channelDescription: 'Weekly DOE reference price updates',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: 'fuel_price_weekly',
      );
    } catch (_) {}
  }

  // ── FIX C: Installment/BNPL payment due reminders ─────────────────────────

  /// Check installment_schedule rows due within 3 days or today.
  /// Channel: installment_reminders. IDs: hashCode of 'inst_3d_$id' / 'inst_due_$id'.
  static Future<void> checkInstallmentsDue() async {
    await init();
    if (kIsWeb) return;
    try {
      final todayKey = DateTime.now().toIso8601String().substring(0, 10);
      final lastKey =
          await DBService.getSetting('installment_reminder_last_check');
      if (lastKey == todayKey) return;
      await DBService.setSetting('installment_reminder_last_check', todayKey);

      final db = await DBService.getDB();
      final now = DateTime.now();
      final in3Days = now.add(const Duration(days: 3));
      final in3DaysStr = in3Days.toIso8601String().substring(0, 10);

      // Get pending schedule rows due within 3 days
      final rows = await db.rawQuery('''
        SELECT s.*, p.title, p.provider, p.months_paid, p.months_total
        FROM installment_schedule s
        JOIN installment_plans p ON s.plan_id = p.id
        WHERE s.status = 'pending'
          AND s.due_date <= ?
          AND s.due_date >= ?
        ORDER BY s.due_date ASC
      ''', [in3DaysStr, todayKey]);

      for (final row in rows) {
        final scheduleId = row['id'] as int;
        final dueDateStr = row['due_date'] as String;
        final amountDue = (row['amount_due'] as num).toDouble();
        final title = row['title'] as String? ?? 'Payment Plan';
        final provider = row['provider'] as String?;
        final planLabel = provider != null ? '$title ($provider)' : title;

        final dueDate = DateTime.parse(dueDateStr);
        final diff =
            dueDate.difference(DateTime(now.year, now.month, now.day)).inDays;

        if (diff <= 0) {
          // Due today or overdue
          await _plugin.show(
            ('inst_due_$scheduleId').hashCode,
            '🚨 $planLabel payment due today!',
            '₱${amountDue.toStringAsFixed(0)} — pay now to avoid late fees',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'installment_reminders',
                'Installment Reminders',
                channelDescription: 'BNPL and installment plan due dates',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
          );
        } else if (diff <= 3) {
          // Due in 1–3 days
          await _plugin.show(
            ('inst_3d_$scheduleId').hashCode,
            '📅 $planLabel due in $diff day${diff == 1 ? '' : 's'}',
            '₱${amountDue.toStringAsFixed(0)} due on $dueDateStr. Plan: ${provider ?? title}',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'installment_reminders',
                'Installment Reminders',
                channelDescription: 'BNPL and installment plan due dates',
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
            ),
          );
        }
      }
    } catch (_) {}
  }

  /// Cancel both installment due notification IDs for a schedule row.
  static Future<void> cancelInstallmentReminders(int scheduleId) async {
    await init();
    if (kIsWeb) return;
    await _plugin.cancel(('inst_3d_$scheduleId').hashCode);
    await _plugin.cancel(('inst_due_$scheduleId').hashCode);
  }

  // ── FIX D: Paluwagan reminders ─────────────────────────────────────────────

  /// Check paluwagan groups for contribution due tomorrow and payout notifications.
  /// Channel: paluwagan_reminders. IDs: hashCode of 'pal_contrib_$id' / 'pal_payout_$id'.
  static Future<void> checkPalawaganReminders() async {
    await init();
    if (kIsWeb) return;
    try {
      final todayKey = DateTime.now().toIso8601String().substring(0, 10);
      final lastKey =
          await DBService.getSetting('paluwagan_reminder_last_check');
      if (lastKey == todayKey) return;
      await DBService.setSetting('paluwagan_reminder_last_check', todayKey);

      final groups = await DBService.getPalawaganGroups();
      final now = DateTime.now();
      final tomorrow = DateTime(now.year, now.month, now.day + 1)
          .toIso8601String()
          .substring(0, 10);

      for (final g in groups) {
        final id = g['id'] as int;
        final name = g['name'] as String;
        final amount = (g['contribution_amount'] as num).toDouble();
        final currentRound = g['current_round'] as int? ?? 1;
        final payoutRound = g['payout_round'] as int? ?? 0;
        final nextContrib = g['next_contribution_date'] as String?;

        // Contribution reminder: 1 day before next_contribution_date
        if (nextContrib != null && nextContrib == tomorrow) {
          await _plugin.show(
            ('pal_contrib_$id').hashCode,
            '🤝 $name — contribution due tomorrow',
            '₱${amount.toStringAsFixed(0)} — your round contribution is due. Prepare your payment!',
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'paluwagan_reminders',
                'Paluwagan Reminders',
                channelDescription:
                    'Rotating savings contribution and payout alerts',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
          );
        }

        // Payout notification: when current_round matches payout_round
        if (payoutRound > 0 && currentRound == payoutRound) {
          final payoutKey = 'pal_payout_fired_${id}_$currentRound';
          final alreadyFired = await DBService.getSetting(payoutKey);
          if (alreadyFired == null) {
            await DBService.setSetting(payoutKey, 'true');
            await _plugin.show(
              ('pal_payout_$id').hashCode,
              '🎉 It\'s your Paluwagan payout!',
              '$name — Round $currentRound. You receive the pot this round! 🥳',
              const NotificationDetails(
                android: AndroidNotificationDetails(
                  'paluwagan_reminders',
                  'Paluwagan Reminders',
                  channelDescription:
                      'Rotating savings contribution and payout alerts',
                  importance: Importance.high,
                  priority: Priority.high,
                ),
              ),
            );
          }
        }
      }
    } catch (_) {}
  }

  // ── FIX E: Government contribution push notifications ──────────────────────

  /// Fire within 7 days of month end if no SSS/PhilHealth/Pag-IBIG expense logged
  /// this month yet. Fixed IDs: 3010/3011/3012. Channel: gov_contributions.
  /// Gate: gov_contribution_alerts_enabled (default: true). Once per day.
  static Future<void> checkGovContributionsDue() async {
    await init();
    if (kIsWeb) return;
    try {
      final enabled =
          (await DBService.getSetting('gov_contribution_alerts_enabled')) !=
              'false';
      if (!enabled) return;

      final todayKey = DateTime.now().toIso8601String().substring(0, 10);
      final lastKey = await DBService.getSetting('gov_contribution_last_check');
      if (lastKey == todayKey) return;
      await DBService.setSetting('gov_contribution_last_check', todayKey);

      final now = DateTime.now();
      final lastDayOfMonth = DateTime(now.year, now.month + 1, 0).day;
      final daysToMonthEnd = lastDayOfMonth - now.day;
      if (daysToMonthEnd > 7) return; // too early in month

      final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final db = await DBService.getDB();

      final agencies = [
        {
          'name': 'SSS',
          'id': 3010,
          'copy':
              'SSS monthly contribution deadline approaching. Tap to log your payment.'
        },
        {
          'name': 'PhilHealth',
          'id': 3011,
          'copy':
              'PhilHealth monthly contribution deadline approaching. Tap to log your payment.'
        },
        {
          'name': 'Pag-IBIG',
          'id': 3012,
          'copy':
              'Pag-IBIG monthly contribution deadline approaching. Tap to log your payment.'
        },
      ];

      for (final agency in agencies) {
        final agencyName = agency['name'] as String;
        final notifId = agency['id'] as int;
        final copy = agency['copy'] as String;

        // Check if contribution logged this month
        final rows = await db.rawQuery('''
          SELECT COUNT(*) as c FROM expenses
          WHERE category = ? AND strftime('%Y-%m', date) = ?
        ''', [agencyName, monthKey]);
        final count = (rows.first['c'] as int? ?? 0);
        if (count > 0) continue; // already logged — skip

        await _plugin.show(
          notifId,
          '📋 $agencyName contribution due this month',
          copy,
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'gov_contributions',
              'Gov Contribution Reminders',
              channelDescription:
                  'SSS / PhilHealth / Pag-IBIG due date reminders',
              importance: Importance.defaultImportance,
              priority: Priority.defaultPriority,
            ),
          ),
        );
      }
    } catch (_) {}
  }

  // ── FIX H: Net worth milestone notifications ───────────────────────────────

  /// Check net worth milestones ₱50k, ₱100k, ₱250k, ₱500k, ₱1M.
  /// Fire once per milestone. Channel: net_worth_milestones. IDs: hashCode.
  static Future<void> checkNetWorthMilestone(double netWorth) async {
    await init();
    if (kIsWeb) return;
    try {
      const milestones = [50000, 100000, 250000, 500000, 1000000];
      for (final amount in milestones) {
        if (netWorth < amount) continue;
        final key = 'nw_milestone_$amount';
        final alreadyFired = await DBService.getSetting(key);
        if (alreadyFired == 'true') continue;
        await DBService.setSetting(key, 'true');
        final fmt = amount >= 1000000
            ? '₱${(amount / 1000000).toStringAsFixed(1)}M'
            : '₱${(amount / 1000).toStringAsFixed(0)}k';
        await _plugin.show(
          ('nw_milestone_$amount').hashCode,
          '🏆 Net Worth Milestone!',
          'Your net worth just crossed $fmt! You\'ve built real wealth. 🎉',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'net_worth_milestones',
              'Net Worth Milestones',
              channelDescription: 'Round-number wealth milestone celebrations',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
        break; // one milestone per check
      }
    } catch (_) {}
  }

  // ── FIX I: Missed recurring payment reminder ──────────────────────────────

  /// For each recurring expense where next_date was 1–3 days ago and no matching
  /// expense logged within 2 days of that date. Channel: recurring_due.
  static Future<void> checkMissedRecurring() async {
    await init();
    if (kIsWeb) return;
    try {
      final todayKey = DateTime.now().toIso8601String().substring(0, 10);
      final lastKey = await DBService.getSetting('missed_recurring_last_check');
      if (lastKey == todayKey) return;
      await DBService.setSetting('missed_recurring_last_check', todayKey);

      final recurring = await DBService.getRecurring();
      final allExpenses = await DBService.getExpenses();
      final now = DateTime.now();

      for (final r in recurring) {
        if ((r['is_expense'] as int? ?? 1) != 1) continue;
        final nextDateStr = r['next_date'] as String?;
        if (nextDateStr == null || nextDateStr.isEmpty) continue;

        try {
          final nextDate = DateTime.parse(nextDateStr);
          final daysLate = DateTime(now.year, now.month, now.day)
              .difference(DateTime(nextDate.year, nextDate.month, nextDate.day))
              .inDays;
          if (daysLate < 1 || daysLate > 3) continue;

          final dateKey = nextDateStr.substring(0, 10);
          final gateKey = 'missed_check_${r['id']}_$dateKey';
          final alreadyFired = await DBService.getSetting(gateKey);
          if (alreadyFired != null) continue;

          final title = (r['title'] as String).toLowerCase();
          final category = r['category'] as String;
          final windowStart = nextDate.subtract(const Duration(days: 2));
          final windowEnd = nextDate.add(const Duration(days: 2));

          final matched = allExpenses.any((e) {
            try {
              final d = DateTime.parse(e.date);
              if (d.isBefore(windowStart) || d.isAfter(windowEnd)) return false;
              return e.itemName.toLowerCase().contains(title) &&
                  (e.category == category);
            } catch (_) {
              return false;
            }
          });

          if (!matched) {
            await DBService.setSetting(gateKey, 'true');
            final amount = (r['amount'] as num).toDouble();
            await _plugin.show(
              ('missed_${r['id']}_$dateKey').hashCode,
              '🔁 Did you pay ${r['title']}?',
              '${r['title']} was due $daysLate day${daysLate == 1 ? '' : 's'} ago (₱${amount.toStringAsFixed(0)}). Log it if you\'ve paid, or update the due date.',
              const NotificationDetails(
                android: AndroidNotificationDetails(
                  'recurring_due',
                  'Recurring Due',
                  channelDescription: 'Recurring transaction reminders',
                  importance: Importance.defaultImportance,
                  priority: Priority.defaultPriority,
                ),
              ),
            );
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  // ── FIX F: Exchange rate movement alert ───────────────────────────────────

  /// Weekly comparison of PHP vs USD (and SAR, AED if cached).
  /// Fires when rate changed ≥threshold% vs previous week.
  /// Channel: exchange_rate_alerts. ID: hashCode of 'fx_alert_$code'.
  /// Gate: show_exchange_rate_alerts (default: true). Once per ISO week.
  static Future<void> checkExchangeRateAlert() async {
    await init();
    if (kIsWeb) return;
    try {
      final enabled =
          (await DBService.getSetting('show_exchange_rate_alerts')) != 'false';
      if (!enabled) return;

      final now = DateTime.now();
      // ISO week key — use thursday.year so late-Dec dates that belong to
      // next year's ISO W1 are keyed to next year, not the current year.
      final _thursday = now.add(Duration(days: 4 - now.weekday));
      final weekKey =
          '${_thursday.year}-W${_isoWeek(now).toString().padLeft(2, '0')}';
      final lastKey = await DBService.getSetting('exchange_rate_alert_week');
      if (lastKey == weekKey) return;
      await DBService.setSetting('exchange_rate_alert_week', weekKey);

      final thresholdStr =
          await DBService.getSetting('exchange_rate_alert_threshold') ?? '2.0';
      final threshold = double.tryParse(thresholdStr) ?? 2.0;

      // Watch currencies: USD always; SAR and AED if cached
      final watchCodes = ['USD'];
      final sarRate = await DBService.getSetting('exchange_rate_SAR');
      if (sarRate != null) watchCodes.add('SAR');
      final aedRate = await DBService.getSetting('exchange_rate_AED');
      if (aedRate != null) watchCodes.add('AED');

      for (final code in watchCodes) {
        final currentRateStr =
            await DBService.getSetting('exchange_rate_$code');
        if (currentRateStr == null) continue;
        final currentRate = double.tryParse(currentRateStr);
        if (currentRate == null || currentRate <= 0) continue;

        final prevRateStr =
            await DBService.getSetting('exchange_rate_prev_$code');
        // Store current as prev for next week's comparison
        await DBService.setSetting('exchange_rate_prev_$code', currentRateStr);

        if (prevRateStr == null) continue;
        final prevRate = double.tryParse(prevRateStr);
        if (prevRate == null || prevRate <= 0) continue;

        final changePct = ((currentRate - prevRate) / prevRate) * 100;
        if (changePct.abs() < threshold) continue;

        // exchange_rate_$code is USD-per-PHP (PHP is base currency).
        // A rising value means PHP buys more USD → PHP strengthened.
        final direction = changePct > 0 ? 'strengthened' : 'weakened';
        final sign = changePct > 0 ? '+' : '';
        await _plugin.show(
          ('fx_alert_$code').hashCode,
          '💱 PHP $direction vs $code this week',
          'PHP/$code moved from ${prevRate.toStringAsFixed(2)} to ${currentRate.toStringAsFixed(2)} ($sign${changePct.toStringAsFixed(1)}%). Consider timing your remittance.',
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'exchange_rate_alerts',
              'Exchange Rate Alerts',
              channelDescription: 'PHP movement vs foreign currencies',
              importance: Importance.defaultImportance,
              priority: Priority.defaultPriority,
            ),
          ),
        );
        break; // one FX alert per week max
      }
    } catch (_) {}
  }

  static int _isoWeek(DateTime date) {
    final thursday = date.add(Duration(days: 4 - date.weekday));
    final firstThursday = DateTime(thursday.year, 1, 4);
    final firstMonday =
        firstThursday.subtract(Duration(days: firstThursday.weekday - 1));
    return (thursday.difference(firstMonday).inDays) ~/ 7 + 1;
  }
}
