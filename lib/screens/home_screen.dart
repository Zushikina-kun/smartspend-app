import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:intl/intl.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_service.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:async';
import 'dart:io';
import '../models/expense.dart';
import '../models/budget.dart';
import '../services/db_service.dart';
import '../services/budget_period_util.dart';
import '../services/insight_service.dart';
import '../services/score_service.dart';
import '../services/currency_service.dart';
import '../services/event_bus.dart';
import '../services/notification_service.dart';
import '../services/ai_chat_service.dart';
import '../services/behavioral_feedback_service.dart';
import '../services/category_service.dart';
import '../services/price_intelligence_service.dart';
import '../services/tax_reminder_service.dart';
import '../services/recurring_status.dart';
import '../widgets/expense_tile.dart';
import '../widgets/feature_tour.dart';
import '../widgets/info_button.dart';
import '../widgets/peso_mascot.dart';
import '../l10n/app_localizations.dart';
import 'edit_expense_screen.dart';
import 'analytics_screen.dart';
import 'forecast_screen.dart';
import 'ai_screen.dart';
import 'profile_screen.dart';
import 'budget_screen.dart';
import 'transactions_screen.dart';
import 'recurring_screen.dart';
import 'savings_goals_screen.dart';
import 'income_screen.dart';
import 'debt_screen.dart';
import 'currency_screen.dart';
import 'login_screen.dart';
import 'bill_calendar_screen.dart';
import 'manage_categories_screen.dart';
import 'manage_rules_screen.dart';
import 'whats_new_screen.dart';
import 'quick_tips_screen.dart';
import 'achievements_screen.dart';
import 'bank_import_screen.dart';
import 'insurance_screen.dart';
import 'bank_comparison_screen.dart';
import 'merchant_merge_screen.dart';
import 'log_due_bills_screen.dart';
import 'paluwagan_screen.dart';
import 'pca_calculator_screen.dart';
import 'investment_screen.dart';
import 'glossary_screen.dart';
import 'add_expense_screen.dart';
import 'batch_manual_entry_screen.dart';
import 'batch_image_import_screen.dart';
import 'smart_camera_screen.dart';
import 'chat_history_screen.dart';
import 'data_quality_screen.dart';
import 'price_intelligence_screen.dart';
import 'help_screen.dart';
import 'debt_payoff_screen.dart';
import 'debt_calculator_screen.dart';
import 'gov_contributions_screen.dart';
import 'egov/sss_screen.dart';
import 'egov/pagibig_screen.dart';
import 'egov/lto_screen.dart';
import 'tax_screen.dart';
import 'ofw/remittance_screen.dart';
import 'ofw/balikbayan_tracker_screen.dart';
import 'net_worth_screen.dart';
import '../services/startup_alerts_service.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_voice_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_activity_log.dart';
import '../services/update_service.dart';
import '../services/streak_service.dart';
import 'challenges_screen.dart';
import 'package:url_launcher/url_launcher.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;
  int _prevIndex = 0; // tracks previous tab to detect AI tab activation
  late final List<Widget> _screens;
  bool _showTour = false;
  bool _isOffline = false;
  Timer? _connectivityTimer;
  bool _pesoNavBubbleActive =
      false; // tracks if a Peso bubble is currently showing

  // U1: AI quick-input bar
  final TextEditingController _quickInputController = TextEditingController();
  bool _quickInputLoading = false;

  @override
  void initState() {
    super.initState();
    PesoActivityLog.log(
        'cold_start hour:${DateTime.now().hour} dow:${DateTime.now().weekday}');
    _screens = [
      Dashboard(onNavigate: (i) => setState(() => _index = i)),
      const AnalyticsScreen(),
      const AIScreen(),
      const ProfileScreen(),
    ];
    _checkTour();
    _startConnectivityCheck();
    _checkStartupAlerts();
    _checkDailyPesoNudge();
    _checkNoSpendDay();
    _checkBudgetPesoReaction();
    _checkUnfinishedTasks();
    _checkFhsTierChange();
    _checkStreakMilestone();
    _checkNotificationTap();
    _checkBillReminders();
    _checkReturnVisit();
    _checkPesoNeglect();
    _showPesoNavTip();
    // Check local mode on first render
    AuthService.isLocalMode().then((v) {
      if (mounted) setState(() => _isLocalMode = v);
    });
  }

  @override
  void dispose() {
    _connectivityTimer?.cancel();
    _quickInputController.dispose();
    super.dispose();
  }

  void _startConnectivityCheck() {
    _checkConnectivity();
    _connectivityTimer = Timer.periodic(
        const Duration(seconds: 10), (_) => _checkConnectivity());
  }

  Future<void> _checkConnectivity() async {
    try {
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 3));
      final online = result.isNotEmpty && result[0].rawAddress.isNotEmpty;
      if (mounted && online != !_isOffline) {
        setState(() => _isOffline = !online);
      }
    } catch (_) {
      if (mounted && !_isOffline) setState(() => _isOffline = true);
    }
  }

  Future<void> _checkTour() async {
    final should = await FeatureTour.shouldShow();
    if (should && mounted) setState(() => _showTour = true);
    // UX-5: Show What's New screen once after update
    if (!should) {
      final shouldShowNew = await WhatsNewScreen.shouldShow();
      if (shouldShowNew && mounted) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          Navigator.push(context,
              MaterialPageRoute(builder: (_) => const WhatsNewScreen()));
        }
      }
      // Show Quick Tips once on very first launch
      final shouldShowTips = await QuickTipsScreen.shouldShow();
      if (shouldShowTips && mounted) {
        await Future.delayed(const Duration(milliseconds: 800));
        if (mounted) {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => const QuickTipsScreen(),
          );
        }
      }
    }
  }

  bool get _isDemoMode => FirebaseAuth.instance.currentUser == null;

  // Whether user is in local mode (their own data, no Firebase)
  bool _isLocalMode = false;

  Future<void> _checkDailyPesoNudge() async {
    // Only show after 2 PM
    if (DateTime.now().hour < 14) return;

    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();

    // Check if already dismissed today
    final dismissed = prefs.getString('peso_no_log_nudge') == today;
    if (dismissed) return;

    // Check if user has any expenses today
    try {
      final expenses = await DBService.getExpenses();
      final todayExpenses =
          expenses.where((e) => e.date.startsWith(today)).toList();
      if (todayExpenses.isNotEmpty) return; // already logged today — no nudge
    } catch (_) {
      return;
    }

    // Show the nudge as an overlay
    if (!mounted) return;

    // Mark as shown for today immediately
    await prefs.setString('peso_no_log_nudge', today);

    // Small delay so home screen renders first
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;

    // Show as SnackBar with Peso
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        content: Row(
          children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 32, mood: PesoMood.thinking),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Wala pa akong records ngayon... may gastos ka ba? 👀',
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Log now',
          onPressed: () {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
          },
        ),
      ),
    );
  }

  Future<void> _checkBudgetPesoReaction() async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();

    // Only once per day
    final shown = prefs.getString('peso_budget_reaction') == today;
    if (shown) return;

    // Small delay so screen loads first
    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;

    try {
      final budgets = await DBService.getBudgets();
      if (budgets.isEmpty) return;

      final expenses = await DBService.getExpenses();
      final now = DateTime.now();
      final incomeFreq =
          await DBService.getSetting('income_frequency') ?? 'monthly';
      final monthStart =
          budgetPeriodStart(now, incomeFreq).toIso8601String().substring(0, 10);

      // Calculate spending per category this month
      final monthlySpending = <String, double>{};
      for (final e in expenses) {
        if (e.date.compareTo(monthStart) >= 0) {
          monthlySpending[e.category] =
              (monthlySpending[e.category] ?? 0) + e.amount;
        }
      }

      // Check for over-budget categories
      String? overCategory;
      String? warningCategory;
      double overPct = 0;
      double warningPct = 0;

      for (final b in budgets) {
        final cat = b.category;
        final limit = b.amount;
        if (limit <= 0) continue;
        final spent = monthlySpending[cat] ?? 0;
        final pct = spent / limit * 100;
        if (pct >= 100 && pct > overPct) {
          overCategory = cat;
          overPct = pct;
        } else if (pct >= 80 && pct > warningPct && overCategory == null) {
          warningCategory = cat;
          warningPct = pct;
        }
      }

      if (!mounted) return;
      await prefs.setString('peso_budget_reaction', today);

      if (overCategory != null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          content: Row(children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.embarrassed),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    '$overCategory over budget... 😬 But we can adjust!',
                    style: const TextStyle(fontSize: 13))),
          ]),
        ));
      } else if (warningCategory != null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          content: Row(children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.worried),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    '$warningCategory is at ${warningPct.round()}% — ingat tayo! ⚠️',
                    style: const TextStyle(fontSize: 13))),
          ]),
        ));
      } else {
        // All budgets good — positive nudge
        if (!mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          content: Row(children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.proud),
            const SizedBox(width: 10),
            const Expanded(
                child: Text('All budgets on track! Peso is satisfied. 😌',
                    style: TextStyle(fontSize: 13))),
          ]),
        ));
      }
    } catch (_) {}
  }

  /// SA-7: Gentle reminder for unfinished tasks — due bills, missing budgets.
  /// Fires at most once per day and only mentions ONE thing (least pushy).
  Future<void> _checkUnfinishedTasks() async {
    await Future.delayed(const Duration(milliseconds: 3500));
    if (!mounted) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('peso_tasks_nudge') == today) return;
    try {
      // Check 1: recurring bills due within 3 days
      final recurring = await DBService.getRecurring();
      final now = DateTime.now();
      for (final r in recurring) {
        final dueDay = (r['due_day'] as int?) ?? 1;
        final daysUntilDue = dueDay - now.day;
        if (daysUntilDue >= 0 && daysUntilDue <= 2) {
          await prefs.setString('peso_tasks_nudge', today);
          if (!mounted) return;
          PesoSoundService.playNudge();
          final rTitle = r['title'] as String? ?? '';
          final rAmt = (r['amount'] as num).toStringAsFixed(0);
          final dueStr = daysUntilDue == 0 ? 'today' : 'in $daysUntilDue days';
          if (!mounted) return;
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            content: Row(children: [
              // ignore: prefer_const_constructors
              PesoMascot(size: 28, mood: PesoMood.thinking),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                'Reminder: $rTitle due $dueStr! ₱$rAmt',
                style: const TextStyle(fontSize: 13),
              )),
            ]),
          ));
          return;
        }
      }
      // Check 2: no budgets set at all
      final budgets = await DBService.getBudgets();
      if (budgets.isEmpty) {
        await prefs.setString('peso_tasks_nudge', today);
        if (!mounted) return;
        PesoSoundService.playNudge();
        if (!mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          content: Row(children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.winking),
            const SizedBox(width: 10),
            const Expanded(
                child: Text(
              'Tip: Set budgets per category — I'
              'll warn you before you hit the limit! 💡',
              style: TextStyle(fontSize: 13),
            )),
          ]),
        ));
      }
    } catch (_) {}
  }

  // ── FHS TIER CHANGE ANNOUNCEMENT ────────────────────────────────────────────
  /// Peso reacts when FHS score crosses a tier boundary (once per day).
  Future<void> _checkFhsTierChange() async {
    await Future.delayed(const Duration(milliseconds: 4000));
    if (!mounted) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('peso_fhs_tier_check') == today) return;
    try {
      final scoreHistory = await DBService.getScoreHistory(days: 2);
      if (scoreHistory.length < 2) return;
      final todayScore = scoreHistory.first['score'] as int? ?? 0;
      final yestScore = scoreHistory.last['score'] as int? ?? 0;
      if (todayScore == 0) return;
      int tier(int s) => s >= 90
          ? 3
          : s >= 70
              ? 2
              : s >= 50
                  ? 1
                  : 0;
      if (tier(todayScore) == tier(yestScore)) return;
      await prefs.setString('peso_fhs_tier_check', today);
      String msg;
      PesoMood mood;
      if (tier(todayScore) > tier(yestScore)) {
        if (tier(todayScore) == 3) {
          msg = 'EXCELLENT! $todayScore/100! Peso is SO proud! 🏆';
          mood = PesoMood.celebrating;
        } else if (tier(todayScore) == 2) {
          msg = 'Level up! $todayScore — Good tier na! Keep going! 🌟';
          mood = PesoMood.excited;
        } else {
          msg = 'Score up to $todayScore! Moving in the right direction! 📈';
          mood = PesoMood.happy;
        }
      } else {
        msg = 'Score at $todayScore. Huwag mag-alala — ayusin natin! 💪';
        mood = PesoMood.worried;
      }
      if (!mounted) return;
      PesoSoundService.playMoodChange(mood);
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        content: Row(children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 28, mood: mood),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: const TextStyle(fontSize: 13))),
        ]),
      ));
    } catch (_) {}
  }

  // ── STREAK MILESTONE CELEBRATION ─────────────────────────────────────────────
  /// Peso celebrates logging streak milestones (once per milestone, forever).
  Future<void> _checkStreakMilestone() async {
    await Future.delayed(const Duration(milliseconds: 5500));
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    try {
      final expenses = await DBService.getExpenses();
      final now3 = DateTime.now();
      final recentDates = expenses
          .where((e) {
            final d = DateTime.tryParse(e.date.substring(0, 10));
            return d != null && now3.difference(d).inDays <= 35;
          })
          .map((e) => e.date.substring(0, 10))
          .toSet();
      int streak = 0;
      for (int d = 0; d < 35; d++) {
        final check = DateTime(now3.year, now3.month, now3.day - d)
            .toIso8601String()
            .substring(0, 10);
        if (recentDates.contains(check)) {
          streak++;
        } else {
          break;
        }
      }
      if (streak < 7) return;
      for (final milestone in [30, 21, 14, 7]) {
        if (streak >= milestone) {
          final key = 'peso_streak_milestone_$milestone';
          if (prefs.getString(key) != null) break;
          await prefs.setString(key, 'done');
          if (!mounted) return;
          final msg = milestone == 30
              ? '30-day streak! 🏆 GRABE — Month Master! Peso bows. 🫡'
              : milestone == 21
                  ? '21 days! Tatlong linggo ng consistency! 🔥 Incredible!'
                  : milestone == 14
                      ? '14-day streak! Half a month! Real habit mode! 💪'
                      : '7-day streak! 💯 Week Warrior! Consistent ka talaga!';
          final mood = milestone >= 30
              ? PesoMood.celebrating
              : milestone >= 14
                  ? PesoMood.excited
                  : PesoMood.happy;
          PesoSoundService.playCelebrate();
          if (!mounted) return;
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
            content: Row(children: [
              // ignore: prefer_const_constructors
              PesoMascot(size: 28, mood: mood),
              const SizedBox(width: 10),
              Expanded(child: Text(msg, style: const TextStyle(fontSize: 13))),
            ]),
          ));
          break;
        }
      }
    } catch (_) {}
  }

  Future<void> _checkNotificationTap() async {
    await Future.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = prefs.getString('peso_notification_tap_payload');
      if (payload == null) return;
      await prefs.remove('peso_notification_tap_payload');
      // Pick a reaction message
      String msg;
      PesoMood mood;
      if (payload.contains('budget')) {
        msg = 'Peso reminded you about your budget! Let\'s check it! 💰';
        mood = PesoMood.thinking;
      } else if (payload.contains('bill') || payload.contains('due')) {
        msg = 'Bills due! Peso\'s got your back. Let\'s get them sorted! 📋';
        mood = PesoMood.worried;
      } else if (payload.contains('weekly') || payload.contains('summary')) {
        msg = 'Weekly recap time! Let\'s see how you did this week! 📊';
        mood = PesoMood.excited;
      } else if (payload.contains('streak') || payload.contains('log')) {
        msg = 'Logging streak on the line! Quick — add today\'s expenses! 🔥';
        mood = PesoMood.surprised;
      } else {
        msg = 'Salamat sa balik! Peso missed you! 🤗';
        mood = PesoMood.happy;
      }
      if (!mounted) return;
      PesoSoundService.playNudge();
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        content: Row(children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 28, mood: mood),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: const TextStyle(fontSize: 13))),
        ]),
      ));
    } catch (_) {}
  }

  Future<void> _checkBillReminders() async {
    try {
      final billRemEnabled =
          await DBService.getSetting('bill_reminders_enabled');
      if (billRemEnabled != 'false') {
        await NotificationService.checkAndScheduleBillReminders();
      }
    } catch (_) {}
  }

  Future<void> _checkReturnVisit() async {
    await Future.delayed(const Duration(milliseconds: 2500));
    if (!mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastOpenStr = prefs.getString('last_app_open_date');
      final today = DateTime.now().toIso8601String().substring(0, 10);
      await prefs.setString('last_app_open_date', today);
      if (lastOpenStr == null || lastOpenStr == today) return;
      final lastOpen = DateTime.tryParse(lastOpenStr);
      if (lastOpen == null) return;
      final gap = DateTime.now().difference(lastOpen).inDays;
      if (gap < 2) return;
      PesoActivityLog.log('cold_start gap:${gap}d');
      String msg;
      PesoMood mood;
      if (gap >= 7) {
        msg =
            'Bakit nawala ka? $gap days! 😢 Pero okay lang — fresh start tayo!';
        mood = PesoMood.sad;
      } else if (gap >= 3) {
        msg = 'Peso missed you! $gap days na! Kumusta ang finances mo? 🥰';
        mood = PesoMood.surprised;
      } else {
        msg = 'Welcome back! $gap days ago ka pa nag-log. Kumusta? 😊';
        mood = PesoMood.happy;
      }
      if (!mounted) return;
      PesoSoundService.playNudge();
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        content: Row(children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 28, mood: mood),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: const TextStyle(fontSize: 13))),
        ]),
      ));
    } catch (_) {}
  }

  Future<void> _checkPesoNeglect() async {
    await Future.delayed(const Duration(milliseconds: 7000));
    if (!mounted) return;
    try {
      final expenses = await DBService.getExpenses();
      if (expenses.isEmpty) return;
      final now = DateTime.now();
      final lastExpense = expenses
          .map((e) => DateTime.tryParse(e.date.substring(0, 10)))
          .whereType<DateTime>()
          .fold<DateTime?>(null,
              (latest, d) => latest == null || d.isAfter(latest) ? d : latest);
      if (lastExpense == null) return;
      final gap = now.difference(lastExpense).inDays;
      if (gap < 3) return;
      final prefs = await SharedPreferences.getInstance();
      final key =
          'peso_neglect_shown_${lastExpense.toIso8601String().substring(0, 10)}';
      if (prefs.getBool(key) == true) return;
      await prefs.setBool(key, true);
      if (!mounted) return;
      final msg = gap >= 7
          ? 'Peso is worried... $gap days walang log! Kumusta ka ba? 😢'
          : 'Hey... $gap days na since last log. Miss na kita! 😟';
      final mood = gap >= 7 ? PesoMood.sad : PesoMood.worried;
      PesoSoundService.playNudge();
      if (!mounted) return;
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
        content: Row(children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 28, mood: mood),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: const TextStyle(fontSize: 13))),
        ]),
      ));
    } catch (_) {}
  }

  Future<void> _checkNoSpendDay() async {
    final prefs = await SharedPreferences.getInstance();
    final yesterday = DateTime.now()
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);

    // Only show once per no-spend day
    final shownFor = prefs.getString('peso_no_spend_shown');
    if (shownFor == yesterday) return;

    try {
      final expenses = await DBService.getExpenses();
      final yesterdayExpenses =
          expenses.where((e) => e.date.startsWith(yesterday)).toList();
      if (yesterdayExpenses.isNotEmpty) return; // yesterday had expenses

      // Check there's at least one expense in history (not a brand new user)
      if (expenses.isEmpty) return;

      await prefs.setString('peso_no_spend_shown', yesterday);

      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;

      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
        content: Row(children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 28, mood: PesoMood.proud),
          const SizedBox(width: 10),
          const Expanded(
              child: Text('Yesterday — zero spending! No-Spend Day! 💚',
                  style: TextStyle(fontSize: 13))),
        ]),
      ));
    } catch (_) {}
  }

  /// Shows a one-time floating tip bubble above the nav AI button

  /// Shows a one-time floating tip bubble above the nav AI button
  /// 8 seconds after launch — introduces Peso to new users gently.
  void _showPesoNavTip() {
    Future.delayed(const Duration(seconds: 8), () {
      if (!mounted || _index == 2) return;
      PesoSoundService.playTalk();
      setState(() => _pesoNavBubbleActive = true);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.only(bottom: 80, left: 24, right: 24),
            content: Row(children: [
              // ignore: prefer_const_constructors
              PesoMascot(
                  size: 32, mood: PesoMood.winking, tapMood: PesoMood.excited),
              const SizedBox(width: 10),
              const Expanded(
                  child: Text(
                'Tap me anytime to chat! Ask anything about your money 💬',
                style: TextStyle(fontSize: 13),
              )),
            ]),
          ))
          .closed
          .then((_) {
        if (mounted) setState(() => _pesoNavBubbleActive = false);
      });
    });
  }

  /// Screen-aware context tips per tab index
  static const Map<int, List<String>> _pesoScreenTips = {
    0: [
      // Home
      'Kamusta ang budget mo ngayon? Tap me to ask! 💬',
      'I can log expenses, check FHS, or answer any money question! 😊',
      'Tip: Tell me what you spent in Taglish — I understand both! 🇵🇭',
      'Say "how am I doing this month?" and I'
          'll give you a full breakdown! 📊',
      'Tap the 💚 FHS score card to see exactly why your score is what it is! 🏆',
    ],
    1: [
      // Analytics
      'Want me to explain any chart here? Just ask! 📊',
      'Ask me "where am I overspending?" for a detailed breakdown! 💡',
      'I can see all your data — ask me to compare months or categories! 📈',
      'Tip: Try "what if I cut Shopping by ₱500?" — I'
          'll show you the impact! 💹',
      'Your FHS score history is in the Health tab — tap the chart dots for details! 🎯',
    ],
    3: [
      // Profile
      'Your Financial Health Certificate is shareable from here! 🏆',
      'Tip: Export your data any time from Profile → Export CSV! 📋',
      'I can explain your FHS breakdown — just tap the score card! 💚',
      'Send Feedback is here if you find any bugs or have feature ideas! 🐛',
    ],
    // -1 is Tools / Quick Access Hub
    -1: [
      'The Tools hub has everything — Budgets, Goals, Debts, Calendar, Import! 🛠️',
      'Tip: Bank Import lets you paste GCash or BPI texts — I'
          'll parse everything! 📋',
      'Set a Budget first, then I can warn you before you hit the limit! 💳',
    ],
  };

  /// Gets a context-aware tip based on current tab OR provided screen key
  String _getContextTip({String? screenKey}) {
    if (screenKey != null) {
      final tips = PesoContextService.getTipsForScreen(screenKey);
      if (tips.isNotEmpty) {
        return tips[DateTime.now().millisecondsSinceEpoch % tips.length];
      }
    }
    final tips = _pesoScreenTips[_index] ?? _pesoScreenTips[0]!;
    return tips[DateTime.now().millisecondsSinceEpoch % tips.length];
  }

  /// Shows a context-aware Peso tip based on current tab
  void _showContextualPesoTip() {
    final tip = _getContextTip();
    PesoSoundService.playTalk();
    setState(() => _pesoNavBubbleActive = true);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.only(bottom: 80, left: 24, right: 24),
          content: Row(children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.winking),
            const SizedBox(width: 10),
            Expanded(child: Text(tip, style: const TextStyle(fontSize: 12))),
          ]),
        ))
        .closed
        .then((_) {
      if (mounted) setState(() => _pesoNavBubbleActive = false);
    });
  }

  Future<void> _checkStartupAlerts() async {
    // Delay slightly so the UI is fully built first
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;

    // Monthly reset: clear gap counters at the start of each new month
    final now = DateTime.now();
    final lastResetKey = 'gap_monthly_reset';
    final lastReset = await DBService.getSetting(lastResetKey) ?? '';
    final thisMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    if (lastReset != thisMonth) {
      await StartupAlertsService.resetMonthlyGapCounters();
      await DBService.setSetting(lastResetKey, thisMonth);
    }

    final alerts = await StartupAlertsService.checkAlerts();

    // Smart alerts: run new notification checks on app open
    unawaited(NotificationService.checkInstallmentsDue());
    unawaited(NotificationService.checkPalawaganReminders());
    unawaited(NotificationService.checkGovContributionsDue());
    unawaited(NotificationService.checkMissedRecurring());
    unawaited(NotificationService.checkExchangeRateAlert());

    if (alerts.isEmpty || !mounted) return;

    // Separate the gap alert from the rest so we can handle it interactively
    final gapAlert =
        alerts.where((a) => a.title.contains('Missed Log')).firstOrNull;
    final otherAlerts =
        alerts.where((a) => !a.title.contains('Missed Log')).toList();

    // Show standard alerts first
    if (otherAlerts.isNotEmpty) {
      await _showStartupAlertSheet(otherAlerts);
    }

    // Then show the interactive gap dialog if there is one
    if (gapAlert != null && mounted) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted) _showGapDialog();
    }
  }

  Future<void> _showStartupAlertSheet(List<StartupAlert> alerts) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Row(
                children: [
                  Icon(Icons.notifications_active,
                      color: Colors.orange, size: 22),
                  SizedBox(width: 8),
                  Text("Heads Up!",
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 12),
              ...alerts.map((alert) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: alert.color.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: alert.color.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(alert.icon, color: alert.color, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(alert.title,
                                    style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                        color: alert.color)),
                                const SizedBox(height: 2),
                                Text(alert.message,
                                    style: const TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text("Got it"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── LOGGING GAP DIALOG ──────────────────────────────────────────────────────
  /// Shows an interactive dialog for each detected logging gap.
  /// Asks the user whether they had any transactions on the missed days.
  /// Their answer is stored so ScoreService can apply the right adjustment.
  Future<void> _showGapDialog() async {
    final gaps = await StartupAlertsService.getLoggingGaps();
    if (gaps.isEmpty || !mounted) return;

    for (final gap in gaps) {
      if (!mounted) break;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _GapCheckDialog(gap: gap),
      );
    }
    // Fire AppEvent so the Dashboard child reloads and applies the gap adjustments
    if (mounted) fireEvent(AppEvent.incomeChanged);
  }

  // U1: Submit AI quick input from home bar
  Future<void> _submitQuickInput() async {
    final text = _quickInputController.text.trim();
    if (text.isEmpty || _quickInputLoading) return;
    setState(() => _quickInputLoading = true);
    _quickInputController.clear();
    FocusScope.of(context).unfocus();

    try {
      final result = await AIChatService.sendMessage(text);
      final reply = result.$1; // first element is the reply string
      if (!mounted) return;
      // Show snackbar with truncated AI reply
      final preview =
          reply.length > 120 ? '${reply.substring(0, 120)}…' : reply;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(preview, style: const TextStyle(fontSize: 13)),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: "Full Chat",
            onPressed: () => setState(() => _index = 2),
          ),
        ),
      );
      // After successful expense log — check if first of the day
      try {
        final today = DateTime.now().toIso8601String().substring(0, 10);
        final expenses = await DBService.getExpenses();
        final todayCount =
            expenses.where((e) => e.date.startsWith(today)).length;
        if (todayCount == 1 && mounted) {
          // First expense of the day!
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 3),
              behavior: SnackBarBehavior.floating,
              content: Row(
                children: [
                  // ignore: prefer_const_constructors
                  PesoMascot(size: 28, mood: PesoMood.happy),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('First log of the day! ✅',
                        style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ),
          );
        }
      } catch (_) {}
      // Milestone expense count reactions (10, 50, 100)
      try {
        final allExp = await DBService.getExpenses();
        final totalCount = allExp.length;
        final prefs = await SharedPreferences.getInstance();

        String? milestoneMsg;
        if (totalCount == 10 && prefs.getString('peso_milestone_10') == null) {
          milestoneMsg = '10 expenses logged! Getting into the habit! 🌱';
          await prefs.setString('peso_milestone_10', 'done');
        } else if (totalCount == 50 &&
            prefs.getString('peso_milestone_50') == null) {
          milestoneMsg = '50 expenses! Consistent ka talaga! 💪';
          await prefs.setString('peso_milestone_50', 'done');
        } else if (totalCount == 100 &&
            prefs.getString('peso_milestone_100') == null) {
          milestoneMsg = '100 EXPENSES! 🎉 Century Club — real tracker na! 🏆';
          await prefs.setString('peso_milestone_100', 'done');
        }

        if (milestoneMsg != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
            content: Row(children: [
              // ignore: prefer_const_constructors
              PesoMascot(size: 28, mood: PesoMood.excited),
              const SizedBox(width: 10),
              Expanded(
                  child:
                      Text(milestoneMsg, style: const TextStyle(fontSize: 13))),
            ]),
          ));
        }
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("AI error: $e", style: const TextStyle(fontSize: 13)),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _quickInputLoading = false);
    }
  }

  Widget _buildQuickInputBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Only show on Home tab
    if (_index != 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(
            color: const Color(0xFF00C896).withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF00C896).withValues(alpha: 0.06),
            blurRadius: 6,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          // ignore: prefer_const_constructors
          PesoMascot(size: 24, mood: PesoMood.happy),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _quickInputController,
              enabled: !_isOffline && !_quickInputLoading,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitQuickInput(),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: _isOffline
                    ? "No internet — Peso unavailable"
                    : "Tell Peso what you spent today…",
                hintStyle: TextStyle(
                    fontSize: 13, color: cs.onSurface.withValues(alpha: 0.4)),
                isDense: true,
                filled: true,
                fillColor: cs.surfaceContainerLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _quickInputLoading
              ? const Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                )
              : IconButton(
                  icon: Icon(Icons.send, size: 18, color: cs.primary),
                  onPressed: _isOffline ? null : _submitQuickInput,
                  padding: const EdgeInsets.all(8),
                  constraints: const BoxConstraints(),
                ),
        ],
      ),
    );
  }

  void _showQuickAccessHub(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const _QuickAccessHubScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Fire aiTabOpened event the first time the user navigates to the AI tab
    // so AIScreen can defer its clipboard check until then.
    if (_index == 2 && _prevIndex != 2) {
      _prevIndex = 2;
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => AppEventBus.instance.fire(AppEvent.aiTabOpened));
    } else if (_index != 2) {
      _prevIndex = _index;
    }
    return Stack(
      children: [
        Scaffold(
          body: Column(
            children: [
              // Offline indicator — tappable for more info
              if (_isOffline)
                GestureDetector(
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Core features (logging, analytics, budgets, goals) work offline. '
                          'Peso AI and market data need internet.',
                        ),
                        behavior: SnackBarBehavior.floating,
                        duration: Duration(seconds: 4),
                      ),
                    );
                  },
                  child: Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                    color: const Color(0xFF1C1C1E),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(width: 8),
                        Text(
                          '📴 Offline — core features work. Peso AI needs internet.',
                          style:
                              TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ),
              // Offline account banners — local mode or demo mode
              if (_isDemoMode) ...[
                if (_isLocalMode)
                  // Local account mode — their own real data, stays on device
                  MaterialBanner(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    content: const Text(
                      "📱 Local Account — your data is saved on this device only.",
                      style: TextStyle(fontSize: 12),
                    ),
                    leading: const Icon(Icons.phone_android_outlined, size: 20),
                    backgroundColor: Colors.blue.withValues(alpha: 0.08),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => LoginScreen()),
                        ),
                        child: const Text("Connect Account"),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _isLocalMode = false),
                        style:
                            TextButton.styleFrom(foregroundColor: Colors.grey),
                        child: const Text("Dismiss"),
                      ),
                    ],
                  )
                else
                  // Demo mode — sample data, not their real account
                  MaterialBanner(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    content: const Text(
                      "🧪 Demo Mode — using sample data. Sign up to start tracking your own finances.",
                      style: TextStyle(fontSize: 12),
                    ),
                    leading: const Icon(Icons.science_outlined, size: 20),
                    backgroundColor: Colors.orange.withValues(alpha: 0.10),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => LoginScreen()),
                        ),
                        child: const Text("Sign Up"),
                      ),
                    ],
                  ),
              ],
              Expanded(
                child: IndexedStack(index: _index, children: _screens),
              ),
              // U1: AI quick-input bar — only visible on Home tab
              _buildQuickInputBar(context),
            ],
          ),
          bottomNavigationBar: BottomAppBar(
            padding: EdgeInsets.zero,
            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _navItem(Icons.home, AppLocalizations.of(context)!.navHome, 0,
                      onTap: () {
                    setState(() => _index = 0);
                    _checkTour();
                  }),
                  _navItem(Icons.bar_chart,
                      AppLocalizations.of(context)!.navAnalytics, 1),
                  _navItem(Icons.smart_toy, AppLocalizations.of(context)!.navAI,
                      2), // icon ignored — AI tab uses PesoMascot directly
                  _navItem(Icons.grid_view_rounded,
                      AppLocalizations.of(context)!.navTools, -1,
                      onTap: () => _showQuickAccessHub(context)),
                  _navItem(Icons.person,
                      AppLocalizations.of(context)!.navProfile, 3),
                ],
              ),
            ),
          ),
        ),
        if (_showTour)
          FeatureTour(onDone: () => setState(() => _showTour = false)),
      ],
    );
  }

  Widget _navItem(IconData icon, String label, int idx, {VoidCallback? onTap}) {
    final selected = _index == idx;
    final color =
        selected ? Theme.of(context).colorScheme.primary : Colors.grey;
    final isAI = idx == 2;

    if (isAI) {
      // AI button — Peso mascot, bigger (40px) so expressions are visible
      final cs = Theme.of(context).colorScheme;
      return GestureDetector(
        // Single tap: if Peso bubble is showing → dismiss it; otherwise show tip or go to AI
        onTap: () {
          PesoSoundService.playTap();
          if (_pesoNavBubbleActive) {
            // Dismiss bubble and stay on current screen
            ScaffoldMessenger.of(context).clearSnackBars();
            setState(() => _pesoNavBubbleActive = false);
          } else if (_index == 2) {
            // Already on AI tab — do nothing (already there)
          } else {
            // Show a context-aware Peso tip then go to AI tab
            _showContextualPesoTip();
            Future.delayed(const Duration(milliseconds: 800), () {
              if (mounted) setState(() => _index = 2);
            });
          }
        },
        // Double tap: always go to AI chat immediately
        onDoubleTap: () {
          PesoSoundService.playCelebrate();
          ScaffoldMessenger.of(context).clearSnackBars();
          setState(() {
            _index = 2;
            _pesoNavBubbleActive = false;
          });
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? cs.primary
                      : cs.primary.withValues(alpha: 0.12),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                              color: cs.primary.withValues(alpha: 0.4),
                              blurRadius: 14,
                              spreadRadius: 2)
                        ]
                      : null,
                ),
                child: Center(
                  // ignore: prefer_const_constructors
                  child: PesoMascot(
                    size: 40,
                    mood: selected ? PesoMood.happy : PesoMood.neutral,
                    tapMood: PesoMood.excited,
                    onTap: () {
                      PesoSoundService.playTap();
                      setState(() => _index = 2);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(
                      fontSize: 11,
                      color: selected ? cs.primary : Colors.grey,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.normal)),
            ],
          ),
        ),
      );
    }

    return InkWell(
      onTap: onTap ?? () => setState(() => _index = idx),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}

// ── GAP CHECK DIALOG ─────────────────────────────────────────────────────────
/// A simple, friendly dialog that asks the user whether they had any
/// transactions during a logging gap.  Their answer is persisted via
/// StartupAlertsService.recordGapResponse() so the FHS can account for
/// reality (penalty for unlogged spending; bonus for genuine no-spend days).
class _GapCheckDialog extends StatefulWidget {
  final LoggingGap gap;
  const _GapCheckDialog({required this.gap});

  @override
  State<_GapCheckDialog> createState() => _GapCheckDialogState();
}

class _GapCheckDialogState extends State<_GapCheckDialog> {
  // null = not answered yet; true = yes had transactions; false = no spending
  bool? _answer;
  bool _saving = false;

  Future<void> _submit() async {
    if (_answer == null) return;
    setState(() => _saving = true);
    await StartupAlertsService.recordGapResponse(
      GapResponse(gap: widget.gap, hadTransactions: _answer!),
    );
    if (mounted) {
      Navigator.of(context).pop();
      // If user said "yes I had transactions", offer to log them now
      if (_answer == true) {
        // Small delay so the dialog closes cleanly first
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: const Text("Log those missed expenses now?"),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 5),
              action: SnackBarAction(
                label: "Log Now",
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BatchManualEntryScreen(),
                    ),
                  );
                },
              ),
            ));
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gapDays = widget.gap.days;
    final gapLabel = widget.gap.label;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Text('📅', style: TextStyle(fontSize: 22)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Missed Log Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            gapDays == 1
                ? 'You didn\'t log anything on $gapLabel.'
                : 'You didn\'t log anything from $gapLabel ($gapDays days).',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          const Text(
            'Did you have any transactions on those days?',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          // Yes / No toggle buttons
          Row(
            children: [
              Expanded(
                child: _AnswerButton(
                  label: 'Yes, I spent',
                  subtitle: 'but forgot to log',
                  icon: Icons.receipt_long_outlined,
                  selected: _answer == true,
                  selectedColor: Colors.orange,
                  onTap: () => setState(() => _answer = true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AnswerButton(
                  label: 'Nope, nothing',
                  subtitle: 'clean days!',
                  icon: Icons.check_circle_outline,
                  selected: _answer == false,
                  selectedColor: Colors.green,
                  onTap: () => setState(() => _answer = false),
                ),
              ),
            ],
          ),
          if (_answer == true) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
              ),
              child: const Text(
                '💡 Head to the AI chat or Transactions tab to log those missing expenses. Your Financial Health Score will adjust once you do.',
                style: TextStyle(fontSize: 11, height: 1.4),
              ),
            ),
          ],
          if (_answer == false) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
              ),
              child: const Text(
                '🌟 Nice! Clean no-spend days are great for your Financial Health Score. Keep it up!',
                style: TextStyle(fontSize: 11, height: 1.4),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child:
              Text('Skip', style: TextStyle(color: theme.colorScheme.outline)),
        ),
        FilledButton(
          onPressed: _answer == null || _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Text('Confirm'),
        ),
      ],
    );
  }
}

/// A tap-able card used inside _GapCheckDialog for Yes / No selection.
class _AnswerButton extends StatelessWidget {
  final String label;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final Color selectedColor;
  final VoidCallback onTap;

  const _AnswerButton({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.selectedColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? selectedColor.withValues(alpha: 0.12)
              : Colors.grey.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color:
                selected ? selectedColor : Colors.grey.withValues(alpha: 0.3),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: selected ? selectedColor : Colors.grey, size: 22),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? selectedColor : null)),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 10,
                    color: selected
                        ? selectedColor.withValues(alpha: 0.8)
                        : Colors.grey)),
          ],
        ),
      ),
    );
  }
}

// ── QUICK ACCESS HUB ─────────────────────────────────────────────────────────

/// Full-screen wrapper for _QuickAccessHub so back navigation works correctly.
/// When the hub was a modal bottom sheet, Navigator.push from within it pushed
/// onto the root navigator and pressing back dismissed the sheet instead of
/// returning to the hub. As a full-screen route, back navigation is standard.
class _QuickAccessHubScreen extends StatelessWidget {
  const _QuickAccessHubScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tools & Hub')),
      body: const _QuickAccessHub(fullScreen: true),
    );
  }
}

class _QuickAccessHub extends StatefulWidget {
  const _QuickAccessHub({this.fullScreen = false});
  final bool fullScreen;
  @override
  State<_QuickAccessHub> createState() => _QuickAccessHubState();
}

class _QuickAccessHubState extends State<_QuickAccessHub> {
  int _goalCount = 0;
  int _debtCount = 0;
  double _debtTotal = 0; // only "owe" type
  int _planCount = 0; // installment_plans active count
  int _recurringCount = 0;
  bool _loaded = false;

  // U10: Most Used — track top 4 tapped items by title
  static const _hubCountKey = 'hub_tap_count_';
  List<String> _mostUsedTitles = [];

  Future<void> _recordTap(String title) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_hubCountKey${title.toLowerCase().replaceAll(' ', '_')}';
    await prefs.setInt(key, (prefs.getInt(key) ?? 0) + 1);
  }

  Future<void> _loadMostUsed() async {
    final prefs = await SharedPreferences.getInstance();
    final all = prefs
        .getKeys()
        .where((k) => k.startsWith(_hubCountKey))
        .map((k) => (
              k.substring(_hubCountKey.length).replaceAll('_', ' '),
              prefs.getInt(k) ?? 0
            ))
        .where((e) => e.$2 >= 2) // only show items tapped ≥2 times
        .toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    if (mounted) {
      setState(() => _mostUsedTitles = all.take(4).map((e) => e.$1).toList());
    }
  }

  @override
  void initState() {
    super.initState();
    _loadCounts();
    _loadMostUsed();
  }

  Future<void> _loadCounts() async {
    final goals = await DBService.getGoals();
    final debts = await DBService.getDebts();
    final recurring = await DBService.getRecurring();
    // Only count "owe" type as debt total (lent = receivable, not a liability)
    final debtTotal = debts
        .where((d) => (d['type'] as String? ?? 'owe') == 'owe')
        .fold<double>(0,
            (s, d) => s + ((d['amount'] as num) - (d['paid_amount'] as num)));
    // Count active installment plans
    int planCount = 0;
    try {
      final db = await DBService.getDB();
      final plans = await db.query('installment_plans');
      planCount = plans
          .where((p) =>
              (p['months_paid'] as int? ?? 0) <
              (p['months_total'] as int? ?? 0))
          .length;
    } catch (_) {}
    if (mounted) {
      setState(() {
        _goalCount = goals.length;
        _debtCount = debts.length;
        _debtTotal = debtTotal;
        _planCount = planCount;
        _recurringCount = recurring.length;
        _loaded = true;
      });
    }
  }

  String _searchQuery = '';
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _go(Widget screen) {
    if (!widget.fullScreen) Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _searchQuery.toLowerCase();

    // All items grouped by category
    // (icon, title, subtitle, color, onTap)
    final allItems =
        <(String, List<(IconData, String, String, Color, VoidCallback)>)>[
      (
        'FINANCES',
        [
          (
            Icons.savings_outlined,
            "Savings Goals",
            _loaded
                ? "$_goalCount goal${_goalCount == 1 ? '' : 's'}"
                : "Track your targets",
            Colors.green,
            () => _go(const SavingsGoalsScreen())
          ),
          (
            Icons.account_balance_wallet_outlined,
            "Income / Allowance",
            "Log and view income sources",
            Colors.blue,
            () => _go(const IncomeScreen())
          ),
          (
            Icons.credit_card_outlined,
            "Debts & Lending",
            _loaded && _debtCount > 0
                ? "${_debtTotal > 0 ? '${CurrencyService.format(_debtTotal)} owed' : ''}${_planCount > 0 ? '${_debtTotal > 0 ? ' · ' : ''}$_planCount plan${_planCount == 1 ? '' : 's'}' : ''}"
                : "Track money owed and lent",
            Colors.red,
            () => _go(const DebtScreen())
          ),
          (
            Icons.credit_score_outlined,
            "Installment & Plans",
            _planCount > 0
                ? "$_planCount active plan${_planCount == 1 ? '' : 's'}"
                : "Phones, gadgets, ShopeePayLater, GLoan & more",
            Colors.purple,
            () => _go(const DebtScreen(initialTab: 2))
          ),
          (
            Icons.pie_chart_outline,
            "Budgets",
            "Set and manage category budgets",
            Colors.purple,
            () => _go(const BudgetScreen())
          ),
          (
            Icons.repeat,
            "Recurring Transactions",
            _loaded
                ? "$_recurringCount bill${_recurringCount == 1 ? '' : 's'} & subscriptions"
                : "Bills, subscriptions & more",
            Colors.orange,
            () => _go(const RecurringScreen())
          ),
          (
            Icons.savings_outlined,
            "My Wallets",
            "Cash on Hand, GCash, Maya, BDO, BPI & more",
            const Color(0xFF1E88E5),
            () async {
              Navigator.pop(context);
              final wallets = await DBService.getWallets();
              if (context.mounted) {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  shape: const RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(20))),
                  builder: (_) =>
                      WalletsSheet(wallets: wallets, onChanged: () {}),
                );
              }
            }
          ),
          (
            Icons.shield_outlined,
            "Insurance & Contributions",
            "SSS, PhilHealth, Pag-IBIG, insurance premiums & due dates",
            Colors.indigo,
            () => _go(const InsuranceScreen())
          ),
          (
            Icons.groups_2_outlined,
            "Paluwagan Tracker",
            "Track your rotating savings group",
            Colors.green,
            () => _go(const PalawaganScreen())
          ),
          (
            Icons.calculate_outlined,
            "Peso Cost Averaging",
            "Plan your regular investments — MP2, UITFs, stocks",
            Colors.teal,
            () => _go(const PCACalculatorScreen())
          ),
          (
            Icons.show_chart,
            "Investment Portfolio",
            "Track PSE, MP2, UITF, Bonds & Crypto holdings",
            Colors.indigo,
            () => _go(const InvestmentScreen())
          ),
          (
            Icons.account_balance,
            "Net Worth",
            "Track assets, liabilities, and your overall net worth",
            Colors.teal,
            () => _go(const NetWorthScreen())
          ),
          (
            Icons.account_balance,
            "PH Banks & Investments",
            "Compare 20 banks, digital banks, e-wallets & investments",
            Colors.blue,
            () => _go(const BankComparisonScreen())
          ),
          (
            Icons.send_to_mobile_outlined,
            "OFW Remittance",
            "Track money sent home — USD, SAR, AED, SGD, HKD",
            Colors.teal,
            () => _go(const RemittanceScreen())
          ),
          (
            Icons.inventory_2_outlined,
            "Balikbayan Box Tracker",
            "Track boxes sent home — contents, status, value",
            Colors.brown,
            () => _go(const BalikbayanTrackerScreen())
          ),
        ]
      ),
      (
        'TRANSACTIONS & DATA',
        [
          (
            Icons.receipt_long_outlined,
            "Transactions",
            "Full searchable expense history",
            Colors.indigo,
            () => _go(const TransactionsScreen())
          ),
          (
            Icons.calendar_month_outlined,
            "Bill Calendar",
            "See all upcoming bills by date",
            Colors.orange,
            () => _go(const BillCalendarScreen())
          ),
          (
            Icons.receipt_long_outlined,
            "Log Due Bills",
            "Checklist of overdue recurring bills — tick and save",
            Colors.orange,
            () => _go(const LogDueBillsScreen())
          ),
          (
            Icons.account_balance_outlined,
            "Import from Bank / GCash",
            "Paste GCash, BPI, BDO, Maya, or any bank history",
            Colors.green,
            () async {
              Navigator.pop(context);
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const BankImportScreen()));
            }
          ),
          (
            Icons.save_alt_rounded,
            'Export & Backup',
            'CSV export · JSON backup · Restore',
            Colors.brown,
            () => _go(const ProfileScreen()),
          ),
          (
            Icons.photo_library_outlined,
            "Batch Screenshot Import",
            "Import up to 10 receipts or screenshots at once",
            Colors.blueGrey,
            () async {
              Navigator.pop(context);
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const BatchImageImportScreen()));
            }
          ),
          (
            Icons.camera_enhance_outlined,
            "Scan Receipt / Barcode",
            "Live camera for barcodes, QR codes, and receipt OCR",
            Colors.blueGrey,
            () async {
              Navigator.pop(context);
              await Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const SmartCameraScreen()));
            }
          ),
          (
            Icons.edit_note_outlined,
            "Batch Manual Entry",
            "Log up to 8 expenses at once — fill a quick table",
            Colors.brown,
            () async {
              Navigator.pop(context);
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const BatchManualEntryScreen()));
            }
          ),
          (
            Icons.currency_exchange,
            "Display Currency",
            "Change how amounts are shown — 34+ currencies",
            Colors.teal,
            () => _go(const CurrencyScreen())
          ),
        ]
      ),
      (
        'TOOLS',
        [
          (
            Icons.price_check,
            "Price Intelligence",
            "Track fuel prices (DOE), market rates (PSA) & personal price trends",
            Colors.teal,
            () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const PriceIntelligenceScreen()))
          ),
          (
            Icons.trending_up_outlined,
            "Cash Flow Forecast",
            "30-day balance projection based on bills & spending patterns",
            Colors.blue,
            () => _go(const ForecastScreen())
          ),
          (
            Icons.account_balance_wallet_outlined,
            "Debt Payoff Calculator",
            "Avalanche vs snowball — see which saves you more interest",
            Colors.deepPurple,
            () => _go(const DebtPayoffScreen())
          ),
          (
            Icons.calculate_outlined,
            "Debt Payoff (Manual)",
            "Enter any debts manually — avalanche vs snowball side-by-side",
            Colors.indigo,
            () => _go(const DebtCalculatorScreen())
          ),
          (
            Icons.account_balance_outlined,
            "Gov Contributions",
            "Track SSS, PhilHealth, Pag-IBIG year-to-date totals",
            Colors.blue,
            () => _go(const GovContributionsScreen())
          ),
          (
            Icons.calculate_outlined,
            "SSS Calculator",
            "SSS contributions, loan calculators & contribution history",
            Colors.indigo,
            () => _go(const SSSScreen())
          ),
          (
            Icons.receipt_long_outlined,
            'Tax Calculator',
            'BIR quarterly deadlines, income & percentage tax estimator',
            Colors.deepOrange,
            () => _go(const TaxScreen())
          ),
          (
            Icons.home_work_outlined,
            "Pag-IBIG Calculators",
            "Housing loan, MP2 savings, contribution calculators",
            Colors.green,
            () => _go(const PagIBIGScreen())
          ),
          (
            Icons.directions_car_outlined,
            'LTO Vehicle Renewal',
            'Registration renewal dates, fee calculator & reminders',
            Colors.red,
            () => _go(const LTOScreen())
          ),
          (
            Icons.category_outlined,
            "Categories",
            "Manage custom expense categories",
            Colors.teal,
            () => _go(const ManageCategoriesScreen())
          ),
          (
            Icons.rule_outlined,
            "Auto-Categorization Rules",
            "Keyword → category rules for faster logging",
            Colors.deepPurple,
            () => _go(const ManageRulesScreen())
          ),
          (
            Icons.merge_type_outlined,
            "Merchant Cleanup",
            "Fix duplicate shop names (Steam vs STEAM vs Steam Support)",
            Colors.teal,
            () => _go(const MerchantMergeScreen())
          ),
          (
            Icons.storefront_outlined,
            "Spending by Merchant",
            "Total spent per shop/restaurant across all time",
            Colors.deepOrange,
            () => _showMerchantSummary(context)
          ),
          (
            Icons.military_tech_outlined,
            "Achievements",
            "Badges, streaks, and milestones",
            Colors.amber,
            () => _go(const AchievementsScreen())
          ),
          (
            Icons.emoji_events,
            "Challenges",
            "Weekly savings challenges & streak goals",
            Colors.orange,
            () => _go(const ChallengesScreen())
          ),
          (
            Icons.menu_book_outlined,
            "Financial Glossary",
            "23 key terms — FHS, MP2, DTI, UITF and more",
            Colors.deepPurple,
            () => _go(const GlossaryScreen())
          ),
          (
            Icons.chat_outlined,
            "AI Chat History",
            "Review your past conversations with SmartSpend AI",
            Colors.teal,
            () => _go(const ChatHistoryScreen())
          ),
          (
            Icons.verified_outlined,
            "Data Quality",
            "Find and fix imported data issues — duplicates, wrong categories, suspicious amounts",
            Colors.green,
            () => _go(const DataQualityScreen())
          ),
        ]
      ),
      (
        'HELP',
        [
          (
            Icons.help_outline,
            "Help & Guide",
            "Full feature guide, FAQ, and how-to for every feature",
            Colors.blue,
            () => _go(const HelpScreen())
          ),
        ]
      ),
    ];

    // Flatten + filter for search
    final filtered = q.isEmpty
        ? allItems
        : allItems
            .map((group) => (
                  group.$1,
                  group.$2
                      .where((item) =>
                          item.$2.toLowerCase().contains(q) ||
                          item.$3.toLowerCase().contains(q))
                      .toList()
                ))
            .where((group) => group.$2.isNotEmpty)
            .toList();

    // Build the content column (shared between full-screen and bottom-sheet)
    Widget buildContent(ScrollController scrollCtrl) => Column(
          children: [
            // Handle and title only shown in bottom-sheet mode
            if (!widget.fullScreen) ...[
              const SizedBox(height: 10),
              // Handle
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              // Title
              const Text("Tools & Hub",
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
            ],
            // U10: Most Used shortcuts — only shown when search is empty and user has tapped items ≥2x
            if (_searchQuery.isEmpty && _mostUsedTitles.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('MOST USED',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey[500],
                            letterSpacing: 0.8)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final title in _mostUsedTitles) ...[
                          Expanded(
                            child: Builder(builder: (ctx) {
                              // Find the matching item across all groups
                              (
                                IconData,
                                String,
                                String,
                                Color,
                                VoidCallback
                              )? match;
                              for (final group in allItems) {
                                try {
                                  match = group.$2.firstWhere((item) =>
                                      item.$2.toLowerCase() ==
                                      title.toLowerCase());
                                  break;
                                } catch (_) {}
                              }
                              if (match == null) return const SizedBox.shrink();
                              final item = match;
                              return GestureDetector(
                                onTap: () {
                                  _recordTap(item.$2);
                                  item.$5();
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(right: 6),
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 8, horizontal: 4),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color:
                                            cs.outline.withValues(alpha: 0.12)),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(item.$1,
                                          color: cs.primary, size: 20),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.$2,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w500),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ],
            // Search bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  hintText: "Search features…",
                  hintStyle: TextStyle(fontSize: 13, color: Colors.grey[400]),
                  prefixIcon:
                      Icon(Icons.search, size: 20, color: Colors.grey[400]),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.close,
                              size: 18, color: Colors.grey[400]),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: cs.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),
            ),
            const SizedBox(height: 10),
            // List
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text('No results for "$_searchQuery"',
                          style:
                              TextStyle(color: Colors.grey[400], fontSize: 13)))
                  : ListView(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                      children: [
                        for (final group in filtered) ...[
                          // Category header
                          Padding(
                            padding: const EdgeInsets.only(top: 14, bottom: 8),
                            child: Text(group.$1,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.grey[500],
                                    letterSpacing: 0.8)),
                          ),
                          // Items
                          Container(
                            decoration: BoxDecoration(
                              color: cs.surface,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.05),
                                  blurRadius: 10,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Column(
                                children: [
                                  for (int i = 0; i < group.$2.length; i++) ...[
                                    _tile(group.$2[i], cs),
                                    if (i < group.$2.length - 1)
                                      Divider(
                                          height: 1,
                                          indent: 56,
                                          endIndent: 0,
                                          color: cs.outline
                                              .withValues(alpha: 0.10)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        );

    if (widget.fullScreen) {
      return buildContent(_scrollCtrl);
    }
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) => buildContent(scrollCtrl),
    );
  }

  Widget _tile(
      (IconData, String, String, Color, VoidCallback) item, ColorScheme cs) {
    return InkWell(
      onTap: () {
        _recordTap(item.$2);
        item.$5();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: item.$4.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.$1, color: item.$4, size: 18),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.$2,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 1),
                  Text(item.$3,
                      style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurface.withValues(alpha: 0.5)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            Icon(Icons.chevron_right,
                size: 18, color: cs.onSurface.withValues(alpha: 0.25)),
          ],
        ),
      ),
    );
  }

  void _showMerchantSummary(BuildContext context) async {
    // Fetch all expenses with a shop_name, group and sum
    final db = await DBService.getDB();
    final rows = await db.rawQuery('''
      SELECT shop_name, SUM(amount) as total, COUNT(*) as cnt
      FROM expenses
      WHERE shop_name IS NOT NULL AND shop_name != ''
      GROUP BY shop_name
      ORDER BY total DESC
    ''');

    if (!context.mounted) return;
    final searchCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = searchCtrl.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? rows
              : rows
                  .where((r) =>
                      (r['shop_name'] as String).toLowerCase().contains(q))
                  .toList();
          return DraggableScrollableSheet(
            initialChildSize: 0.75,
            minChildSize: 0.4,
            maxChildSize: 0.95,
            expand: false,
            builder: (_, sc) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Row(children: [
                    const Expanded(
                        child: Text("Spending by Merchant",
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.bold))),
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text("Close")),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: searchCtrl,
                    onChanged: (_) => setS(() {}),
                    decoration: InputDecoration(
                      hintText: "Search merchant...",
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(
                          child: Text("No merchants found",
                              style: TextStyle(color: Colors.grey)))
                      : ListView.builder(
                          controller: sc,
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final r = filtered[i];
                            final name = r['shop_name'] as String;
                            final total = (r['total'] as num).toDouble();
                            final cnt = (r['cnt'] as int?) ?? 0;
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                radius: 18,
                                backgroundColor: Theme.of(ctx)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.1),
                                child: Text(
                                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: Theme.of(ctx).colorScheme.primary),
                                ),
                              ),
                              title: Text(name,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500)),
                              subtitle: Text(
                                  "$cnt transaction${cnt == 1 ? '' : 's'} · avg ₱${(total / cnt).toStringAsFixed(0)}",
                                  style: const TextStyle(fontSize: 11)),
                              trailing: Text(
                                "₱${total.toStringAsFixed(0)}",
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Theme.of(ctx).colorScheme.primary),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class Dashboard extends StatefulWidget {
  final void Function(int) onNavigate;
  const Dashboard({super.key, required this.onNavigate});

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  List<Expense> _expenses = [];
  List<Budget> _budgets = [];
  double _totalSpent = 0;
  double _lastMonthTotal = 0;
  int _lastMonthExpenseCount = 0; // guard for velocity comparisons
  double _monthlyIncome = 0;
  String _insight = "Analyzing your expenses...";
  int _score = 0;
  int _prevScore =
      0; // last month's score — shown when current month has no data
  bool _loadingInsight = true;
  List<String> _overBudgetCategories = [];
  List<Map<String, dynamic>> _overdueRecurring = [];
  List<Map<String, dynamic>> _upcomingDebts = [];
  List<Map<String, dynamic>> _allRecurring = [];
  List<Map<String, dynamic>> _quickLogItems = []; // top frequent expenses
  List<Map<String, dynamic>> _recurringCandidates =
      []; // auto-detected subscriptions
  List<Map<String, dynamic>> _wallets = []; // wallet balances for home display
  StreamSubscription? _eventSub;
  int _lastInsightExpenseCount = -1; // only refresh insight when data changes
  int _streak = 0; // consecutive days under budget
  List<String> _earnedBadges = [];
  // Feature #3: Logging streak for consecutive days with expenses
  int _loggingStreak = 0;
  int _daysLoggedThisMonth = 0;
  // BF-2: Plain-language score narrative
  String _scoreNarrative = '';

  // ── NEW: lightweight mode + multi-period spending limits ─────────────────
  bool _incomeWalletMode = true;
  double _spendingLimit = 0; // kept for FHS shim
  String _spendingLimitPeriod = 'monthly';
  double _spentInPeriod = 0;
  Map<String, double> _allLimits = {};
  Map<String, double> _allSpent = {};

  // ── Income prediction / Payday countdown ─────────────────────────────────
  // Computed from last 3 income entries — shown as a card when in income mode.
  DateTime? _nextExpectedIncome; // predicted next income date
  double _avgIncomeAmount = 0; // average of last 3 income amounts
  int _avgIncomeInterval = 0; // average days between last 3 income entries

  // ── Safe-to-Spend ─────────────────────────────────────────────────────────
  // Computed from wallet balance minus upcoming obligations before next payday.
  double _safeToSpend = 0;
  double _reservedBills = 0;
  double _reservedGoals = 0;
  double _reservedDebts = 0;
  bool _showSafeToSpend = true;

  // Income frequency drives the budget period start (payday-cycle budgeting).
  String _incomeFrequency = 'monthly';

  // ── SECTION VISIBILITY (user-controlled via App Settings) ────────────────
  bool _showSubscriptions = true;
  bool _showQuickLog = true;
  bool _showBadges = true;
  bool _showMoodHome = true;
  bool _showForecast = true;
  bool _showPrediction = true;
  int _outlookTab = 0; // 0 = Cash Flow, 1 = Prediction
  bool _showPaydayCountdown = true;
  bool _showMonthlyRecap = true;
  bool _showChallenges = true;

  // Track the most recently added expense date so budget/limit alerts
  // are suppressed when a historical (past-month) entry was just logged.
  String? _lastAddedExpenseDate;

  // FEAT-002: Price intelligence alerts
  List<Map<String, dynamic>> _priceAlerts = [];

  // Smart alerts home card state (FIX J, K, L)
  String? _fuelSpike; // 'up', 'down', or null
  List<Map<String, dynamic>> _installmentsDue3Days = [];
  List<Map<String, dynamic>> _earlyPayoffOpportunities = [];
  double _dtiPct = 0; // monthly installment obligations / income

  // Re-query guard: memoized futures assigned once per _loadData cycle so
  // FutureBuilders on the build path don't re-run queries on every rebuild.
  // Defaults only satisfy the type system — _loadData assigns real futures
  // synchronously from initState, before the first build.
  Future<String?> _taxpayerTypeFuture = Future.value();
  Future<int> _streakFuture = Future.value(0);
  Future<int> _scoreTrendFuture = Future.value(0);
  Future<int> _decayDaysFuture = Future.value(0);
  Future<int> _loggingStreakFuture = Future.value(0);
  Future<List<Map<String, dynamic>>> _goalsFuture = Future.value([]);
  // Stays pending until the first _loadData cycle computes the score.
  Future<Map<String, dynamic>> _fmsFuture =
      Completer<Map<String, dynamic>>().future;
  // Supportive budget messages, cached per over-budget category per load.
  final Map<String, Future<String>> _budgetMsgFutures = {};

  final _currentMonth = DateFormat('yyyy-MM').format(DateTime.now());
  final _lastMonth = DateFormat('yyyy-MM')
      .format(DateTime(DateTime.now().year, DateTime.now().month - 1));

  @override
  void initState() {
    super.initState();
    _loadData();
    _checkDashboardGreeting();
    // Check for app updates after a short delay so it doesn't block startup
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      UpdateService.checkForUpdate().then((_) {
        if (mounted && UpdateService.hasUpdate) setState(() {});
      });
    });
    // Auto-refresh when any expense/budget/income/goal changes
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.expenseChanged ||
          event == AppEvent.budgetChanged ||
          event == AppEvent.incomeChanged ||
          event == AppEvent.goalChanged) {
        // Reset insight cache on income change (covers logout/account switch)
        if (event == AppEvent.incomeChanged) {
          _lastInsightExpenseCount = -1;
        }
        // Capture the most recently inserted expense date before reloading
        // so the budget/limit alert section can decide whether to suppress
        // notifications for historical (past-month) entries.
        if (event == AppEvent.expenseChanged) {
          DBService.getExpenses().then((exps) {
            if (exps.isNotEmpty) _lastAddedExpenseDate = exps.first.date;
          }).catchError((_) {});
        }
        _loadData();
      }
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
  }

  /// Shows a time-based greeting from Peso once per day on the Dashboard.
  Future<void> _checkDashboardGreeting() async {
    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('peso_dashboard_greeting') == today) return;
    await prefs.setString('peso_dashboard_greeting', today);
    final hour = DateTime.now().hour;
    PesoContext ctx;
    if (hour >= 5 && hour < 12) {
      ctx = PesoContext.morningGreeting;
    } else if (hour >= 12 && hour < 18) {
      ctx = PesoContext.afternoonGreeting;
    } else if (hour >= 18 && hour < 22) {
      ctx = PesoContext.eveningGreeting;
    } else {
      ctx = PesoContext.midnightGreeting;
    }
    if (!mounted) return;
    PesoSoundService.playTalk();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
      content: Row(children: [
        PesoMascot(size: 28, mood: PesoMood.happy),
        const SizedBox(width: 10),
        Expanded(
            child: Text(PesoVoiceService.get(ctx),
                style: const TextStyle(fontSize: 13))),
      ]),
    ));
  }

  /// Memoized FMS score for the home strip — depends on this month's
  /// expenses, income and mode, so it is recomputed per _loadData cycle.
  Future<Map<String, dynamic>> _computeFmsScore(List<Expense> thisMonthExpenses,
      double monthlyIncome, bool incomeWalletMode) async {
    final goals = await DBService.getGoals();
    final budgets = await DBService.getBudgets();
    final wallets = await DBService.getWallets();
    final expMaps = thisMonthExpenses
        .map((e) => {
              'item_name': e.itemName,
              'amount': e.amount,
              'date': e.date,
              'category': e.category,
            })
        .toList();
    return FinancialManagement.getFinancialManagementScore(
      thisMonthExpenses: expMaps,
      budgets: budgets,
      goals: goals,
      monthlyIncome: monthlyIncome,
      incomeWalletMode: incomeWalletMode,
      wallets: wallets,
    );
  }

  Future<void> _loadData() async {
    // Memoized futures for this load cycle (re-query guard, see fields above).
    _taxpayerTypeFuture = DBService.getSetting('taxpayer_type');
    _streakFuture = StreakService.getLoggingStreak();
    _loggingStreakFuture = DBService.getLoggingStreak();
    _scoreTrendFuture = ScoreTrend.getScoreTrend();
    _decayDaysFuture = ScoreService.getDecayDays();
    _goalsFuture = DBService.getGoals();
    _budgetMsgFutures.clear();
    // Parallelize independent DB reads
    final expensesFuture = DBService.getExpenses();
    final thisMonthFuture = DBService.getExpenses(month: _currentMonth);
    final lastMonthTotalFuture = DBService.getTotalSpent(month: _lastMonth);
    final lastMonthCountFuture = DBService.getExpenseCountForMonth(_lastMonth);
    final totalFuture = DBService.getTotalSpent(month: _currentMonth);
    final budgetsFuture = DBService.getBudgets();
    final incomeFuture = DBService.getMonthlyIncome();
    final recurringFuture = DBService.getRecurring();
    final debtsFuture = DBService.getDebts();

    final expenses = await expensesFuture;
    final thisMonthExpenses = await thisMonthFuture;
    final lastMonthTotal = await lastMonthTotalFuture;
    final lastMonthCount = await lastMonthCountFuture;
    final total = await totalFuture;
    final budgets = await budgetsFuture;
    final income = await incomeFuture;
    final recurring = await recurringFuture;
    final debts = await debtsFuture;

    // Load new lightweight mode + spending limit settings in parallel
    final incomeWalletMode = await DBService.getIncomeWalletMode();
    // FMS strip — memoized so rebuilds don't recompute the score
    _fmsFuture = _computeFmsScore(thisMonthExpenses, income, incomeWalletMode);
    // Income frequency drives the payday-cycle budget period (bimonthly =
    // 15th & 30th resets budgets on the 1st and 15th).
    final incomeFrequency =
        await DBService.getSetting('income_frequency') ?? 'monthly';
    final tightest = await DBService.getTightestLimit();
    final spendingLimit = tightest['limit'] as double;
    final spendingLimitPeriod = tightest['period'] as String;
    final spentInPeriod = tightest['spent'] as double;
    // Multi-period limits
    final allLimits = await DBService.getAllLimits();
    final allSpent = await DBService.getAllSpent();

    // Payday-cycle budget period start (1st of month, or 15th for bimonthly
    // users on/after the 15th). Used for budget-progress + FHS adherence.
    final periodStartStr = budgetPeriodStart(DateTime.now(), incomeFrequency)
        .toIso8601String()
        .substring(0, 10);

    final expenseData = thisMonthExpenses
        .map(
            (e) => {'amount': e.amount, 'category': e.category, 'date': e.date})
        .toList();
    final rawScore = ScoreService.calculateScore(
      expenseData,
      budgets: budgets,
      monthlyIncome: incomeWalletMode ? income : 0,
      incomeFrequency: incomeFrequency,
      lightweightMode: !incomeWalletMode,
      spendingLimit: spendingLimit,
      spendingLimitPeriod: spendingLimitPeriod,
      spentInPeriod: spentInPeriod,
    );
    // Apply all FHS adjustments: decay penalty + gap penalty/bonus
    final score = await ScoreService.applyAllAdjustments(rawScore);

    // Load budget alerts setting before setState
    final budgetAlertsEnabled =
        (await DBService.getSetting('budget_alerts_enabled')) != 'false';
    // Section visibility settings
    final showSubscriptions =
        (await DBService.getSetting('show_subscriptions')) != 'false';
    final showQuickLog =
        (await DBService.getSetting('show_quick_log')) != 'false';
    final showBadges = (await DBService.getSetting('show_badges')) != 'false';
    final showMoodHome =
        (await DBService.getSetting('show_mood_home')) != 'false';
    final showForecast =
        (await DBService.getSetting('show_forecast')) != 'false';
    final showPrediction =
        (await DBService.getSetting('show_prediction')) != 'false';
    final showPaydayCountdown =
        (await DBService.getSetting('show_payday_countdown')) != 'false';
    final showMonthlyRecap =
        (await DBService.getSetting('show_monthly_recap')) != 'false';
    final showChallenges =
        (await DBService.getSetting('show_challenges')) != 'false';
    final showSafeToSpend =
        (await DBService.getSetting('show_safe_to_spend')) != 'false';
    final prevScoreRaw = await DBService.getSetting('prev_fhs_score');
    final prevScore = int.tryParse(prevScoreRaw ?? '') ?? 0;
    if (!mounted) return; // widget may have been disposed during async gap
    setState(() {
      _expenses = expenses;
      _totalSpent = total;
      _lastMonthTotal = lastMonthTotal;
      _lastMonthExpenseCount = lastMonthCount;
      _budgets = budgets;
      _score = score;
      _prevScore = prevScore;
      _monthlyIncome = income;
      _incomeFrequency = incomeFrequency;
      // Lightweight mode & spending limit state
      _incomeWalletMode = incomeWalletMode;
      _spendingLimit = spendingLimit;
      _spendingLimitPeriod = spendingLimitPeriod;
      _spentInPeriod = spentInPeriod;
      _allLimits = allLimits;
      _allSpent = allSpent;
      // Section visibility
      _showSubscriptions = showSubscriptions;
      _showQuickLog = showQuickLog;
      _showBadges = showBadges;
      _showMoodHome = showMoodHome;
      _showForecast = showForecast;
      _showPrediction = showPrediction;
      _showPaydayCountdown = showPaydayCountdown;
      _showMonthlyRecap = showMonthlyRecap;
      _showChallenges = showChallenges;
      _showSafeToSpend = showSafeToSpend;
      // Only show loading indicator if we don't have an insight yet
      if (_insight == "Analyzing your expenses...") _loadingInsight = true;
      final spent = <String, double>{};
      for (final e in expenses) {
        // Budget progress counts spending since the payday-cycle period
        // start (1st, or 15th for bimonthly users on/after the 15th).
        if (e.date.startsWith(_currentMonth) &&
            e.date.compareTo(periodStartStr) >= 0) {
          spent[e.category] = (spent[e.category] ?? 0) + e.amount;
        }
      }
      _overBudgetCategories = budgets
          .where((b) => (spent[b.category] ?? 0) >= b.amount * 0.8)
          .map((b) => b.category)
          .toList();

      // Overdue recurring items — expenses only (is_expense=1), not income
      _overdueRecurring = recurring.where((r) {
        if ((r['is_expense'] as int? ?? 1) != 1) return false; // skip income
        try {
          final d = DateTime.parse(r['next_date'] as String);
          return d.isBefore(DateTime.now()) ||
              d.difference(DateTime.now()).inDays == 0;
        } catch (_) {
          return false;
        }
      }).toList();
      _allRecurring = recurring;

      // Compute quick-log items: top 4 most frequently logged expenses
      final freqMap = <String, Map<String, dynamic>>{};
      for (final e in expenses) {
        final key = '${e.itemName}|${e.category}';
        if (!freqMap.containsKey(key)) {
          freqMap[key] = {
            'item_name': e.itemName,
            'category': e.category,
            'amount': e.amount,
            'count': 0,
          };
        }
        freqMap[key]!['count'] = (freqMap[key]!['count'] as int) + 1;
        // Update amount to most recent
        freqMap[key]!['amount'] = e.amount;
      }
      final sorted = freqMap.values.toList()
        ..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
      _quickLogItems = sorted.take(4).toList();

      // Upcoming debts (due within 7 days or overdue, not fully paid)
      _upcomingDebts = debts.where((d) {
        final dueDate = d['due_date'] as String?;
        if (dueDate == null || dueDate.isEmpty) return false;
        final remaining = (d['amount'] as num) - (d['paid_amount'] as num);
        if (remaining <= 0) return false;
        try {
          final due = DateTime.parse(dueDate);
          return due.difference(DateTime.now()).inDays <= 7;
        } catch (_) {
          return false;
        }
      }).toList();

      // Fire budget alert notifications — graduated thresholds: 50%, 80%, 100%
      // ONLY fire for current-month totals that crossed a threshold on THIS reload.
      // This prevents historical expense entries from triggering "budget exceeded"
      // alerts — a past-month expense doesn't affect this month's budget status.
      final alertsForCurrentPeriod = _lastAddedExpenseDate == null ||
          _lastAddedExpenseDate!.startsWith(_currentMonth);
      for (final b in budgets) {
        final spentAmt = spent[b.category] ?? 0;
        final ratio = b.amount > 0 ? spentAmt / b.amount : 0.0;
        if ((ratio >= 1.0 || ratio >= 0.8 || ratio >= 0.5) &&
            budgetAlertsEnabled &&
            alertsForCurrentPeriod) {
          NotificationService.showBudgetAlert(b.category, spentAmt, b.amount);
        }
      }
    });

    // Load daily limit — migrate to new multi-period system if needed
    final dailyLimit = await DBService.getDailyLimit();
    if (dailyLimit > 0) {
      // Auto-migrate: move legacy daily_limit into the new limit_daily key
      final existingNewDaily = (await DBService.getAllLimits())['daily'] ?? 0;
      if (existingNewDaily == 0) {
        await DBService.setSetting('limit_daily', dailyLimit.toString());
        await DBService.setSetting('daily_limit', '0');
      }
    }

    // Multi-period limit notification checks
    // Only fire when the last-added expense is in the current period
    final lastDate = _lastAddedExpenseDate;
    final nowStr = DateTime.now().toIso8601String();
    final isCurrentDay = lastDate == nowStr.substring(0, 10);
    final isCurrentMonth =
        lastDate == null || lastDate.startsWith(nowStr.substring(0, 7));
    for (final period in ['daily', 'weekly', 'monthly', 'yearly']) {
      final lim = allLimits[period] ?? 0;
      final sp = allSpent[period] ?? 0;
      // Skip daily limit alert for non-today entries
      if (period == 'daily' && !isCurrentDay) continue;
      // Skip monthly/weekly/yearly alerts for past-month entries
      if (period != 'daily' && !isCurrentMonth) continue;
      if (lim > 0 && sp >= lim * 0.8) {
        NotificationService.checkSpendingLimitAlert(
            spent: sp, limit: lim, period: period);
      }
    }

    // Spending streak calculation (#13)
    _computeStreak();

    // ── Income prediction — compute from last 3 income entries ────────────
    // Works for both employed (regular payday) and students (irregular allowance).
    // Requires ≥2 income entries with dates to compute an interval.
    try {
      final allIncome = await DBService.getIncome();
      if (allIncome.length >= 2) {
        // Sort by date descending, take last 4 (need 3 intervals = 4 points)
        final sorted = allIncome
            .where((e) => (e['date'] as String?)?.isNotEmpty == true)
            .toList()
          ..sort(
              (a, b) => (b['date'] as String).compareTo(a['date'] as String));
        final recent = sorted.take(4).toList();
        // Compute intervals between consecutive entries
        final intervals = <int>[];
        for (int i = 0; i < recent.length - 1; i++) {
          try {
            final d1 = DateTime.parse(recent[i]['date'] as String);
            final d2 = DateTime.parse(recent[i + 1]['date'] as String);
            final diff = d1.difference(d2).inDays.abs();
            if (diff > 0 && diff <= 400) intervals.add(diff);
          } catch (_) {}
        }
        if (intervals.isNotEmpty) {
          final avgInterval =
              (intervals.reduce((a, b) => a + b) / intervals.length).round();
          // Average amount from the most recent 3 entries
          final amtEntries = sorted.take(3).toList();
          final avgAmount = amtEntries.fold<double>(
                  0, (s, e) => s + (e['amount'] as num).toDouble()) /
              amtEntries.length;
          // Predict next date from the most recent income entry
          final lastDate = DateTime.parse(recent.first['date'] as String);
          final predicted = lastDate.add(Duration(days: avgInterval));
          if (mounted) {
            setState(() {
              _nextExpectedIncome = predicted;
              _avgIncomeInterval = avgInterval;
              _avgIncomeAmount = avgAmount;
            });
          }
        }
      }
    } catch (_) {}

    // ── Safe-to-Spend computation ─────────────────────────────────────────
    // Formula: wallet total − upcoming bills before next payday
    //                        − monthly goal contributions remaining
    //                        − overdue debts
    // Only computed in income/wallet mode.
    if (incomeWalletMode) {
      try {
        // Use db_service methods to calculate Safe-to-Spend
        // Determine the window: today → next expected income date
        final now = DateTime.now();
        final windowEnd =
            _nextExpectedIncome ?? now.add(const Duration(days: 30));
        final daysInWindow = windowEnd.difference(now).inDays.clamp(1, 60);

        // Call the centralized Safe-to-Spend calculation from DBService
        final calculation =
            await DBService.calculateSafeToSpend(daysAhead: daysInWindow);

        if (mounted) {
          setState(() {
            _safeToSpend = calculation['safeToSpend']!;
            _reservedBills = calculation['upcomingBills']!;
            _reservedGoals = calculation['goalContributions']!;
            _reservedDebts = calculation['debtPayments']!;
          });
        }
      } catch (_) {}
    }

    // BF-2: Compute plain-language score narrative from breakdown
    final breakdownForNarrative = ScoreService.getBreakdown(
      expenseData,
      budgets: budgets,
      monthlyIncome: incomeWalletMode ? income : 0,
      incomeFrequency: incomeFrequency,
      lightweightMode: !incomeWalletMode,
      spendingLimit: spendingLimit,
      spendingLimitPeriod: spendingLimitPeriod,
    );
    final narrative = BehavioralFeedbackService.scoreSummaryNarrative(
      score,
      breakdownForNarrative,
      !incomeWalletMode,
    );

    // BF-1: Compute log streak for celebration check
    int logStreak = 0;
    final now2 = DateTime.now();
    for (int d = 0; d < 60; d++) {
      final checkDate = DateTime(now2.year, now2.month, now2.day - d)
          .toIso8601String()
          .substring(0, 10);
      if (thisMonthExpenses.any((e) => e.date.startsWith(checkDate))) {
        logStreak++;
      } else {
        break;
      }
    }

    // BF-1: Check for celebration event (score up, streak milestone, all budgets)
    final celebration = await BehavioralFeedbackService.checkForCelebration(
      currentScore: score,
      logStreak: logStreak,
      breakdown: breakdownForNarrative,
    );

    if (mounted) {
      setState(() {
        _scoreNarrative = narrative;
      });
      // Show celebration banner if one was triggered
      if (celebration != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showCelebrationBanner(celebration);
        });
      }
    }

    // Save daily score snapshot for history tracking
    // Build a reason string from the worst-performing FHS component
    String? scoreReason;
    try {
      if (breakdownForNarrative.isNotEmpty) {
        final worst = breakdownForNarrative.reduce((a, b) {
          final aRatio = (a['points'] as num? ?? 0) /
              ((a['max'] as num?)?.toDouble() ?? 25.0);
          final bRatio = (b['points'] as num? ?? 0) /
              ((b['max'] as num?)?.toDouble() ?? 25.0);
          return aRatio < bRatio ? a : b;
        });
        final label = worst['label'] as String? ?? '';
        final pts = (worst['points'] as num?)?.round() ?? 0;
        final max = (worst['max'] as num?)?.round() ?? 25;
        if (label.isNotEmpty) scoreReason = 'Lowest: $label ($pts/$max pts)';
      }
    } catch (_) {}
    DBService.saveScoreSnapshot(score, reason: scoreReason);
    // GM-6: Check for level-up milestone
    NotificationService.checkLevelUp(score);

    // Check and update warning decay system
    ScoreService.checkAndUpdateDecay(
      expenses: thisMonthExpenses
          .map((e) =>
              {'category': e.category, 'amount': e.amount, 'date': e.date})
          .toList(),
      budgets: budgets,
    ).then((_) async {
      // Fire decay notifications if needed
      final decayDays = await ScoreService.getDecayDays();
      if (decayDays > 0) {
        // Find the most over-budget category for the notification
        final catTotals = <String, double>{};
        for (final e in thisMonthExpenses) {
          catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
        }
        for (final b in budgets) {
          final spent = catTotals[b.category] ?? 0;
          if (spent > b.amount) {
            NotificationService.showDecayWarning(
              decayDays: decayDays,
              category: b.category,
              spent: spent,
              budget: b.amount,
              monthlyIncome: income,
            );
            break; // only notify for the first exceeded budget
          }
        }
      }
    });

    final insightData = thisMonthExpenses
        .take(20)
        .map((e) => {
              'category': e.category,
              'amount': e.amount,
              'item_name': e.itemName
            })
        .toList();

    // M3: Only call Groq for insights if expense count changed — avoids burning daily limit
    final currentCount = thisMonthExpenses.length;
    if (currentCount == _lastInsightExpenseCount &&
        _insight != "Analyzing your expenses...") {
      // Data hasn't changed — keep existing insight, no API call needed
      if (mounted) setState(() => _loadingInsight = false);
      return;
    }
    _lastInsightExpenseCount = currentCount;

    try {
      final insight = await InsightService.generateInsights(
        insightData,
        actualTotal: total, // pass real DB total to prevent AI hallucination
      );
      // Cache the successful insight so it shows when AI is unavailable
      DBService.setSetting('cached_ai_insight', insight).catchError((_) {});
      DBService.setSetting('cached_ai_insight_date',
              DateTime.now().toIso8601String().substring(0, 10))
          .catchError((_) {});
      if (mounted)
        setState(() {
          _insight = insight;
          _loadingInsight = false;
        });
    } catch (_) {
      // Try to load cached insight before showing error
      String fallback = "Could not load insights.";
      try {
        final cached = await DBService.getSetting('cached_ai_insight');
        final cachedDate = await DBService.getSetting('cached_ai_insight_date');
        if (cached != null && cached.isNotEmpty) {
          final dateLabel = cachedDate != null && cachedDate.isNotEmpty
              ? " (from $cachedDate)"
              : "";
          fallback =
              "⏳ AI quota reached — showing last insight$dateLabel:\n\n$cached";
        }
      } catch (_) {}
      if (mounted)
        setState(() {
          _insight = fallback;
          _loadingInsight = false;
        });
    }

    // Subscription auto-detection — runs once per day, non-blocking
    try {
      final candidates = await DBService.detectRecurringCandidates();
      if (mounted) setState(() => _recurringCandidates = candidates);
    } catch (_) {}

    // Load wallet balances for home display
    try {
      final wallets = await DBService.getWallets();
      if (mounted) setState(() => _wallets = wallets);
    } catch (_) {}

    // FEAT-002: Load price alerts
    try {
      final alerts = await PriceIntelligenceService.checkForPriceAlerts();
      if (mounted) setState(() => _priceAlerts = alerts);
    } catch (_) {}

    // FIX J: Fuel spike home card — read setting written by DoeService
    try {
      final spike = await DBService.getSetting('fuel_spike_this_week');
      if (mounted) {
        setState(() =>
            _fuelSpike = (spike != null && spike.isNotEmpty) ? spike : null);
      }
    } catch (_) {}

    // FIX C: Installment due within 3 days chip
    try {
      final db = await DBService.getDB();
      final todayStr = DateTime.now().toIso8601String().substring(0, 10);
      final in3DaysStr = DateTime.now()
          .add(const Duration(days: 3))
          .toIso8601String()
          .substring(0, 10);
      final rows = await db.rawQuery('''
        SELECT s.*, p.title, p.provider
        FROM installment_schedule s
        JOIN installment_plans p ON s.plan_id = p.id
        WHERE s.status = 'pending' AND s.due_date >= ? AND s.due_date <= ?
      ''', [todayStr, in3DaysStr]);
      if (mounted) setState(() => _installmentsDue3Days = rows.toList());
    } catch (_) {}

    // FIX K: Early payoff opportunity — wallet total vs remaining plan balance
    try {
      final wallets = await DBService.getWallets();
      final plans = await DBService.getInstallmentPlans();
      final walletTotal =
          wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
      final opportunities = <Map<String, dynamic>>[];
      for (final plan in plans) {
        final title = plan['title'] as String? ?? 'Plan';
        final planId = plan['id'] as int;
        final monthsTotal = (plan['months_total'] as num? ?? 1).toInt();
        final monthsPaid = (plan['months_paid'] as num? ?? 0).toInt();
        final monthly = (plan['monthly_payment'] as num? ?? 0).toDouble();
        final remaining = (monthsTotal - monthsPaid) * monthly;
        if (remaining <= 0) continue;
        final dismissKey =
            await DBService.getSetting('early_payoff_dismissed_$planId');
        if (dismissKey == 'true') continue;
        if (walletTotal > remaining) {
          final walletName = wallets.isNotEmpty
              ? (wallets.reduce((a, b) =>
                      (a['balance'] as num) > (b['balance'] as num)
                          ? a
                          : b)['name'] as String? ??
                  'Wallet')
              : 'Wallet';
          opportunities.add({
            'planId': planId,
            'title': title,
            'remaining': remaining,
            'walletName': walletName,
            'walletTotal': walletTotal,
          });
        }
      }
      if (mounted) setState(() => _earlyPayoffOpportunities = opportunities);
    } catch (_) {}

    // FIX L: High DTI card — total monthly installment obligations / income
    try {
      final income = await DBService.getMonthlyIncome();
      if (income > 0) {
        final plans = await DBService.getInstallmentPlans();
        double monthlyObligations = 0;
        for (final plan in plans) {
          final monthsPaid = (plan['months_paid'] as num? ?? 0).toInt();
          final monthsTotal = (plan['months_total'] as num? ?? 1).toInt();
          if (monthsPaid < monthsTotal) {
            monthlyObligations +=
                (plan['monthly_payment'] as num? ?? 0).toDouble();
          }
        }
        final dtiPct = monthlyObligations / income * 100;
        if (mounted) setState(() => _dtiPct = dtiPct);
      }
    } catch (_) {}
  }

  Future<void> _editExpense(Expense e) async {
    final result = await Navigator.push(context,
        MaterialPageRoute(builder: (_) => EditExpenseScreen(expense: e)));
    if (result == true) _loadData();
  }

  Future<void> _deleteExpense(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Expense"),
        content: const Text("Delete this expense? This cannot be undone."),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Cancel")),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Delete", style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirm != true) return;
    await DBService.deleteExpense(id);
    _loadData();
  }

  // U9: Quick-edit bottom sheet — change amount or category inline
  // without navigating to the full Edit Expense screen.
  void _showQuickEditSheet(BuildContext context, Expense expense) {
    final cs = Theme.of(context).colorScheme;
    final amtCtrl =
        TextEditingController(text: expense.amount.toStringAsFixed(0));
    String selectedCategory = expense.category;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom,
            left: 20,
            right: 20,
            top: 20),
        child: StatefulBuilder(
          builder: (ctx, setS) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Quick Edit — ${expense.itemName}',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 16),
              // Amount field
              TextField(
                controller: amtCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  prefixText: '₱ ',
                  filled: true,
                  fillColor: cs.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                autofocus: true,
              ),
              const SizedBox(height: 12),
              // Category picker (horizontal scroll chips)
              const Text('Category',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: CategoryService.builtIn.map((cat) {
                    final active = cat == selectedCategory;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(cat, style: const TextStyle(fontSize: 12)),
                        selected: active,
                        onSelected: (_) => setS(() => selectedCategory = cat),
                        selectedColor: cs.primary.withValues(alpha: 0.15),
                        checkmarkColor: cs.primary,
                        side: BorderSide(
                            color: active
                                ? cs.primary.withValues(alpha: 0.5)
                                : cs.outline.withValues(alpha: 0.2)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 0),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        final newAmt = double.tryParse(amtCtrl.text.trim()) ??
                            expense.amount;
                        Navigator.pop(ctx);
                        await DBService.updateExpense(expense.copyWith(
                          amount: newAmt,
                          category: selectedCategory,
                        ));
                        _loadData();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Updated "${expense.itemName}"'),
                              behavior: SnackBarBehavior.floating,
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      child: const Text('Save'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  void _showCelebrationBanner(CelebrationEvent event) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 28, mood: PesoMood.celebrating),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(event.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13)),
                  Text(event.message,
                      style: const TextStyle(fontSize: 11, height: 1.3)),
                ],
              ),
            ),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: event.type == CelebrationEventType.scoreImproved
            ? Colors.green[700]
            : event.type == CelebrationEventType.streakMilestone
                ? Colors.orange[700]
                : Colors.blue[700],
        duration: const Duration(seconds: 5),
        margin: const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _computeStreak() async {
    try {
      final history = await DBService.getScoreHistory(days: 60);
      final budgets = _budgets;
      if (budgets.isEmpty || history.isEmpty) return;

      // Streak = consecutive days where score >= 60 (fair or better)
      int streak = 0;
      final sorted = history.reversed.toList();
      for (final h in sorted) {
        if ((h['score'] as int) >= 60) {
          streak++;
        } else {
          break;
        }
      }

      // Compute badges
      final badges = <String>[];
      if (streak >= 3) badges.add('🔥 $streak-day streak');
      if (streak >= 7) badges.add('💯 Week Warrior');
      if (streak >= 30) badges.add('🏆 Month Master');
      // Check savings goal progress
      final goals = await DBService.getGoals();
      for (final g in goals) {
        final current = (g['current_amount'] as num).toDouble();
        final target = (g['target_amount'] as num).toDouble();
        if (current >= 1000 && target > 0) badges.add('💰 ₱1K+ saved');
        if (current >= target) badges.add('🎯 Goal reached!');
      }

      // Check logging streak (has expenses today)
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final hasToday = _expenses.any((e) => e.date == today);
      if (hasToday && history.length >= 7) badges.add('📅 Active tracker');

      // GM-9: "Better than last month" comparison badge — only when last month has enough data
      if (_lastMonthTotal > 0 &&
          _lastMonthExpenseCount >= 5 &&
          _totalSpent < _lastMonthTotal) {
        final saved = _lastMonthTotal - _totalSpent;
        badges.add('📉 ₱${saved.toStringAsFixed(0)} less than last month');
      }
      int logStreak = 0;
      final now2 = DateTime.now();
      for (int d = 0; d < 60; d++) {
        final checkDate = DateTime(now2.year, now2.month, now2.day - d)
            .toIso8601String()
            .substring(0, 10);
        if (_expenses.any((e) => e.date == checkDate)) {
          logStreak++;
        } else {
          break;
        }
      }
      if (logStreak >= 3 && logStreak > streak) {
        badges.insert(0, '📝 $logStreak-day logging streak');
      }

      // Feature #3: Calculate days logged this month for streak counter
      final currentMonth = DateFormat('yyyy-MM').format(DateTime.now());
      final monthExpenses =
          _expenses.where((e) => e.date.startsWith(currentMonth));
      final daysLoggedThisMonth =
          monthExpenses.map((e) => e.date.substring(0, 10)).toSet().length;

      if (mounted) {
        setState(() {
          _streak = streak;
          _earnedBadges = badges.take(3).toList();
          _loggingStreak = logStreak;
          _daysLoggedThisMonth = daysLoggedThisMonth;
        });
      }
    } catch (_) {}
  }

  String _scoreLabel(int s) {
    if (s >= 90) return "Excellent 👑";
    if (s >= 80) return "Great 🏆";
    if (s >= 70) return "Good ⭐";
    if (s >= 60) return "Fair 🌱";
    return "Needs Work 📉";
  }

  /// Per-component actionable recommendation shown in FHS breakdown dialog.
  static String _componentRec(String component, int pts, bool incomeMode) {
    if (pts >= 20) return ''; // good enough — no tip needed
    switch (component) {
      case 'savings_rate':
        return pts == 0
            ? 'Set your income first to track savings rate'
            : 'Try saving ₱500 more per month to improve this component';
      case 'overspend_control':
        return 'Avoid spending more than your daily budget (income ÷ days in month) on most days';
      case 'budget_adherence':
        return pts == 0
            ? 'Set category budgets (e.g. Food, Transport) to enable this component'
            : 'Keep spending under your category limits — especially the ones marked over budget';
      case 'logging_consistency':
        return 'Log at least one expense every day you spend money — even a small one';
      case 'spending_restraint':
        return 'Stay within your ${incomeMode ? 'spending limit' : 'set spending limit'} — try the daily view to track pace';
      case 'category_balance':
        return 'Spread spending across more categories instead of concentrating on one';
      case 'habit_streak':
        return 'Log something every day — a 14-day streak earns full points here';
      default:
        return 'Keep improving your habits to raise this component';
    }
  }

  Widget _buildRecurringAutoLogCard(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.orange.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.repeat, color: Colors.orange, size: 16),
                const SizedBox(width: 6),
                const Text("Bills due — log them now?",
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Colors.orange)),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _overdueRecurring.take(3).map((r) {
                final amt = (r['amount'] as num).toDouble();
                return ActionChip(
                  avatar: const Icon(Icons.add_circle_outline,
                      size: 14, color: Colors.orange),
                  label: Text("${r['title']} ${CurrencyService.format(amt)}",
                      style: const TextStyle(fontSize: 12)),
                  backgroundColor: Colors.orange.withValues(alpha: 0.1),
                  side: BorderSide(color: Colors.orange.withValues(alpha: 0.3)),
                  onPressed: () async {
                    final isExpense = (r['is_expense'] as int? ?? 1) == 1;
                    final now = DateTime.now();
                    if (isExpense) {
                      await DBService.insertExpense({
                        'item_name': r['title'],
                        'category': r['category'],
                        'amount': amt,
                        'date': now.toIso8601String().substring(0, 10),
                        'time': now.toIso8601String().substring(11, 16),
                        'payment_method': 'Cash',
                        'notes': 'Auto-logged from recurring',
                        'ai_generated': 0,
                        'confidence_score': 1.0,
                      });
                    } else {
                      await DBService.insertIncome({
                        'title': r['title'],
                        'amount': amt,
                        'category':
                            r['category'] == 'Bills' ? 'Salary' : r['category'],
                        'date': now.toIso8601String().substring(0, 10),
                        'is_recurring': 1,
                      });
                    }
                    // Advance next_date
                    try {
                      final current = DateTime.parse(r['next_date'] as String);
                      final freq = r['frequency'] as String? ?? 'monthly';
                      DateTime next;
                      switch (freq) {
                        case 'daily':
                          next = current.add(const Duration(days: 1));
                          break;
                        case 'weekly':
                          next = current.add(const Duration(days: 7));
                          break;
                        case 'yearly':
                          next = DateTime(
                              current.year + 1, current.month, current.day);
                          break;
                        default:
                          final nm =
                              current.month == 12 ? 1 : current.month + 1;
                          final ny = current.month == 12
                              ? current.year + 1
                              : current.year;
                          final ld = DateTime(ny, nm + 1, 0).day;
                          next = DateTime(ny, nm, current.day.clamp(1, ld));
                      }
                      await DBService.updateRecurring({
                        ...r,
                        'next_date': next.toIso8601String().substring(0, 10),
                      });
                    } catch (_) {}
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text("${r['title']} logged ✓"),
                        backgroundColor: Colors.green,
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                      ));
                      _loadData();
                    }
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  /// Round-trip fare dialog — logs 2 identical transport entries at once
  void _showRoundTripDialog(BuildContext context) {
    final amountCtrl = TextEditingController();
    final itemCtrl = TextEditingController(text: 'Jeepney fare');
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Round-Trip Fare"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text("Logs 2 identical transport entries (go + return).",
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 12),
            TextField(
              controller: itemCtrl,
              decoration: const InputDecoration(
                  labelText: "Transport type",
                  border: OutlineInputBorder(),
                  isDense: true),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: "One-way fare (₱)",
                  border: OutlineInputBorder(),
                  isDense: true),
              autofocus: true,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final amt = double.tryParse(amountCtrl.text.trim());
              final name = itemCtrl.text.trim();
              if (amt == null || amt <= 0 || name.isEmpty) return;
              Navigator.pop(context);
              final now = DateTime.now();
              final date = now.toIso8601String().substring(0, 10);
              final time = now.toIso8601String().substring(11, 16);
              for (int i = 0; i < 2; i++) {
                await DBService.insertExpense({
                  'item_name': name,
                  'category': 'Transportation',
                  'amount': amt,
                  'date': date,
                  'time': time,
                  'payment_method': 'Cash',
                  'notes': i == 0 ? 'Going' : 'Return',
                  'ai_generated': 0,
                  'confidence_score': 1.0,
                  'is_want': 0,
                });
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(
                      "Round-trip: $name ₱${(amt * 2).toStringAsFixed(0)} (2×₱${amt.toStringAsFixed(0)})"),
                  backgroundColor: Colors.green,
                  behavior: SnackBarBehavior.floating,
                ));
              }
            },
            child: const Text("Log Round Trip"),
          ),
        ],
      ),
    );
  }

  /// Shows the "How would you like to log?" bottom sheet from Dashboard context.
  /// This version passes widget.onNavigate for the AI Chat option.
  void _showLogExpenseSheetLocal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.grey[400],
                      borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 12),
              const Text("How would you like to log?",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10)),
                    child: // ignore: prefer_const_constructors
                        PesoMascot(size: 20, mood: PesoMood.happy)),
                title: const Text("Ask Peso (AI)",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text("Type or speak — Peso logs it instantly",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                onTap: () {
                  Navigator.pop(context);
                  widget.onNavigate(2);
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.edit_note,
                        color: Colors.green, size: 20)),
                title: const Text("Manual Form",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text(
                    "Fill in the details yourself — no AI needed, always works",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AddExpenseScreen()));
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: Colors.deepOrange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.playlist_add,
                        color: Colors.deepOrange, size: 20)),
                title: const Text("Batch Add",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text(
                    "Log several expenses at once — great when AI is unavailable",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const BatchManualEntryScreen()));
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.mic_outlined,
                        color: Colors.red, size: 20)),
                title: const Text("Voice → Manual Form",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text(
                    "Speak, app listens — you review and confirm the details",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              const AddExpenseScreen(startWithVoice: true)));
                },
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                        color: Colors.indigo.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.sync_alt,
                        color: Colors.indigo, size: 20)),
                title: const Text("Round-Trip Fare",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text(
                    "Log 2 identical transport fares (go + return) at once",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                onTap: () {
                  Navigator.pop(context);
                  _showRoundTripDialog(context);
                },
              ),
              const Divider(height: 16),
              _DoneSpendingToggle(),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  /// Slim bottom sheet with the 6 home-section toggles — accessible via the
  /// tune icon in the home header so users don't need to navigate to Settings.
  void _showHomeCustomizeSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) {
          // Section visibility is already loaded by _loadData; read from
          // state instead of re-querying the settings DB per rebuild.
          final values = <String, bool>{
            'show_subscriptions': _showSubscriptions,
            'show_quick_log': _showQuickLog,
            'show_badges': _showBadges,
            'show_mood_home': _showMoodHome,
            'show_payday_countdown': _showPaydayCountdown,
            'show_safe_to_spend': _showSafeToSpend,
            'show_forecast': _showForecast,
            'show_prediction': _showPrediction,
            'show_monthly_recap': _showMonthlyRecap,
            'show_challenges': _showChallenges,
          };
          void toggle(String key, bool current) async {
            final next = !current;
            await DBService.setSetting(key, next ? 'true' : 'false');
            values[key] = next;
            fireEvent(AppEvent.incomeChanged);
            if (ctx.mounted) setSheet(() {});
            // Also refresh the dashboard
            _loadData();
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.grey[400],
                          borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text("Customize Home",
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15)),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text("Done"),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ...[
                    (
                      'show_subscriptions',
                      Icons.autorenew_outlined,
                      'Subscription summary'
                    ),
                    (
                      'show_quick_log',
                      Icons.flash_on_outlined,
                      'Quick-log chips'
                    ),
                    (
                      'show_badges',
                      Icons.emoji_events_outlined,
                      'Achievement badges'
                    ),
                    (
                      'show_mood_home',
                      Icons.emoji_emotions_outlined,
                      'Daily mood check-in'
                    ),
                    (
                      'show_payday_countdown',
                      Icons.calendar_month_outlined,
                      'Payday countdown'
                    ),
                    (
                      'show_safe_to_spend',
                      Icons.savings_outlined,
                      'Safe to Spend'
                    ),
                    (
                      'show_forecast',
                      Icons.waterfall_chart_outlined,
                      'Cash flow forecast'
                    ),
                    (
                      'show_prediction',
                      Icons.psychology_outlined,
                      'Behavioral prediction'
                    ),
                    (
                      'show_monthly_recap',
                      Icons.bar_chart_rounded,
                      'Monthly recap alert'
                    ),
                    (
                      'show_challenges',
                      Icons.emoji_events_outlined,
                      'Daily & weekly challenges'
                    ),
                  ].map((item) {
                    final key = item.$1;
                    final icon = item.$2;
                    final label = item.$3;
                    final isOn = values[key] ?? true;
                    return SwitchListTile(
                      secondary: Icon(icon, size: 20, color: Colors.grey[600]),
                      title: Text(label, style: const TextStyle(fontSize: 13)),
                      value: isOn,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 0),
                      dense: true,
                      onChanged: (_) => toggle(key, isOn),
                    );
                  }),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDayInReviewCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final todayExp = _expenses.where((e) => e.date == today).toList();
    if (todayExp.isEmpty) return const SizedBox.shrink();
    final total = todayExp.fold(0.0, (s, e) => s + e.amount);
    final byCategory = <String, double>{};
    for (final e in todayExp) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
    }
    final topCat = byCategory.entries.isEmpty
        ? null
        : (byCategory.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first;
    // Yesterday total for comparison
    final yesterday = DateTime.now()
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    final yTotal = _expenses
        .where((e) => e.date == yesterday)
        .fold(0.0, (s, e) => s + e.amount);
    final diff = total - yTotal;
    final isLess = diff < 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Text("🌙", style: TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              const Text("Day in Review",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(width: 4),
              const InfoButton(
                title: "Day in Review",
                body: "A quick end-of-day summary of today's spending.\n\n"
                    "• Total spent today vs yesterday\n"
                    "• Top spending category\n"
                    "• Whether you stayed within your daily budget\n\n"
                    "Only appears after 6 PM if you have expenses logged today.",
                size: 13,
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Today: ${CurrencyService.format(total)}",
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    if (yTotal > 0)
                      Text(
                        isLess
                            ? "₱${(-diff).toStringAsFixed(0)} less than yesterday 👍"
                            : "₱${diff.toStringAsFixed(0)} more than yesterday",
                        style: TextStyle(
                            fontSize: 12,
                            color: isLess ? Colors.green : Colors.orange),
                      ),
                  ],
                ),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(
                    "${todayExp.length} expense${todayExp.length == 1 ? '' : 's'}",
                    style: const TextStyle(fontSize: 12)),
                if (topCat != null)
                  Text("Top: ${topCat.key}",
                      style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurface.withValues(alpha: 0.55))),
              ]),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickLogChips(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text("Quick Log",
                  style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.5),
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 4),
              InfoButton(
                title: "Quick Log",
                body:
                    "These are your most frequently logged expenses. One tap logs them instantly — no typing needed.\n\n"
                    "The app automatically picks your top 4 most common expenses from your history.",
                size: 13,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _quickLogItems.map((item) {
              final amt = (item['amount'] as num).toDouble();
              return ActionChip(
                avatar: Icon(Icons.flash_on, size: 14, color: cs.primary),
                label: Text(
                    "${item['item_name']} ${CurrencyService.format(amt)}",
                    style: const TextStyle(fontSize: 12)),
                backgroundColor: cs.primary.withValues(alpha: 0.08),
                side: BorderSide(color: cs.primary.withValues(alpha: 0.2)),
                onPressed: () async {
                  final now = DateTime.now();
                  await DBService.insertExpense({
                    'item_name': item['item_name'],
                    'category': item['category'],
                    'amount': amt,
                    'date': now.toIso8601String().substring(0, 10),
                    'time': now.toIso8601String().substring(11, 19),
                    'payment_method': 'Cash',
                    'notes': 'Quick log',
                    'ai_generated': 0,
                    'confidence_score': 1.0,
                  });
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text("${item['item_name']} logged ✓"),
                      backgroundColor: Colors.green,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 2),
                    ));
                    _loadData();
                  }
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildFeaturePortals(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final portals = [
      (
        Icons.bar_chart_outlined,
        "Analytics",
        "Charts & insights",
        Colors.blue,
        () => widget.onNavigate(1),
      ),
      (
        Icons.calendar_month_outlined,
        "Bill Calendar",
        "Upcoming bills",
        Colors.orange,
        () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const BillCalendarScreen())),
      ),
      (
        Icons.savings_outlined,
        "Goals",
        "Savings targets",
        Colors.green,
        () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const SavingsGoalsScreen())),
      ),
      (
        Icons.credit_card_outlined,
        "Debts & Plans",
        "Owed & installments",
        Colors.red,
        () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const DebtScreen())),
      ),
      (
        Icons.account_balance_wallet_outlined,
        "My Wallets",
        "Cash, GCash, banks",
        const Color(0xFF1E88E5),
        () async {
          final wallets = await DBService.getWallets();
          if (!context.mounted) return;
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            builder: (_) => WalletsSheet(
              wallets: wallets,
              onChanged: () async {
                final updated = await DBService.getWallets();
                if (mounted) setState(() => _wallets = updated);
              },
            ),
          );
        }
      ),
      (
        Icons.pie_chart_outline,
        "Budgets",
        "Category limits",
        Colors.purple,
        () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const BudgetScreen())),
      ),
      (
        Icons.account_balance_outlined,
        "Import",
        "GCash, BPI, BDO",
        Colors.teal,
        () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const BankImportScreen())),
      ),
      (
        Icons.repeat,
        "Recurring",
        "Bills & subs",
        Colors.deepOrange,
        () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const RecurringScreen())),
      ),
      (
        Icons.emoji_events_outlined,
        "Achievements",
        "Badges & streaks",
        Colors.amber,
        () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const AchievementsScreen())),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text("Quick Access",
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(width: 4),
            InfoButton(
              title: "Quick Access",
              body: "Shortcuts to your most-used features.\n\n"
                  "• Analytics — charts, 50/30/20 rule, spending forecasts\n"
                  "• Bill Calendar — see all upcoming bills by date\n"
                  "• Goals — track savings targets and emergency fund\n"
                  "• Debts & Plans — money owed, lent, and installment plans\n"
                  "• My Wallets — Cash on Hand, GCash, Maya, bank balances\n"
                  "• Budgets — set and track category spending limits\n"
                  "• Import — bulk import from GCash, BPI, BDO, Maya\n"
                  "• Recurring — manage bills and subscriptions\n"
                  "• Achievements — badges and spending streaks\n\n"
                  "All features are also in the Tools screen (grid icon in the bottom bar).",
              size: 13,
            ),
            const SizedBox(width: 4),
            PesoMascot(
              size: 36,
              mood: PesoMood.winking,
              tapMood: PesoMood.excited,
              tapSpeech: 'Kamusta ang finances mo ngayon? 💚',
              contextKey: 'home',
              onTap: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Row(children: [
                      const PesoMascot(size: 28, mood: PesoMood.happy),
                      const SizedBox(width: 10),
                      const Expanded(
                          child: Text(
                              'Tap any card to go there directly! Long press for more options. 💡')),
                    ]),
                    duration: const Duration(seconds: 3),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.1,
          children: portals.map((p) {
            return GestureDetector(
              onTap: p.$5,
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: p.$4.withValues(alpha: 0.18),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: p.$4.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(p.$1, color: p.$4, size: 20),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      p.$2,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      p.$3,
                      style: TextStyle(
                          fontSize: 9,
                          color: cs.onSurface.withValues(alpha: 0.45)),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Period-based spending limit progress card.
  /// Multi-period spending limit card — tappable to open SpendingLimitsSheet.
  Widget _buildSpendingLimitCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ['daily', 'weekly', 'monthly', 'yearly']
        .where((p) => (_allLimits[p] ?? 0) > 0)
        .toList();
    if (active.isEmpty) return const SizedBox.shrink();

    final periodLabels = {
      'daily': 'Today',
      'weekly': 'This Week',
      'monthly': 'This Month',
      'yearly': 'This Year'
    };
    final periodIcons = {
      'daily': Icons.today_outlined,
      'weekly': Icons.view_week_outlined,
      'monthly': Icons.calendar_month_outlined,
      'yearly': Icons.event_note_outlined
    };

    return GestureDetector(
      onTap: () => SpendingLimitsSheet.show(context, onChanged: () {
        // Immediate state refresh + full data reload for instant visual update
        DBService.getAllLimits().then((lim) {
          DBService.getAllSpent().then((sp) {
            if (mounted)
              setState(() {
                _allLimits = lim;
                _allSpent = sp;
              });
          });
        });
        _loadData();
      }),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.speed_outlined,
                    size: 14, color: cs.onSurface.withValues(alpha: 0.55)),
                const SizedBox(width: 5),
                Text("Spending Limits",
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface.withValues(alpha: 0.55))),
                const Spacer(),
                Icon(Icons.edit_outlined,
                    size: 12, color: cs.onSurface.withValues(alpha: 0.35)),
                const SizedBox(width: 3),
                Text("Edit",
                    style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurface.withValues(alpha: 0.35))),
              ]),
              const SizedBox(height: 8),
              ...active.map((period) {
                final limit = _allLimits[period] ?? 0;
                final spent = _allSpent[period] ?? 0;
                final ratio = (spent / limit).clamp(0.0, 1.0);
                final isOver = spent >= limit;
                final isWarn = ratio >= 0.8 && !isOver;
                final color = isOver
                    ? Colors.red
                    : isWarn
                        ? Colors.orange
                        : cs.primary;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(periodIcons[period], size: 13, color: color),
                          const SizedBox(width: 4),
                          Text(periodLabels[period]!,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: color)),
                          const Spacer(),
                          Text(
                              "${CurrencyService.format(spent)} / ${CurrencyService.format(limit)}",
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: color)),
                        ]),
                        const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                              value: ratio,
                              minHeight: 5,
                              backgroundColor: color.withValues(alpha: 0.15),
                              valueColor: AlwaysStoppedAnimation<Color>(color)),
                        ),
                        if (isOver || isWarn)
                          Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                isOver
                                    ? "Over by ${CurrencyService.format(spent - limit)}"
                                    : "${CurrencyService.format(limit - spent)} remaining",
                                style: TextStyle(fontSize: 9, color: color),
                              )),
                      ]),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBadgesRow(BuildContext context) {
    if (_earnedBadges.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text("Achievements",
                  style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.5),
                      fontWeight: FontWeight.w500)),
              if (_streak > 0) ...[
                const SizedBox(width: 6),
                Text("· $_streak-day streak",
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.primary.withValues(alpha: 0.7))),
              ],
              const SizedBox(width: 4),
              InfoButton(
                title: "Achievements & Streaks",
                body: "Badges earned by staying on track financially.\n\n"
                    "🔥 3-Day Streak — 3 consecutive good-score days\n"
                    "💯 Week Warrior — 7+ day streak\n"
                    "🏆 Month Master — 30+ day streak\n"
                    "💰 Saver — saved ≥20% of income for a month\n"
                    "🎯 Goal Getter — completed a savings goal\n"
                    "📅 Consistent Logger — logged every day for 14 days\n\n"
                    "25 badges total — Tools → Achievements to see them all.",
                size: 13,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _earnedBadges
                .map((badge) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: cs.primary.withValues(alpha: 0.25)),
                      ),
                      child: Text(badge,
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.primary,
                              fontWeight: FontWeight.w500)),
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }

  /// Priority banner — surfaces the single most urgent financial condition
  /// at the top of the home card stack. Only one banner shows at a time.
  /// Conditions checked in priority order:
  ///   1. Budget exceeded (any category over 100%)
  ///   2. Safe-to-Spend is negative (spending exceeds wallet reserves)
  ///   3. Recurring bill overdue (next_date in the past)
  ///   4. Savings goal deadline within 7 days
  Widget _buildPriorityBanner(BuildContext context) {
    // 1. Over-budget category
    for (final b in _budgets) {
      final spent = _allSpent[b.category] ?? 0;
      if (spent > b.amount) {
        final over = spent - b.amount;
        return _PriorityBannerTile(
          icon: Icons.warning_amber_rounded,
          color: Colors.red,
          message:
              '${b.category} budget exceeded by ${CurrencyService.format(over)} this month',
          onTap: () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => const BudgetScreen())),
        );
      }
    }

    // 2. Safe-to-Spend negative
    if (_incomeWalletMode && _safeToSpend < 0) {
      return _PriorityBannerTile(
        icon: Icons.account_balance_wallet_outlined,
        color: Colors.red,
        message:
            'Wallet reserves fall short — ${CurrencyService.format(_safeToSpend.abs())} deficit before payday',
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const BudgetScreen())),
      );
    }

    // 3. Overdue recurring bill
    // (full recurring list isn't stored in Dashboard state — skip this check
    //  to avoid another DB call here; recurring overdue is shown in Bill Calendar)

    // 4. Savings goal deadline ≤ 7 days
    // Goals are loaded via _earnedBadges computation — we don't cache them here
    // This check is intentionally lightweight; skip if no data

    // 5. Safe-to-Spend warning (< 20% of wallet)
    if (_incomeWalletMode && _safeToSpend >= 0) {
      final walletTotal =
          _wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
      if (walletTotal > 0 && _safeToSpend < walletTotal * 0.15) {
        return _PriorityBannerTile(
          icon: Icons.savings_outlined,
          color: Colors.orange,
          message:
              'Only ${CurrencyService.format(_safeToSpend)} safe to spend — most of your wallet is reserved',
          onTap: null,
        );
      }
    }

    return const SizedBox.shrink();
  }

  /// Inline wallet history sheet — called from home wallet card long-press.
  Widget _buildWalletHistorySheet(BuildContext context,
      Map<String, dynamic> wallet, List<Map<String, dynamic>> history) {
    final cs = Theme.of(context).colorScheme;
    final fmt = DateFormat('MMM d, y h:mm a');
    const filters = ['All', 'Manual', 'Auto-deduct', 'Transfers'];

    List<Map<String, dynamic>> applyFilter(
        String f, List<Map<String, dynamic>> all) {
      if (f == 'All') return all;
      if (f == 'Manual') {
        return all
            .where((h) =>
                (h['source'] as String? ?? '').startsWith('manual') ||
                (h['source'] as String? ?? '') == 'restore_snapshot')
            .toList();
      }
      if (f == 'Auto-deduct') {
        return all
            .where((h) =>
                (h['source'] as String? ?? '') == 'auto_deduct' ||
                (h['source'] as String? ?? '') == 'expense_deduct' ||
                (h['source'] as String? ?? '') == 'delete_reversal')
            .toList();
      }
      if (f == 'Transfers') {
        return all
            .where((h) => (h['source'] as String? ?? '').startsWith('transfer'))
            .toList();
      }
      return all;
    }

    // activeFilter lives outside the builder so it survives StatefulBuilder rebuilds
    String activeFilter = 'All';
    return StatefulBuilder(builder: (ctx2, setS2) {
      final visible = applyFilter(activeFilter, history);
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        minChildSize: 0.35,
        maxChildSize: 0.92,
        builder: (_, ctrl) => Column(children: [
          const SizedBox(height: 12),
          Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Text(wallet['icon'] as String? ?? '💵',
                  style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(
                child: Text("${wallet['name']} — Balance History",
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              // Mark as verified button — clears the divergence badge
              Builder(builder: (headerCtx) {
                final lvb = wallet['last_verified_balance'];
                final bal = (wallet['balance'] as num).toDouble();
                final hasDivergence =
                    lvb != null && (bal - (lvb as num).toDouble()).abs() > 0.01;
                if (!hasDivergence) return const SizedBox.shrink();
                return TextButton.icon(
                  onPressed: () async {
                    await DBService.markWalletVerified(wallet['id'] as int);
                    final updated = await DBService.getWallets();
                    if (mounted) setState(() => _wallets = updated);
                    if (headerCtx.mounted) Navigator.pop(headerCtx);
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 16),
                  label: const Text('Mark verified',
                      style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                );
              }),
            ]),
          ),
          const SizedBox(height: 8),
          // Filter chips
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: filters.map((f) {
                final selected = activeFilter == f;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(f,
                        style: TextStyle(
                            fontSize: 12,
                            color: selected ? cs.onPrimary : cs.onSurface)),
                    selected: selected,
                    onSelected: (_) => setS2(() => activeFilter = f),
                    backgroundColor: cs.surfaceContainerLow,
                    selectedColor: cs.primary,
                    showCheckmark: false,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: history.isEmpty
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.history, size: 48, color: Colors.grey[300]),
                    const SizedBox(height: 12),
                    const Text("No balance changes recorded yet.",
                        style: TextStyle(color: Colors.grey)),
                  ]))
                : visible.isEmpty
                    ? Center(
                        child: Text(
                          "No $activeFilter entries",
                          style: TextStyle(
                              color: cs.onSurface.withValues(alpha: 0.5)),
                        ),
                      )
                    : ListView.builder(
                        controller: ctrl,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: visible.length,
                        itemBuilder: (_, i) {
                          final h = visible[i];
                          final histId = h['id'] as int;
                          final walletId = wallet['id'] as int;
                          final delta = (h['delta'] as num).toDouble();
                          final isPos = delta > 0;
                          final color = delta == 0
                              ? cs.onSurface.withValues(alpha: 0.4)
                              : isPos
                                  ? Colors.green
                                  : Colors.red;
                          final reason = h['reason'] as String?;
                          final source = h['source'] as String? ?? 'manual';
                          final ts = h['timestamp'] as String? ?? '';
                          String timeLabel = ts;
                          try {
                            timeLabel =
                                fmt.format(DateTime.parse(ts).toLocal());
                          } catch (_) {}
                          final icon = source == 'ai'
                              ? '🤖'
                              : source == 'transfer' ||
                                      source.startsWith('transfer')
                                  ? '↔️'
                                  : source == 'auto_deduct' ||
                                          source == 'expense_deduct'
                                      ? '💳'
                                      : source == 'delete_reversal'
                                          ? '↩️'
                                          : source == 'restore_snapshot'
                                              ? '🔄'
                                              : source == 'income'
                                                  ? '💰'
                                                  : '✏️';
                          final newBal = (h['new_balance'] as num).toDouble();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: color.withValues(alpha: 0.2)),
                            ),
                            child: Row(children: [
                              Text(icon, style: const TextStyle(fontSize: 18)),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        Text(
                                          delta == 0
                                              ? 'No change'
                                              : isPos
                                                  ? '+${CurrencyService.format(delta)}'
                                                  : '−${CurrencyService.format(delta.abs())}',
                                          style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: color),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '→ ${CurrencyService.format(newBal)}',
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onSurface
                                                  .withValues(alpha: 0.6)),
                                        ),
                                      ]),
                                      if (reason != null && reason.isNotEmpty)
                                        Text(reason,
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: cs.onSurface
                                                    .withValues(alpha: 0.55))),
                                      Text(timeLabel,
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: cs.onSurface
                                                  .withValues(alpha: 0.4))),
                                    ]),
                              ),
                              Text(
                                CurrencyService.format(
                                    (h['old_balance'] as num).toDouble()),
                                style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurface.withValues(alpha: 0.35),
                                    decoration: TextDecoration.lineThrough),
                              ),
                              const SizedBox(width: 6),
                              // Restore button
                              IconButton(
                                icon: const Icon(Icons.restore, size: 18),
                                tooltip: 'Restore to this balance',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () async {
                                  final confirmed =
                                      await showModalBottomSheet<bool>(
                                    context: ctx2,
                                    shape: const RoundedRectangleBorder(
                                        borderRadius: BorderRadius.vertical(
                                            top: Radius.circular(16))),
                                    builder: (c) => Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          20, 20, 20, 32),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text(
                                            'Restore wallet to this balance?',
                                            style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 15),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            CurrencyService.format(newBal),
                                            style: const TextStyle(
                                                fontSize: 22,
                                                fontWeight: FontWeight.bold),
                                          ),
                                          const SizedBox(height: 20),
                                          Row(children: [
                                            Expanded(
                                              child: OutlinedButton(
                                                onPressed: () =>
                                                    Navigator.pop(c, false),
                                                child: const Text('Cancel'),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: ElevatedButton(
                                                onPressed: () =>
                                                    Navigator.pop(c, true),
                                                child: const Text('Restore'),
                                              ),
                                            ),
                                          ]),
                                        ],
                                      ),
                                    ),
                                  );
                                  if (confirmed != true) return;
                                  final restored =
                                      await DBService.restoreWalletToSnapshot(
                                          walletId, histId);
                                  if (restored != null) {
                                    await DBService.markWalletVerified(
                                        walletId);
                                  }
                                  final updated = await DBService.getWallets();
                                  if (mounted) {
                                    setState(() => _wallets = updated);
                                  }
                                  if (ctx2.mounted) {
                                    Navigator.pop(ctx2);
                                  }
                                },
                              ),
                            ]),
                          );
                        }),
          ),
        ]),
      );
    });
  }

  Widget _buildWalletSummaryCard(BuildContext context) {
    final total = _wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
    final nonZero = _wallets.where((w) => (w['balance'] as num) > 0).toList();
    final hasBalances = nonZero.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTap: () async {
          final wallets = await DBService.getWallets();
          if (!context.mounted) return;
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            builder: (_) => WalletsSheet(
              wallets: wallets,
              onChanged: () async {
                final updated = await DBService.getWallets();
                if (mounted) setState(() => _wallets = updated);
              },
            ),
          );
        },
        onLongPress: () async {
          // Long-press: pick a wallet and show its history
          if (_wallets.isEmpty) return;
          if (_wallets.length == 1) {
            final h =
                await DBService.getWalletHistory(_wallets.first['id'] as int);
            if (!context.mounted) return;
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              shape: const RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(20))),
              builder: (_) =>
                  _buildWalletHistorySheet(context, _wallets.first, h),
            );
            return;
          }
          // Multiple wallets — show picker
          final picked = await showModalBottomSheet<Map<String, dynamic>>(
            context: context,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            builder: (ctx) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("View balance history for:",
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 12),
                  ..._wallets.map((w) => ListTile(
                        leading: Text(w['icon'] as String? ?? '💵',
                            style: const TextStyle(fontSize: 22)),
                        title: Text(w['name'] as String),
                        subtitle: Text(CurrencyService.format(
                            (w['balance'] as num).toDouble())),
                        onTap: () => Navigator.pop(ctx, w),
                      )),
                ],
              ),
            ),
          );
          if (picked == null || !mounted) return;
          final h = await DBService.getWalletHistory(picked['id'] as int);
          if (!context.mounted) return;
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            builder: (_) => _buildWalletHistorySheet(context, picked, h),
          );
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.green.shade600,
                Colors.green.shade800,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.green.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.account_balance_wallet,
                      color: Colors.white, size: 20),
                  const SizedBox(width: 8),
                  const Text("My Wallets",
                      style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(width: 4),
                  const InfoButton(
                    title: "My Wallets",
                    body:
                        "Tap this card to manage individual wallet balances.\n\n"
                        "Tracks: Cash on Hand, GCash, Maya, GrabPay, ShopeePay, Debit Card, Credit Card, BDO, BPI, and 25+ other banks.\n\n"
                        "Total = combined balance across all accounts.\n\n"
                        "Wallets auto-deduct when you log expenses (if enabled in App Settings → Auto-deduct wallets). Tap Tools → My Wallets to add or update balances.",
                    size: 13,
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text("Tap to manage",
                        style: TextStyle(color: Colors.white70, fontSize: 10)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      hasBalances
                          ? CurrencyService.format(total)
                          : "₱0.00 — Tap to set up",
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  // Divergence indicator — shown when any wallet's stored balance
                  // differs from its last-verified balance by more than ₱0.01
                  if (_wallets.any((w) {
                    final lvb = w['last_verified_balance'];
                    if (lvb == null) return false;
                    final stored = (w['balance'] as num).toDouble();
                    final verified = (lvb as num).toDouble();
                    return (stored - verified).abs() > 0.01;
                  }))
                    Tooltip(
                      message: 'Balance may differ from last verified amount',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('⚠️', style: TextStyle(fontSize: 12)),
                            SizedBox(width: 3),
                            Text('Unverified',
                                style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (hasBalances) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: nonZero.take(4).map((w) {
                    return Text(
                      "${w['icon'] ?? '💵'} ${w['name']}: ${CurrencyService.format((w['balance'] as num).toDouble())}",
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    );
                  }).toList(),
                ),
              ] else ...[
                const SizedBox(height: 4),
                const Text(
                  "Track Cash, GCash, Maya, banks & more",
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
              // GROUP 4D: Visible "History ↗" tap target
              if (hasBalances) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    GestureDetector(
                      onTap: () async {
                        if (_wallets.isEmpty) return;
                        if (_wallets.length == 1) {
                          final h = await DBService.getWalletHistory(
                              _wallets.first['id'] as int);
                          if (!context.mounted) return;
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(20))),
                            builder: (_) => _buildWalletHistorySheet(
                                context, _wallets.first, h),
                          );
                          return;
                        }
                        final picked =
                            await showModalBottomSheet<Map<String, dynamic>>(
                          context: context,
                          shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(20))),
                          builder: (ctx) => Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("View balance history for:",
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15)),
                                const SizedBox(height: 12),
                                ..._wallets.map((w) => ListTile(
                                      leading: Text(
                                          w['icon'] as String? ?? '💵',
                                          style: const TextStyle(fontSize: 22)),
                                      title: Text(w['name'] as String),
                                      subtitle: Text(CurrencyService.format(
                                          (w['balance'] as num).toDouble())),
                                      onTap: () => Navigator.pop(ctx, w),
                                    )),
                              ],
                            ),
                          ),
                        );
                        if (picked == null || !mounted) return;
                        final h = await DBService.getWalletHistory(
                            picked['id'] as int);
                        if (!context.mounted) return;
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(20))),
                          builder: (_) =>
                              _buildWalletHistorySheet(context, picked, h),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text('History ↗',
                            style:
                                TextStyle(color: Colors.white70, fontSize: 10)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLogAllowanceButton(BuildContext context) {
    // Only show if user has income set
    if (_monthlyIncome <= 0) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    // Calculate per-day amount from monthly income
    final dailyAmount = _monthlyIncome / 22; // ~22 working days/month

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTap: () => _logAllowance(dailyAmount),
        onLongPress: () => _logAllowanceCustom(),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.add_card, color: cs.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("Add Money to Wallet",
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    Text(
                      "Tap: +${CurrencyService.format(dailyAmount)} to Cash · Long-press: custom amount",
                      style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurface.withValues(alpha: 0.5)),
                    ),
                  ],
                ),
              ),
              Icon(Icons.touch_app, size: 16, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }

  /// 12B: Quick Income Log chip — one-tap repeat income logging.
  /// Shows when last income entry was >20 days ago, using _avgIncomeAmount.
  /// Only visible in income/wallet mode. Complements the allowance button.
  Widget _buildQuickIncomeChip(BuildContext context) {
    if (_avgIncomeAmount <= 0 || _avgIncomeInterval <= 0) {
      return const SizedBox.shrink();
    }
    // Only show when overdue (past expected date by at least 1 day)
    if (_nextExpectedIncome == null) return const SizedBox.shrink();
    final daysOverdue = DateTime.now().difference(_nextExpectedIncome!).inDays;
    if (daysOverdue < 1) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final label =
        _avgIncomeInterval <= 8 ? 'Weekly allowance' : 'Monthly income';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTap: () async {
          // Log income with last known average amount
          await DBService.insertIncome({
            'title': label,
            'amount': _avgIncomeAmount,
            'category': 'Salary',
            'date': DateTime.now().toIso8601String().substring(0, 10),
          });
          fireEvent(AppEvent.incomeChanged);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                    '✅ Logged: $label ${CurrencyService.format(_avgIncomeAmount)}'),
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 3),
              ),
            );
          }
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: Colors.green.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.green.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              const Icon(Icons.arrow_downward, color: Colors.green, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Received $label?',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: Colors.green),
                    ),
                    Text(
                      'Tap to log ${CurrencyService.format(_avgIncomeAmount)} · ${daysOverdue}d overdue',
                      style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.add_circle_outline,
                  color: Colors.green, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  /// Payday Countdown / Income Prediction card.
  /// Shows days until next expected income + predicted amount.
  /// Computed from last 3 income entries — works for both salaried and students.
  /// Only shown in income/wallet mode when ≥2 income entries exist.
  Widget _buildPaydayCountdownCard(BuildContext context) {
    if (!_incomeWalletMode) return const SizedBox.shrink();
    if (_nextExpectedIncome == null || _avgIncomeInterval <= 0) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final next = _nextExpectedIncome!;
    final daysUntil =
        next.difference(DateTime(now.year, now.month, now.day)).inDays;

    // Don't show if last income was very recent (within 2 days) or
    // more than 2× the interval away (stale data)
    if (daysUntil < -(_avgIncomeInterval * 2) ||
        daysUntil > _avgIncomeInterval * 2) {
      return const SizedBox.shrink();
    }

    final isOverdue = daysUntil < 0;
    final isToday = daysUntil == 0;
    final isSoon = daysUntil >= 1 && daysUntil <= 3;

    final Color accentColor = isOverdue
        ? Colors.orange
        : isToday
            ? Colors.green
            : isSoon
                ? Colors.blue
                : cs.primary;

    final String timeLabel = isOverdue
        ? '${(-daysUntil)} day${(-daysUntil) == 1 ? '' : 's'} overdue'
        : isToday
            ? 'Expected today!'
            : 'in $daysUntil day${daysUntil == 1 ? '' : 's'}';

    // Interval label for subtitle
    final String intervalLabel = _avgIncomeInterval <= 8
        ? 'weekly'
        : _avgIncomeInterval <= 16
            ? 'biweekly'
            : _avgIncomeInterval <= 35
                ? 'monthly'
                : '~${_avgIncomeInterval}d';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: accentColor.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: accentColor.withValues(alpha: 0.22)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                isToday ? Icons.celebration : Icons.calendar_month_outlined,
                color: accentColor,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text(
                      isOverdue ? '💸 Allowance Overdue' : '📅 Next Income',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    InfoButton(
                      title: 'Income Prediction',
                      body:
                          'Estimated from your last ${_avgIncomeInterval}d average ($intervalLabel). '
                          'Tap Profile → Income to log a new entry and keep this accurate.',
                      size: 13,
                    ),
                  ]),
                  const SizedBox(height: 2),
                  Text(
                    '${CurrencyService.format(_avgIncomeAmount)} · $timeLabel',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                  Text(
                    'Based on ${_avgIncomeInterval}d avg · ${DateFormat('MMM d').format(next)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurface.withValues(alpha: 0.42),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Safe-to-Spend card — shows spendable balance after reserving
  /// Setup CTA shown to new users who haven't set income yet.
  Widget _buildSetupCta(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF00C896).withValues(alpha: 0.15),
            const Color(0xFF00C896).withValues(alpha: 0.04),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF00C896).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          const PesoMascot(size: 36, mood: PesoMood.excited),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Set income to unlock Full Mode',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  'Full FHS, Safe-to-Spend, and savings tracking all need your income.',
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => widget.onNavigate(3),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF00C896),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Set up',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// Feature #1: Quick Stats Widget - This Month at a Glance
  Widget _buildQuickStatsCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final monthStart = budgetPeriodStart(now, _incomeFrequency)
        .toIso8601String()
        .substring(0, 10);

    // Query expenses for this month
    final monthExpenses =
        _expenses.where((e) => e.date.compareTo(monthStart) >= 0).toList();

    if (monthExpenses.isEmpty) return const SizedBox.shrink();

    final totalSpent =
        monthExpenses.fold<double>(0, (sum, e) => sum + e.amount);
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final daysLogged =
        monthExpenses.map((e) => e.date.substring(0, 10)).toSet().length;
    final avgPerDay =
        daysLogged > 0 ? (totalSpent / daysLogged).toDouble() : 0.0;

    // Top category
    final catTotals = <String, double>{};
    for (final e in monthExpenses) {
      catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
    }
    final topCat = catTotals.entries.isEmpty
        ? 'N/A'
        : (catTotals.entries.reduce((a, b) => a.value > b.value ? a : b).key);

    return Card(
      margin: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outline.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.calendar_month, color: cs.primary, size: 20),
                const SizedBox(width: 8),
                const Text(
                  'This Month at a Glance',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildStatItem(
                    context,
                    'Total Spent',
                    CurrencyService.format(totalSpent),
                    Icons.payments_outlined,
                  ),
                ),
                Expanded(
                  child: _buildStatItem(
                    context,
                    'Avg/Day',
                    CurrencyService.format(avgPerDay),
                    Icons.today_outlined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildStatItem(
                    context,
                    'Top Category',
                    topCat,
                    Icons.category_outlined,
                  ),
                ),
                Expanded(
                  child: _buildStatItem(
                    context,
                    'Days Logged',
                    '$daysLogged / $daysInMonth',
                    Icons.check_circle_outline,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatItem(
      BuildContext context, String label, String value, IconData icon) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: cs.onSurface.withValues(alpha: 0.6)),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  /// Feature #3: Expense Streak Badge - Shows consecutive days with logged expenses
  Widget _buildStreakBadge(BuildContext context) {
    if (_loggingStreak < 2) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(0, 0, 0, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.orange.shade400,
            Colors.deepOrange.shade500,
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.orange.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          const Text('🔥', style: TextStyle(fontSize: 22)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$_loggingStreak-day logging streak',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$_daysLoggedThisMonth days logged this month',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _loggingStreak >= 30
                  ? '🏆'
                  : _loggingStreak >= 14
                      ? '💪'
                      : '⭐',
              style: const TextStyle(fontSize: 18),
            ),
          ),
        ],
      ),
    );
  }

  /// Subtle section label between home screen card groups.
  Widget _buildUpdateBanner(BuildContext context) {
    final info = UpdateService.cached!;
    final hasDirectDownload = info.apkDownloadUrl != null;
    return StatefulBuilder(
      builder: (ctx, setSt) {
        final progress = UpdateService.downloadProgress;
        final isDownloading = UpdateService.isDownloading;
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Text('🆕', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('SmartSpend v${info.latestVersion} available',
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: Theme.of(context).colorScheme.primary)),
                      Text(
                        isDownloading
                            ? 'Downloading... ${((progress?.percent ?? 0) * 100).toInt()}%'
                            : progress?.done == true
                                ? '✅ Download complete — tap Install'
                                : progress?.failed == true
                                    ? '❌ Download failed — tap to retry'
                                    : 'You have v${info.currentVersion} — tap Update',
                        style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.6)),
                      ),
                    ])),
                if (!isDownloading)
                  TextButton(
                    onPressed: () async {
                      if (hasDirectDownload) {
                        setSt(() {});
                        final ok = await UpdateService.downloadAndInstall(
                          onProgress: (p) {
                            if (mounted) setState(() {});
                            setSt(() {});
                          },
                        );
                        if (!ok && mounted) {
                          // Fallback to browser
                          await UpdateService.openReleasePage();
                        }
                      } else {
                        await UpdateService.openReleasePage();
                      }
                    },
                    child: Text(hasDirectDownload ? 'Update' : 'Open'),
                  ),
                if (isDownloading)
                  TextButton(
                    onPressed: () {
                      UpdateService.cancelDownload();
                      setSt(() {});
                      setState(() {});
                    },
                    child: const Text('Cancel',
                        style: TextStyle(color: Colors.red)),
                  ),
                IconButton(
                  onPressed: () {
                    UpdateService.dismiss();
                    setState(() {});
                  },
                  icon: const Icon(Icons.close, size: 16),
                  visualDensity: VisualDensity.compact,
                ),
              ]),
              // Progress bar
              if (isDownloading && (progress?.percent ?? 0) > 0) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress!.percent,
                    minHeight: 4,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(
                        Theme.of(context).colorScheme.primary),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader(BuildContext context, String label) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: cs.outline,
        ),
      ),
    );
  }

  /// Builds the Safe-to-Spend card
  Widget _buildSafeToSpendCard(BuildContext context) {
    if (!_incomeWalletMode) return const SizedBox.shrink();
    final walletTotal = _wallets.fold<double>(
        0, (s, w) => s + (w['balance'] as num).toDouble());
    if (walletTotal <= 0) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final isSafe = _safeToSpend >= 0;
    final accentColor = isSafe
        ? (_safeToSpend < walletTotal * 0.2 ? Colors.orange : Colors.green)
        : Colors.red;

    // Determine window label
    final windowLabel = _nextExpectedIncome != null
        ? 'Until ${DateFormat('MMM d').format(_nextExpectedIncome!)}'
        : 'This month';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: BoxDecoration(
          color: accentColor.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: accentColor.withValues(alpha: 0.22)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(children: [
              Icon(
                isSafe ? Icons.wallet_outlined : Icons.warning_amber_rounded,
                size: 18,
                color: accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                isSafe ? '💚 Safe to Spend' : '🔴 Overspent',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: 4),
              InfoButton(
                title: 'Safe to Spend',
                body: 'Your wallet balance minus upcoming bills, '
                    'savings goal contributions, and overdue debts '
                    'before your next expected income.\n\n'
                    'This is how much you can spend freely right now '
                    'without missing any obligations.',
                size: 13,
              ),
              const Spacer(),
              Text(
                windowLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurface.withValues(alpha: 0.45),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            // Big number
            Text(
              CurrencyService.format(_safeToSpend.abs()),
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: accentColor,
              ),
            ),
            if (!isSafe)
              Text(
                'Deficit — you\'ve exceeded your available balance',
                style: TextStyle(
                    fontSize: 11, color: cs.onSurface.withValues(alpha: 0.6)),
              ),
            const SizedBox(height: 8),
            // Breakdown row
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _safeToSpendChip('💰 Wallet',
                    CurrencyService.format(walletTotal), Colors.green),
                if (_reservedBills > 0)
                  _safeToSpendChip(
                      '📋 Bills',
                      '−${CurrencyService.format(_reservedBills)}',
                      Colors.orange),
                if (_reservedGoals > 0)
                  _safeToSpendChip(
                      '🎯 Goals',
                      '−${CurrencyService.format(_reservedGoals)}',
                      Colors.blue),
                if (_reservedDebts > 0)
                  _safeToSpendChip('💸 Debts',
                      '−${CurrencyService.format(_reservedDebts)}', Colors.red),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _safeToSpendChip(String label, String value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[600])),
        const SizedBox(width: 3),
        Text(value,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      ],
    );
  }

  Future<void> _logAllowance(double amount) async {
    try {
      // 1. Log as income entry
      await DBService.insertIncome({
        'title': 'Daily Allowance',
        'amount': amount,
        'category': 'Allowance',
        'date': DateTime.now().toIso8601String().substring(0, 10),
        'is_recurring': 0,
      });
      // 2. Add to Cash on Hand wallet
      final wallet = await DBService.findWalletByName('Cash on Hand');
      if (wallet != null) {
        final newBal = ((wallet['balance'] as num) + amount).toDouble();
        await DBService.setWalletBalance(wallet['id'] as int, newBal,
            reason: 'Income logged: +${CurrencyService.format(amount)}',
            source: 'income');
      }
      fireEvent(AppEvent.incomeChanged);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "✓ Allowance +${CurrencyService.format(amount)} added to Cash on Hand"),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ));
      }
    } catch (_) {}
  }

  Future<void> _logAllowanceCustom() async {
    final ctrl = TextEditingController();
    final result = await showDialog<double>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Log Allowance"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("How much did you receive today?",
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: InputDecoration(
                prefixText: "${CurrencyService.symbol} ",
                hintText: "e.g. 330, 660, 990",
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text("Tip: Got 2 days' worth? Enter the total.",
                style: TextStyle(fontSize: 11, color: Colors.grey[500])),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, double.tryParse(ctrl.text)),
            child: const Text("Log"),
          ),
        ],
      ),
    );
    if (result != null && result > 0) {
      await _logAllowance(result);
    }
  }

  /// GROUP 2A: Tax deadline urgent card — shown when a BIR deadline is within 30 days.
  Widget _buildTaxDeadlineCard(BuildContext context) {
    return FutureBuilder<String?>(
      future: _taxpayerTypeFuture,
      builder: (ctx, snap) {
        final taxpayerType = snap.data ?? 'non_vat';
        final deadlines =
            TaxReminderService.getUpcomingDeadlines(taxpayerType: taxpayerType);
        final urgent =
            deadlines.where((d) => (d['daysAway'] as int) <= 30).toList();
        if (urgent.isEmpty) return const SizedBox.shrink();
        final nearest = urgent.first;
        final days = nearest['daysAway'] as int;
        final name = nearest['name'] as String;
        final cs = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: GestureDetector(
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const TaxScreen())),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: (days <= 7 ? Colors.red : Colors.orange)
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: (days <= 7 ? Colors.red : Colors.orange)
                        .withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Text('📋', style: TextStyle(fontSize: 20)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BIR deadline in $days day${days == 1 ? '' : 's'}',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: days <= 7 ? Colors.red : Colors.orange),
                        ),
                        Text(name,
                            style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurface.withValues(alpha: 0.6))),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const TaxScreen())),
                    style: TextButton.styleFrom(
                        foregroundColor: days <= 7 ? Colors.red : Colors.orange,
                        padding: EdgeInsets.zero),
                    child: const Text('View', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// GROUP 2B: Recurring due today / overdue chip.
  Widget _buildRecurringDueChip(BuildContext context) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final dueItems = _allRecurring.where((r) {
      // Expenses only — income recurring items are not "bills"
      if ((r['is_expense'] as int? ?? 1) != 1) return false;
      final next = r['next_date'] as String?;
      if (next == null) return false;
      // Exclude indefinitely paused and time-paused items
      final pausedUntil = r['paused_until'] as String?;
      if (isRecurringPaused(pausedUntil)) return false;
      return next.compareTo(today) <= 0;
    }).toList();
    if (dueItems.isEmpty) return const SizedBox.shrink();
    final count = dueItems.length;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const LogDueBillsScreen())),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.orange.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              const Text('⏰', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$count bill${count == 1 ? '' : 's'} due',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: cs.onSurface),
                ),
              ),
              Icon(Icons.chevron_right,
                  size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
            ],
          ),
        ),
      ),
    );
  }

  /// GROUP 2C: Installment due within 3 days chip (FIX C).
  Widget _buildInstallmentDueChip(BuildContext context) {
    if (_installmentsDue3Days.isEmpty) return const SizedBox.shrink();
    final count = _installmentsDue3Days.length;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.deepOrange.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.deepOrange.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Text('📅', style: TextStyle(fontSize: 18)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$count installment${count == 1 ? '' : 's'} due within 3 days',
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: cs.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// GROUP 2D: Fuel price spike home card (FIX J).
  Widget _buildFuelSpikeCard(BuildContext context) {
    if (_fuelSpike == null) return const SizedBox.shrink();
    final isUp = _fuelSpike == 'up';
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: (isUp ? Colors.red : Colors.green).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: (isUp ? Colors.red : Colors.green).withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Text('⛽', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Fuel prices adjusted this week',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: isUp ? Colors.red : Colors.green),
                  ),
                  Text(
                    isUp
                        ? 'Reference prices increased. Verify at the pump.'
                        : 'Reference prices decreased. Good news for drivers!',
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.close,
                  size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () async {
                await DBService.setSetting('fuel_spike_this_week', '');
                if (mounted) setState(() => _fuelSpike = null);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// GROUP 2E: Early payoff opportunity card (FIX K).
  Widget _buildEarlyPayoffCard(
      BuildContext context, Map<String, dynamic> opportunity) {
    final planId = opportunity['planId'] as int;
    final title = opportunity['title'] as String;
    final remaining = opportunity['remaining'] as double;
    final walletName = opportunity['walletName'] as String;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.teal.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Text('💡', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Early payoff possible',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  Text(
                    'Your $walletName balance can cover $title (₱${remaining.toStringAsFixed(0)} remaining)',
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.close,
                  size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () async {
                await DBService.setSetting(
                    'early_payoff_dismissed_$planId', 'true');
                if (mounted) {
                  setState(() => _earlyPayoffOpportunities
                      .removeWhere((o) => o['planId'] == planId));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// GROUP 2F: High DTI warning card (FIX L).
  Widget _buildHighDtiCard(BuildContext context) {
    if (_dtiPct <= 30) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            const Text('⚠️', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'High debt load',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  Text(
                    '${_dtiPct.toStringAsFixed(0)}% of income goes to installments. Recommended: ≤30%',
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// FEAT-002: Price Intelligence Alert Card
  Widget _buildPriceAlertCard(BuildContext context) {
    if (_priceAlerts.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final alert = _priceAlerts.first; // Show first alert

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const PriceIntelligenceScreen())),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.lightBlue.withValues(alpha: 0.08),
                Colors.lightBlue.withValues(alpha: 0.03),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.lightBlue.withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.lightbulb, color: Colors.amber, size: 22),
                  const SizedBox(width: 8),
                  const Text(
                    'Price Alert',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () async {
                      await PriceIntelligenceService.dismissAlert(
                          alert['productName'] as String);
                      _loadData();
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${alert['productName']} at ${alert['storeName']} costs ${CurrencyService.format(alert['pricePaid'])} '
                'but it\'s available for ${CurrencyService.format(alert['lowestPrice'])} at ${alert['lowestStore']}',
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Save ${CurrencyService.format(alert['savings'])}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubscriptionSummaryCard(BuildContext context) {
    // Show subscriptions from recurring table (is_expense=1, monthly/yearly)
    final subs = _allRecurring.where((r) {
      final isExp = (r['is_expense'] as int? ?? 1) == 1;
      final freq = r['frequency'] as String? ?? '';
      return isExp &&
          (freq == 'monthly' || freq == 'weekly' || freq == 'yearly');
    }).toList();
    if (subs.isEmpty) return const SizedBox.shrink();

    // Convert all to monthly equivalent
    double totalMonthly = 0;
    for (final s in subs) {
      final amt = (s['amount'] as num).toDouble();
      final freq = s['frequency'] as String? ?? 'monthly';
      double monthly = amt;
      if (freq == 'weekly') monthly = amt * 4.33;
      if (freq == 'yearly') monthly = amt / 12;
      totalMonthly += monthly;
    }
    if (totalMonthly < 100) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outline.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.subscriptions_outlined, color: cs.primary, size: 16),
                const SizedBox(width: 6),
                const Text("Subscription Summary",
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(width: 4),
                const InfoButton(
                  title: "Subscription Summary",
                  body:
                      "Shows all your active recurring expenses (bills, subscriptions) and their combined monthly cost.\n\n"
                      "Monthly total = sum of all recurring expenses converted to monthly equivalent.\n"
                      "Annual total = monthly × 12.\n\n"
                      "Tap Tools → Recurring Transactions to manage or log them.",
                  size: 13,
                ),
                const Spacer(),
                Text(
                  "${CurrencyService.format(totalMonthly)}/mo",
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              "${subs.length} active subscription${subs.length == 1 ? '' : 's'} · "
              "${CurrencyService.format(totalMonthly * 12)}/year",
              style: TextStyle(
                  fontSize: 12, color: cs.onSurface.withValues(alpha: 0.55)),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: subs.take(4).map((s) {
                final amt = (s['amount'] as num).toDouble();
                return Chip(
                  label: Text(
                    "${s['title']} ${CurrencyService.format(amt)}",
                    style: const TextStyle(fontSize: 11),
                  ),
                  backgroundColor:
                      cs.surfaceContainerHighest.withValues(alpha: 0.6),
                  side: BorderSide(color: cs.outline.withValues(alpha: 0.2)),
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPredictionCard(BuildContext context) {
    // Only show when we have enough data and income is set
    if (_monthlyIncome <= 0 || _expenses.isEmpty)
      return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final currentMonth = "${now.year}-${now.month.toString().padLeft(2, '0')}";
    final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);
    final daysPassed = now.day.clamp(1, daysInMonth);
    if (daysPassed < 3) return const SizedBox.shrink(); // need at least 3 days

    // Calculate this-month spending per category
    final catSpent = <String, double>{};
    for (final e in _expenses) {
      if (e.date.startsWith(currentMonth)) {
        catSpent[e.category] = (catSpent[e.category] ?? 0) + e.amount;
      }
    }
    if (catSpent.isEmpty) return const SizedBox.shrink();

    // Project end-of-month spending per category
    final projections = <String, double>{};
    for (final entry in catSpent.entries) {
      projections[entry.key] = entry.value / daysPassed * daysInMonth;
    }

    // Find categories that will exceed budget
    final warnings = <String>[];
    for (final b in _budgets) {
      final projected = projections[b.category] ?? 0;
      if (projected > b.amount) {
        final over = projected - b.amount;
        warnings
            .add("${b.category}: +${CurrencyService.format(over)} over budget");
      }
    }

    if (warnings.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outline.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.trending_up, color: Colors.orange, size: 16),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text("Spending Forecast",
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
                InfoButton(
                  title: "Spending Forecast",
                  body:
                      "Based on your spending pace so far this month, this predicts which categories will exceed their budget by month-end.\n\n"
                      "Formula: (spent so far ÷ days elapsed) × days in month = projected total",
                  size: 13,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              "At your current pace, you may overspend:",
              style: TextStyle(
                  fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6)),
            ),
            const SizedBox(height: 6),
            ...warnings.take(3).map((w) => Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_outlined,
                          size: 13, color: Colors.deepOrange),
                      const SizedBox(width: 5),
                      Text(w,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.deepOrange)),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }

  /// Tabbed wrapper that combines Cash Flow and Prediction into one card.
  /// Tab 0 = Cash Flow (income vs spent vs upcoming bills)
  /// Tab 1 = Spending Forecast (pace-based budget overspend prediction)
  Widget _buildOutlookCard(BuildContext context) {
    // Clamp to available tabs if one is disabled
    final availableTabs = <int>[];
    if (_showForecast) availableTabs.add(0);
    if (_showPrediction) availableTabs.add(1);
    if (availableTabs.isEmpty) return const SizedBox.shrink();

    // If only one tab available, just show that card directly
    if (availableTabs.length == 1) {
      return availableTabs.first == 0
          ? _buildCashFlowCard(context)
          : _buildPredictionCard(context);
    }

    // Clamp active tab to available range
    final activeTab =
        availableTabs.contains(_outlookTab) ? _outlookTab : availableTabs.first;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Tab selector row floats above the active card
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              children: [
                _outlookTabBtn(context, 0, '📊 Cash Flow', activeTab),
                const SizedBox(width: 8),
                _outlookTabBtn(context, 1, '🔮 Forecast', activeTab),
              ],
            ),
          ),
          // Active card — keeps its own container + shadow + bottom padding
          activeTab == 0
              ? _buildCashFlowCard(context)
              : _buildPredictionCard(context),
        ],
      ),
    );
  }

  Widget _outlookTabBtn(
      BuildContext context, int tab, String label, int activeTab) {
    final cs = Theme.of(context).colorScheme;
    final isActive = tab == activeTab;
    return GestureDetector(
      onTap: () => setState(() => _outlookTab = tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: isActive
              ? cs.primary.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: isActive
              ? Border.all(color: cs.primary.withValues(alpha: 0.35))
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
            color: isActive ? cs.primary : cs.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
  }

  Widget _buildCashFlowCard(BuildContext context) {
    if (_monthlyIncome <= 0) return const SizedBox.shrink();
    // Hide if no expenses and no upcoming bills — nothing to show
    final now = DateTime.now();
    final currentMonth = "${now.year}-${now.month.toString().padLeft(2, '0')}";
    final spentThisMonth = _expenses
        .where((e) => e.date.startsWith(currentMonth))
        .fold<double>(0, (s, e) => s + e.amount);
    final hasUpcomingBills = _allRecurring.any((r) {
      if ((r['is_expense'] as int? ?? 1) != 1) return false;
      try {
        final d = DateTime.parse(r['next_date'] as String? ?? '');
        return d.difference(now).inDays >= 0 && d.difference(now).inDays <= 30;
      } catch (_) {
        return false;
      }
    });
    if (spentThisMonth == 0 && !hasUpcomingBills)
      return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;

    // Upcoming recurring expense bills in next 30 days
    double upcomingBills = 0;
    final upcomingItems = <Map<String, dynamic>>[];
    for (final r in _allRecurring) {
      final isExpense = (r['is_expense'] as int? ?? 1) == 1;
      if (!isExpense) continue;
      final nextDateStr = r['next_date'] as String? ?? '';
      if (nextDateStr.isEmpty) continue;
      try {
        final nextDate = DateTime.parse(nextDateStr);
        final daysUntil = nextDate.difference(now).inDays;
        if (daysUntil >= 0 && daysUntil <= 30) {
          upcomingBills += (r['amount'] as num).toDouble();
          upcomingItems.add({...r, 'days_until': daysUntil});
        }
      } catch (_) {}
    }

    final projectedBalance = _monthlyIncome - spentThisMonth - upcomingBills;
    final isPositive = projectedBalance >= 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.waterfall_chart, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                const Text("Cash Flow",
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(width: 4),
                InfoButton(
                  title: "Cash Flow Forecast",
                  body:
                      "Shows your projected financial position for this month:\n\n"
                      "Income − Already Spent − Upcoming Bills = Remaining\n\n"
                      "Upcoming Bills are your recurring transactions due in the next 30 days. If Remaining goes negative, a shortfall warning appears.",
                  size: 13,
                ),
                const Spacer(),
                Text("This month",
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.4))),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _cashFlowItem("Income", _monthlyIncome, Colors.green, cs),
                _cashFlowItem("Spent", spentThisMonth, Colors.red, cs),
                if (upcomingBills > 0)
                  _cashFlowItem("Bills Due", upcomingBills, Colors.orange, cs),
                _cashFlowItem("Remaining", projectedBalance,
                    isPositive ? Colors.green : Colors.red, cs),
              ],
            ),
            if (upcomingItems.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                upcomingItems
                    .take(2)
                    .map((r) =>
                        "${r['title']} in ${r['days_until'] == 0 ? 'today' : '${r['days_until']}d'}")
                    .join(' · '),
                style: TextStyle(
                    fontSize: 11, color: cs.onSurface.withValues(alpha: 0.5)),
              ),
            ],
            if (!isPositive) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.red, size: 14),
                  const SizedBox(width: 4),
                  const Text("Projected shortfall — review upcoming bills",
                      style: TextStyle(fontSize: 11, color: Colors.red)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _cashFlowItem(
      String label, double amount, Color color, ColorScheme cs) {
    return Column(
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 10, color: cs.onSurface.withValues(alpha: 0.5))),
        const SizedBox(height: 2),
        Text(CurrencyService.format(amount),
            style: TextStyle(
                fontWeight: FontWeight.bold, fontSize: 13, color: color)),
      ],
    );
  }

  // Budget warnings pre-computed in _loadData as _overBudgetCategories

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? "Good Morning"
        : hour < 18
            ? "Good Afternoon"
            : "Good Evening";
    final change = _lastMonthTotal > 0
        ? ((_totalSpent - _lastMonthTotal) / _lastMonthTotal * 100)
        : 0.0;
    final overBudget = _overBudgetCategories;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text("$greeting 👋",
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w500)),
                  Row(
                    children: [
                      // Customize home sections shortcut
                      IconButton(
                        icon: Icon(Icons.tune_outlined,
                            size: 20,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.5)),
                        tooltip: "Customize home",
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => _showHomeCustomizeSheet(context),
                      ),
                      const SizedBox(width: 8),
                      // Quick log button
                      ElevatedButton.icon(
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text("Log Expense",
                            style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor:
                              Theme.of(context).colorScheme.onPrimary,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20)),
                          elevation: 0,
                        ),
                        onPressed: () => _showLogExpenseSheetLocal(context),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Update banner — shown when a newer release is available
              if (UpdateService.hasUpdate) _buildUpdateBanner(context),

              // Section: Your Finances
              _buildSectionHeader(context, 'YOUR FINANCES'),

              // Balance Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Theme.of(context).colorScheme.primary,
                      Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.75),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.30),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("This Month's Spending",
                        style: TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 8),
                    Text(CurrencyService.format(_totalSpent),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 30,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    if (_lastMonthTotal > 0 && _lastMonthExpenseCount >= 5)
                      Row(
                        children: [
                          Icon(
                            change > 0
                                ? Icons.arrow_upward
                                : Icons.arrow_downward,
                            color: change > 0
                                ? Colors.redAccent[100]
                                : Colors.greenAccent[100],
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            "${change.abs().toStringAsFixed(1)}% vs last month",
                            style: TextStyle(
                              color: change > 0
                                  ? Colors.redAccent[100]
                                  : Colors.greenAccent[100],
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    if (_monthlyIncome > 0 && _incomeWalletMode) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Spent ${(_totalSpent / _monthlyIncome * 100).clamp(0, 100).toStringAsFixed(0)}% of income",
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11),
                                ),
                                const SizedBox(height: 4),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: (_totalSpent / _monthlyIncome)
                                        .clamp(0.0, 1.0),
                                    minHeight: 6,
                                    backgroundColor: Colors.white24,
                                    valueColor: AlwaysStoppedAnimation(
                                      _totalSpent > _monthlyIncome
                                          ? Colors.redAccent[100]!
                                          : Colors.greenAccent[100]!,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Today's Spending quick card
              Builder(builder: (context) {
                final today = DateTime.now().toIso8601String().substring(0, 10);
                final todaySpent = _expenses
                    .where((e) => e.date == today)
                    .fold<double>(0, (s, e) => s + e.amount);
                final todayCount =
                    _expenses.where((e) => e.date == today).length;
                if (todaySpent == 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.today,
                            size: 18,
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Today: ${CurrencyService.format(todaySpent)}  ($todayCount transaction${todayCount == 1 ? '' : 's'})",
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimaryContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),

              // Budget warnings — supportive framing (BF-5)
              // Each over-budget category gets its own encouraging message
              // linked to the user's top savings goal when available.
              if (overBudget.isNotEmpty)
                ...overBudget.take(2).map((cat) {
                  final budget =
                      _budgets.where((b) => b.category == cat).firstOrNull;
                  final spent = _expenses
                      .where((e) =>
                          e.date.startsWith(_currentMonth) && e.category == cat)
                      .fold<double>(0, (s, e) => s + e.amount);
                  final budgetAmt = budget?.amount ?? 0;
                  final isOver = budgetAmt > 0 && spent > budgetAmt;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FutureBuilder<String>(
                      // Memoized per category so rebuilds don't re-run the
                      // message lookup; cleared on every _loadData cycle.
                      future: _budgetMsgFutures.putIfAbsent(
                          cat,
                          () => BehavioralFeedbackService
                              .getSupportiveBudgetMessage(cat, spent,
                                  budgetAmt > 0 ? budgetAmt : spent)),
                      builder: (ctx, snap) {
                        final msg = snap.data ??
                            (isOver
                                ? '⚠️ $cat budget exceeded'
                                : '📊 $cat approaching limit');
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isOver
                                ? Colors.orange.withValues(alpha: 0.1)
                                : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest
                                    .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: isOver
                                    ? Colors.orange.withValues(alpha: 0.35)
                                    : Theme.of(context)
                                        .colorScheme
                                        .outline
                                        .withValues(alpha: 0.2)),
                          ),
                          child: Text(
                            msg,
                            style: TextStyle(
                                fontSize: 12,
                                color: isOver
                                    ? Colors.orange[800]
                                    : Theme.of(context)
                                        .colorScheme
                                        .onSurface
                                        .withValues(alpha: 0.75),
                                height: 1.35),
                          ),
                        );
                      },
                    ),
                  );
                }).toList(),

              if (overBudget.isNotEmpty) const SizedBox(height: 12),

              // Overdue recurring banner
              if (_overdueRecurring.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: Colors.orange.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.repeat,
                            color: Colors.orange, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Recurring due: ${_overdueRecurring.map((r) => r['title']).join(', ')}",
                            style: const TextStyle(
                                color: Colors.orange, fontSize: 13),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const RecurringScreen()))
                              .then((_) => _loadData()),
                          style: TextButton.styleFrom(
                              foregroundColor: Colors.orange,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 0)),
                          child: const Text("View",
                              style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ),

              // Upcoming debt due banner (within 7 days or overdue)
              if (_upcomingDebts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border:
                          Border.all(color: Colors.red.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.handshake_outlined,
                            color: Colors.redAccent, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Payment due: ${_upcomingDebts.map((d) => '${d['title']} (${d['person']})').join(', ')}",
                            style: const TextStyle(
                                color: Colors.redAccent, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // BC-2: Bill Calendar mini-card — next 3 upcoming financial events
              _BillCalendarMiniCard(
                  recurring: _allRecurring, debts: _upcomingDebts),

              // Recurring auto-log prompt card
              if (_overdueRecurring.isNotEmpty)
                _buildRecurringAutoLogCard(context),

              // NI-7: Recurring income due — special card
              Builder(builder: (ctx) {
                final incomeRecurring = _allRecurring.where((r) {
                  if ((r['is_expense'] as int? ?? 1) != 0) return false;
                  try {
                    final d = DateTime.parse(r['next_date'] as String);
                    return !d.isAfter(DateTime.now());
                  } catch (_) {
                    return false;
                  }
                }).toList();
                if (incomeRecurring.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                          color: Colors.green.withValues(alpha: 0.25)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.arrow_downward,
                                color: Colors.green, size: 16),
                            const SizedBox(width: 6),
                            const Text("Income due — log it now?",
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Colors.green)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: incomeRecurring.take(3).map((r) {
                            final amt = (r['amount'] as num).toDouble();
                            return ActionChip(
                              avatar: const Icon(Icons.add_circle_outline,
                                  size: 14, color: Colors.green),
                              label: Text(
                                  "${r['title']} ${CurrencyService.format(amt)}",
                                  style: const TextStyle(fontSize: 12)),
                              backgroundColor:
                                  Colors.green.withValues(alpha: 0.1),
                              side: BorderSide(
                                  color: Colors.green.withValues(alpha: 0.3)),
                              onPressed: () async {
                                await DBService.insertIncome({
                                  'title': r['title'],
                                  'amount': amt,
                                  'category': r['category'] ?? 'Salary',
                                  'date': DateTime.now()
                                      .toIso8601String()
                                      .substring(0, 10),
                                  'is_recurring': 1,
                                });
                                // Advance next_date
                                try {
                                  final current =
                                      DateTime.parse(r['next_date'] as String);
                                  final freq =
                                      r['frequency'] as String? ?? 'monthly';
                                  DateTime next;
                                  if (freq == 'weekly')
                                    next = current.add(const Duration(days: 7));
                                  else if (freq == 'daily')
                                    next = current.add(const Duration(days: 1));
                                  else {
                                    final nm = current.month == 12
                                        ? 1
                                        : current.month + 1;
                                    final ny = current.month == 12
                                        ? current.year + 1
                                        : current.year;
                                    final lastDay = DateTime(ny, nm + 1, 0).day;
                                    next = DateTime(
                                        ny, nm, current.day.clamp(1, lastDay));
                                  }
                                  await DBService.updateRecurring({
                                    ...r,
                                    'next_date':
                                        next.toIso8601String().substring(0, 10)
                                  });
                                } catch (_) {}
                                _loadData();
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                );
              }),

              // Wallet balances summary — only shown in income/wallet mode
              if (_incomeWalletMode) _buildWalletSummaryCard(context),

              // ── CONTEXTUAL ALERT CARDS ────────────────────────────────────
              // GROUP 2A: Tax deadline urgent card
              _buildTaxDeadlineCard(context),
              // GROUP 2B: Recurring due today/this week
              _buildRecurringDueChip(context),
              // GROUP 2C: Installment due within 3 days chip (FIX C)
              _buildInstallmentDueChip(context),
              // GROUP 2D: Fuel spike home card (FIX J)
              _buildFuelSpikeCard(context),
              // GROUP 2E: Early payoff opportunity (FIX K)
              ..._earlyPayoffOpportunities
                  .map((o) => _buildEarlyPayoffCard(context, o)),
              // GROUP 2F: High DTI warning (FIX L)
              _buildHighDtiCard(context),

              // ── FEATURE PORTALS (QUICK ACCESS) ────────────────────────────
              // Section: Quick Actions
              _buildSectionHeader(context, 'QUICK ACTIONS'),

              // Positioned right after My Wallets for true "quick access" UX
              _buildFeaturePortals(context),

              const SizedBox(height: 12),

              // Quick "Log Allowance" button — only in income/wallet mode
              if (_incomeWalletMode) _buildLogAllowanceButton(context),

              // 12B: Quick Income Log chip — shown when last income > 20 days ago
              if (_incomeWalletMode) _buildQuickIncomeChip(context),

              // Payday countdown / income prediction — shown when ≥2 income
              // entries exist and next expected date is within a reasonable window
              if (_incomeWalletMode && _showPaydayCountdown)
                _buildPaydayCountdownCard(context),
              // Safe-to-Spend — wallet balance minus reserved bills/goals/debts
              if (_incomeWalletMode && _showSafeToSpend)
                _buildSafeToSpendCard(context),

              // Logging streak mini-row — shown below Safe-to-Spend card
              FutureBuilder<int>(
                future: _streakFuture,
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return const Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Text('Loading...', style: TextStyle(fontSize: 13)),
                    );
                  }
                  final streak = snapshot.data!;
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      '🔥 $streak day streak',
                      style: const TextStyle(fontSize: 13),
                    ),
                  );
                },
              ),

              // Multi-period spending limits card — tappable, shown when any limit set
              _buildSpendingLimitCard(context),

              // (Legacy daily limit card removed — daily_limit migrated to
              //  multi-period spending limits system on first load after v2.9.61)

              // Subscription leak summary
              if (_showSubscriptions) _buildSubscriptionSummaryCard(context),

              // Subscription auto-detection prompt — only show if subscription summary is hidden
              // (avoids showing two subscription-related cards simultaneously)
              if (!_showSubscriptions && _recurringCandidates.isNotEmpty)
                _RecurringCandidateCard(
                  candidates: _recurringCandidates,
                  onDismissed: () => setState(() {}),
                ),

              // Quick-log chips (most frequent expenses)
              if (_showQuickLog && _quickLogItems.isNotEmpty)
                _buildQuickLogChips(context),

              // Spending streaks & badges (#13)
              if (_showBadges && _earnedBadges.isNotEmpty)
                _buildBadgesRow(context),

              // Daily mood check-in
              if (_showMoodHome) _MoodCheckInWidget(),

              // NI-6: "Done spending today" toggle
              _DoneSpendingToggle(),

              // WN-1: Untagged expenses prompt
              Builder(builder: (ctx) {
                final untagged = _expenses
                    .where((e) =>
                        e.isWant == null && e.date.startsWith(_currentMonth))
                    .length;
                if (untagged < 5) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border:
                          Border.all(color: cs.outline.withValues(alpha: 0.18)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.label_outline, color: cs.primary, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "$untagged expenses this month aren't tagged as Need or Want yet.",
                            style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurface.withValues(alpha: 0.75)),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.push(
                              ctx,
                              MaterialPageRoute(
                                  builder: (_) => const TransactionsScreen())),
                          style: TextButton.styleFrom(
                              foregroundColor: cs.primary,
                              padding: EdgeInsets.zero),
                          child: const Text("Tag now",
                              style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                );
              }),

              // GM-1: Daily Challenges card
              if (_showChallenges)
                _DailyChallengesWidget(
                  expenses: _expenses,
                  budgets: _budgets,
                  score: _score,
                  monthlyIncome: _monthlyIncome,
                  incomeWalletMode: _incomeWalletMode,
                ),

              // GM-7: Weekly Challenge card
              if (_showChallenges)
                _WeeklyChallengeWidget(
                  expenses: _expenses,
                  budgets: _budgets,
                  monthlyIncome: _monthlyIncome,
                ),

              // UX-4: Emergency fund prompt for users without one
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _goalsFuture,
                builder: (context, snap) {
                  final goals = snap.data ?? [];
                  final hasEmergencyFund = goals.any((g) =>
                      (g['name'] as String)
                          .toLowerCase()
                          .contains('emergency'));
                  if (hasEmergencyFund ||
                      goals.isEmpty &&
                          snap.connectionState != ConnectionState.done) {
                    return const SizedBox.shrink();
                  }
                  if (hasEmergencyFund) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: cs.outline.withValues(alpha: 0.15)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.shield_outlined,
                              color: cs.primary, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("No emergency fund yet",
                                    style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13)),
                                const Text(
                                    "A 3-month safety net protects you from unexpected expenses.",
                                    style: TextStyle(
                                        fontSize: 11, color: Colors.grey)),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const SavingsGoalsScreen())),
                            child: const Text("Start one"),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              // Government Contributions Mini Card
              _GovContributionsMiniCard(),

              // FEAT-002: Price Intelligence Alert Card
              _buildPriceAlertCard(context),

              if (_lastMonthTotal > 0 &&
                  _totalSpent > 0 &&
                  _lastMonthExpenseCount >= 5)
                Builder(builder: (ctx) {
                  final diff = _totalSpent - _lastMonthTotal;
                  final pct =
                      (diff / _lastMonthTotal * 100).abs().toStringAsFixed(0);
                  final isLess = diff < 0;
                  // Find top changed category
                  final currentMonth =
                      DateFormat('yyyy-MM').format(DateTime.now());
                  final catTotals = <String, double>{};
                  for (final e in _expenses) {
                    if (e.date.startsWith(currentMonth)) {
                      catTotals[e.category] =
                          (catTotals[e.category] ?? 0) + e.amount;
                    }
                  }
                  final topCat = catTotals.entries.isEmpty
                      ? null
                      : (catTotals.entries.toList()
                            ..sort((a, b) => b.value.compareTo(a.value)))
                          .first
                          .key;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: (isLess ? Colors.green : Colors.orange)
                            .withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: (isLess ? Colors.green : Colors.orange)
                                .withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        children: [
                          Icon(isLess ? Icons.trending_down : Icons.trending_up,
                              size: 16,
                              color: isLess ? Colors.green : Colors.orange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isLess
                                  ? "You're spending $pct% less than last month 👍${topCat != null ? ' — mostly on $topCat' : ''}"
                                  : "You're spending $pct% more than last month${topCat != null ? ' — mostly on $topCat' : ''}",
                              style: TextStyle(
                                  fontSize: 12,
                                  color: isLess
                                      ? Colors.green[700]
                                      : Colors.orange[700]),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),

              // Outlook card — tabbed Cash Flow + Prediction in one card
              // Only shown when at least one of the two is enabled
              _buildPriorityBanner(context),
              // Setup CTA for new users without income configured
              if (!_incomeWalletMode && _expenses.length < 5)
                _buildSetupCta(context),

              // ── Quick Stats + Streak — immediately visible after balance ──
              _buildQuickStatsCard(context),
              if (_loggingStreak >= 2) _buildStreakBadge(context),

              if (_showForecast || _showPrediction) _buildOutlookCard(context),

              if (_showForecast || _showPrediction) _buildOutlookCard(context),

              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        // Compute breakdown inline from already-loaded data
                        final currentMonth =
                            DateFormat('yyyy-MM').format(DateTime.now());
                        final thisMonthData = _expenses
                            .where((e) => e.date.startsWith(currentMonth))
                            .map((e) => {
                                  'amount': e.amount,
                                  'category': e.category,
                                  'date': e.date
                                })
                            .toList();
                        final breakdown = ScoreService.getBreakdown(
                          thisMonthData,
                          budgets: _budgets,
                          monthlyIncome: _incomeWalletMode ? _monthlyIncome : 0,
                          lightweightMode: !_incomeWalletMode,
                          spendingLimit: _spendingLimit,
                          spendingLimitPeriod: _spendingLimitPeriod,
                          spentInPeriod: _spentInPeriod,
                        );
                        showDialog(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: Row(
                              children: [
                                Expanded(
                                    child: Text(
                                        "Financial Health: $_score / 100")),
                                Text(
                                  _score >= 80
                                      ? "🏆"
                                      : _score >= 60
                                          ? "⭐"
                                          : "📉",
                                  style: const TextStyle(fontSize: 20),
                                ),
                              ],
                            ),
                            content: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Score classification label
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: (_score >= 80
                                              ? Colors.green
                                              : _score >= 60
                                                  ? Colors.orange
                                                  : Colors.red)
                                          .withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      _score >= 90
                                          ? "👑 Excellent — Elite financial habits"
                                          : _score >= 80
                                              ? "🏆 Great — Strong financial control"
                                              : _score >= 70
                                                  ? "⭐ Good — On the right track"
                                                  : _score >= 60
                                                      ? "🌱 Fair — Building momentum"
                                                      : "📉 Needs Work — Focus on core habits",
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: _score >= 80
                                            ? Colors.green[700]
                                            : _score >= 60
                                                ? Colors.orange[700]
                                                : Colors.red[700],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  // Top strength & weakness
                                  Builder(builder: (_) {
                                    if (breakdown.isEmpty)
                                      return const SizedBox.shrink();
                                    final sorted = [...breakdown]..sort(
                                        (a, b) => (b['points'] as int)
                                            .compareTo(a['points'] as int));
                                    final strongest = sorted.first;
                                    final weakest = sorted.last;
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(children: [
                                          const Text("✅ ",
                                              style: TextStyle(fontSize: 13)),
                                          Expanded(
                                              child: Text(
                                                  "Strength: ${strongest['reason']}",
                                                  style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Colors.green))),
                                        ]),
                                        const SizedBox(height: 4),
                                        Row(children: [
                                          const Text("⚠️ ",
                                              style: TextStyle(fontSize: 13)),
                                          Expanded(
                                              child: Text(
                                                  "Focus area: ${weakest['reason']}",
                                                  style: const TextStyle(
                                                      fontSize: 12,
                                                      color: Colors.orange))),
                                        ]),
                                        const Divider(height: 20),
                                      ],
                                    );
                                  }),
                                  // Component breakdown with labels and recommendations
                                  const Text("Score Breakdown",
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 10),
                                  ...breakdown.map((item) {
                                    final pts = item['points'] as int;
                                    const maxPts = 25;
                                    final pctFill =
                                        (pts / maxPts).clamp(0.0, 1.0);
                                    final barColor = pts >= 20
                                        ? Colors.green
                                        : pts >= 12
                                            ? Colors.orange
                                            : Colors.red;
                                    final String componentLabel = pts >= 20
                                        ? "Good"
                                        : pts >= 12
                                            ? "Fair"
                                            : "Needs Work";
                                    // Per-component recommendations
                                    final String rec = _componentRec(
                                        item['component'] as String? ?? '',
                                        pts,
                                        _incomeWalletMode);
                                    return Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(children: [
                                            Expanded(
                                                child: Text(
                                                    item['reason'] as String,
                                                    style: const TextStyle(
                                                        fontSize: 12))),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: barColor.withValues(
                                                      alpha: 0.13),
                                                  borderRadius:
                                                      BorderRadius.circular(5)),
                                              child: Text(componentLabel,
                                                  style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: barColor)),
                                            ),
                                            const SizedBox(width: 6),
                                            Text("$pts/$maxPts",
                                                style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.bold,
                                                    color: barColor)),
                                          ]),
                                          const SizedBox(height: 4),
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(3),
                                            child: LinearProgressIndicator(
                                                value: pctFill,
                                                minHeight: 5,
                                                backgroundColor:
                                                    Colors.grey[200],
                                                valueColor:
                                                    AlwaysStoppedAnimation(
                                                        barColor)),
                                          ),
                                          if (rec.isNotEmpty && pts < 20) ...[
                                            const SizedBox(height: 4),
                                            Text("💡 $rec",
                                                style: TextStyle(
                                                    fontSize: 10,
                                                    color: Colors.grey[600],
                                                    fontStyle:
                                                        FontStyle.italic)),
                                          ],
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: const Text("Got it")),
                              TextButton(
                                onPressed: () {
                                  Navigator.pop(context);
                                  widget.onNavigate(3);
                                },
                                child: const Text("Full Details →"),
                              ),
                            ],
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color:
                              Theme.of(context).colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text("Financial Health Score",
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondaryContainer
                                            .withValues(alpha: 0.7))),
                                const SizedBox(width: 2),
                                InfoButton(
                                  title: "Financial Health Score",
                                  body:
                                      "A score from 0–100 based on 4 equal components (25 pts each):\n\n"
                                      "1️⃣ Savings Rate — saving ≥20% of income?\n"
                                      "2️⃣ Overspend Control — days within daily budget?\n"
                                      "3️⃣ Budget Adherence — % of budgets on track?\n"
                                      "4️⃣ Logging Consistency — logging regularly?\n\n"
                                      "🟢 80–100 = Good  🟡 60–79 = Fair  🔴 <60 = Needs Attention\n\n"
                                      "Tap this card to see the breakdown with progress bars for each component.",
                                  size: 13,
                                ),
                              ],
                            ),
                            Text(
                              "Financial outcomes score — see Management Score in Analytics.",
                              style: TextStyle(
                                  fontSize: 10,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSecondaryContainer
                                      .withValues(alpha: 0.5)),
                            ),
                            const SizedBox(height: 4),
                            // Show "–/100 (new month)" when no expenses yet this month
                            Builder(builder: (context) {
                              final noDataThisMonth = _expenses
                                  .where(
                                      (e) => e.date.startsWith(_currentMonth))
                                  .isEmpty;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    noDataThisMonth
                                        ? '— / 100'
                                        : '$_score / 100',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 18,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondaryContainer),
                                  ),
                                  if (noDataThisMonth && _prevScore > 0)
                                    Text(
                                      'Last month: $_prevScore — log expenses to start October!',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSecondaryContainer
                                              .withValues(alpha: 0.65)),
                                    ),
                                ],
                              );
                            }),
                            Row(
                              children: [
                                Text(_scoreLabel(_score),
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondaryContainer)),
                                const SizedBox(width: 6),
                                // Score trend vs last week
                                FutureBuilder<int>(
                                  future: _scoreTrendFuture,
                                  builder: (_, snap) {
                                    final diff = snap.data ?? 0;
                                    if (diff == 0)
                                      return const SizedBox.shrink();
                                    final up = diff > 0;
                                    return Text(
                                      '${up ? '↑' : '↓'}${diff.abs()} this month',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color:
                                              up ? Colors.green : Colors.red),
                                    );
                                  },
                                ),
                              ],
                            ),
                            // BT-2: Show decay indicator when active
                            FutureBuilder<int>(
                              future: _decayDaysFuture,
                              builder: (_, snap) {
                                final days = snap.data ?? 0;
                                if (days <= 0) return const SizedBox.shrink();
                                return Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    "⚠️ −${days * 5}pts: budget exceeded $days day${days == 1 ? '' : 's'}",
                                    style: const TextStyle(
                                        fontSize: 10,
                                        color: Colors.orange,
                                        fontWeight: FontWeight.w500),
                                    textAlign: TextAlign.center,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 6),
                            // Peso mascot — mood reflects current FHS score
                            if (_score > 0)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _score >= 90
                                          ? Colors.green
                                          : _score >= 70
                                              ? const Color(0xFF4CAF50)
                                              : _score >= 50
                                                  ? Colors.orange
                                                  : Colors.red,
                                      width: 2.5,
                                    ),
                                  ),
                                  child: PesoMascot(
                                    size: 40,
                                    mood: _score >= 90
                                        ? PesoMood.proud
                                        : _score >= 70
                                            ? PesoMood.happy
                                            : _score >= 50
                                                ? PesoMood.neutral
                                                : PesoMood.worried,
                                    tapMood: PesoMood.winking,
                                    onDoubleTap: () {
                                      PesoSoundService.playCelebrate();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                        behavior: SnackBarBehavior.floating,
                                        duration: const Duration(seconds: 4),
                                        content: Text(_score >= 70
                                            ? 'FHS: $_score/100 🏆 Keep it up!'
                                            : 'FHS: $_score/100 — ask me for tips! 💬'),
                                      ));
                                    },
                                    onLongPress: () => widget.onNavigate(2),
                                  ),
                                ),
                              ),
                            // BF-2: Plain-language score narrative
                            if (_scoreNarrative.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  _scoreNarrative,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondaryContainer
                                        .withValues(alpha: 0.75),
                                    height: 1.35,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                            // "Explain My Score" shortcut — navigates to Peso tab
                            GestureDetector(
                              onTap: () => widget.onNavigate(2),
                              child: Text(
                                "💬 Ask Peso to explain my score →",
                                style: TextStyle(
                                    fontSize: 10,
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    decoration: TextDecoration.underline),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const BudgetScreen()))
                          .then((_) => _loadData()),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Budgets",
                                style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer
                                        .withValues(alpha: 0.7))),
                            const SizedBox(height: 4),
                            Text("${_budgets.length} set",
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 18,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer)),
                            Text("Tap to manage",
                                style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimaryContainer)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // ── FMS STRIP — Financial Management Score ────────────────────
              // Compact strip below FHS+Budget row so both scores are visible
              // on the home screen. Tapping navigates to Profile for full
              // breakdown. Research: Khazneh (2026) / AccountaPal — management
              // behavior score should be co-located with health outcome score.
              FutureBuilder<Map<String, dynamic>>(
                future: _fmsFuture,
                builder: (ctx, snap) {
                  if (!snap.hasData) return const SizedBox.shrink();
                  final fms = snap.data!;
                  final fmsScore = fms['score'] as int;
                  final fmsLabel = fms['label'] as String;
                  final fmsColor = fmsScore >= 85
                      ? Colors.purple
                      : fmsScore >= 70
                          ? Colors.blue
                          : fmsScore >= 50
                              ? Colors.teal
                              : Colors.grey;
                  return GestureDetector(
                    onTap: () {
                      // Signal ProfileScreen to scroll to FMS section
                      ProfileScreen.scrollToFMS = true;
                      widget.onNavigate(3); // 3 = Profile tab
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: fmsColor.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border:
                            Border.all(color: fmsColor.withValues(alpha: 0.18)),
                      ),
                      child: Row(children: [
                        Icon(Icons.manage_accounts_outlined,
                            size: 15, color: fmsColor.withValues(alpha: 0.7)),
                        const SizedBox(width: 6),
                        Text('Management Score',
                            style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(ctx)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.6))),
                        const SizedBox(width: 8),
                        Text('$fmsScore / 100',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: fmsColor)),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: fmsColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(fmsLabel,
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: fmsColor)),
                        ),
                        const Spacer(),
                        Text('See breakdown →',
                            style: TextStyle(
                                fontSize: 10,
                                color: Theme.of(ctx).colorScheme.primary,
                                decoration: TextDecoration.underline)),
                      ]),
                    ),
                  );
                },
              ),

              const SizedBox(height: 12),

              // ── FEATURE #3: EXPENSE LOGGING STREAK COUNTER ─────────────────
              FutureBuilder<int>(
                future: _loggingStreakFuture,
                builder: (context, snapshot) {
                  final streak = snapshot.data ?? 0;
                  if (streak == 0) return const SizedBox.shrink();

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.orange.withValues(alpha: 0.15),
                            Colors.deepOrange.withValues(alpha: 0.10),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Colors.orange.withValues(alpha: 0.3),
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.local_fire_department,
                              color: Colors.deepOrange,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      "Logging Streak",
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const InfoButton(
                                      title: "Logging Streak",
                                      body:
                                          "Your current streak of consecutive days with logged expenses.\n\n"
                                          "• Keep logging daily to maintain your streak\n"
                                          "• Streaks help build consistent tracking habits\n"
                                          "• Missing a day resets the counter\n\n"
                                          "Consistency is key to financial awareness!",
                                      size: 13,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  "$streak day${streak == 1 ? '' : 's'} and counting! 🔥",
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Colors.deepOrange[800],
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            "$streak",
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.bold,
                              color: Colors.deepOrange,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              // Spending Personality card
              Builder(builder: (ctx) {
                final expenseData = _expenses
                    .where((e) => e.date.startsWith(_currentMonth))
                    .map((e) => {
                          'category': e.category,
                          'amount': e.amount,
                          'is_want': e.isWant == true ? 1 : 0,
                        })
                    .toList();
                final personality = ScoreService.getSpendingPersonality(
                  expenses: expenseData,
                  monthlyIncome: _monthlyIncome,
                  totalSpent: _totalSpent,
                );
                final cs = Theme.of(ctx).colorScheme;
                return Card(
                  elevation: 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: InkWell(
                    onTap: () => ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(
                          "${personality.$2}\n${personality.$3}",
                          style: const TextStyle(fontSize: 12),
                        ),
                        duration: const Duration(seconds: 3),
                      ),
                    ),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Text(personality.$1,
                              style: const TextStyle(fontSize: 24)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(personality.$2,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold)),
                                Text(personality.$3,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            cs.onSurface.withValues(alpha: 0.7),
                                        height: 1.3)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(Icons.info_outline,
                              size: 18,
                              color: cs.onSurface.withValues(alpha: 0.5)),
                        ],
                      ),
                    ),
                  ),
                );
              }),

              const SizedBox(height: 12),

              // Weekly Category Summary — "how much on each vs usual this week"
              _WeeklyCategoryCard(expenses: _expenses),

              const SizedBox(height: 12),

              // Day-in-Review card — only after 6pm
              if (DateTime.now().hour >= 18) _buildDayInReviewCard(context),

              // AI Insights
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome,
                            color: Theme.of(context).colorScheme.primary,
                            size: 16),
                        SizedBox(width: 6),
                        Text("AI Insights",
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        SizedBox(width: 4),
                        InfoButton(
                          title: "AI Insights",
                          body:
                              "The AI analyzes your spending patterns and generates a brief summary of your financial behavior this month.\n\n"
                              "It only refreshes when your expense count changes — so it won't use up your daily AI limit unnecessarily.",
                          size: 13,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _loadingInsight
                        ? const Row(children: [
                            SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2)),
                            SizedBox(width: 8),
                            Text("Analyzing...",
                                style: TextStyle(color: Colors.grey)),
                          ])
                        : MarkdownBody(
                            data: _insight,
                            styleSheet: MarkdownStyleSheet(
                              p: const TextStyle(height: 1.5),
                              strong:
                                  const TextStyle(fontWeight: FontWeight.bold),
                              listBullet: const TextStyle(height: 1.5),
                            ),
                          ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // NI-1: "Where did my money go?" focused AI card
              if (_expenses.isNotEmpty && _monthlyIncome > 0)
                _WhereDidMoneyGoCard(
                  expenses: _expenses,
                  monthlyIncome: _monthlyIncome,
                  currentMonth: _currentMonth,
                ),

              // Quick Actions removed — use the + FAB button instead

              const SizedBox(height: 12),

              // Section: Goals & Tracking
              _buildSectionHeader(context, 'GOALS & TRACKING'),

              // ── N2: GOALS TIMELINE ────────────────────────────────────────
              const _GoalsTimelineCard(),

              // ── MONTHLY WRAPPED (first 3 days of month) ────────────────────
              if (_showMonthlyRecap) const _MonthlyWrappedCard(),

              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Text("Recent Transactions",
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 4),
                      InfoButton(
                        title: "Recent Transactions",
                        body: "Shows your 10 most recent expenses.\n\n"
                            "• Tap any transaction to edit it\n"
                            "• Swipe or use the ⋮ menu to delete\n"
                            "• Tap 'See All' to view, search, and filter your full history\n"
                            "• Long-press to select multiple transactions",
                        size: 13,
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const TransactionsScreen()))
                        .then((_) => _loadData()),
                    child: const Text("See All"),
                  ),
                ],
              ),

              _expenses.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Column(
                          children: [
                            PesoMascot.withSpeech(
                              size: 72,
                              mood: PesoMood.thinking,
                              text:
                                  "Wala pa akong makita!\nSabi mo kanina kumain ka — i-log mo! 😄",
                            ),
                            const SizedBox(height: 16),
                            const Text("No expenses recorded yet",
                                style: TextStyle(
                                    color: Colors.grey,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500)),
                            const SizedBox(height: 6),
                            const Text(
                                "Just type what you spent — Peso will handle the rest.",
                                style:
                                    TextStyle(color: Colors.grey, fontSize: 12),
                                textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              // ignore: prefer_const_constructors
                              icon: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: PesoMascot(
                                      size: 16, mood: PesoMood.happy)),
                              label: const Text("Talk to Peso"),
                              style: ElevatedButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(20)),
                              ),
                              onPressed: () => widget.onNavigate(2),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _expenses.length > 10 ? 10 : _expenses.length,
                      itemBuilder: (_, i) => ExpenseTile(
                        expense: _expenses[i],
                        onEdit: () => _editExpense(_expenses[i]),
                        onDelete: () => _deleteExpense(_expenses[i].id!),
                        onLongPress: () =>
                            _showQuickEditSheet(context, _expenses[i]),
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── MOOD CHECK-IN WIDGET ──────────────────────────────────────────────────────
/// Daily mood check-in — one tap, 1–5 scale.
/// Stored in mood_log table. Used for mood-spend correlation in analytics.
class _MoodCheckInWidget extends StatefulWidget {
  @override
  State<_MoodCheckInWidget> createState() => _MoodCheckInWidgetState();
}

class _MoodCheckInWidgetState extends State<_MoodCheckInWidget> {
  int? _todayMood;
  bool _loading = true;
  bool _enabled = true;

  static const _emojis = ['😞', '😕', '😐', '🙂', '😄'];
  static const _labels = ['Rough', 'Low', 'Okay', 'Good', 'Great'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // mood_checkin_enabled merged into show_mood_home — read unified key
    final enabled = (await DBService.getSetting('show_mood_home')) != 'false';
    final entry = await DBService.getTodayMood();
    if (mounted) {
      setState(() {
        _enabled = enabled;
        _todayMood = entry != null ? entry['mood_score'] as int : null;
        _loading = false;
      });
    }
  }

  Future<void> _setMood(int score) async {
    // UD-7: Optional note field when logging mood
    String? note;
    if (mounted) {
      final noteCtrl = TextEditingController();
      await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title:
              Text("${['😞', '😕', '😐', '🙂', '😄'][score - 1]} Mood logged"),
          content: TextField(
            controller: noteCtrl,
            autofocus: false,
            maxLength: 80,
            decoration: const InputDecoration(
              hintText: "What's going on? (optional)",
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Skip"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Save"),
            ),
          ],
        ),
      );
      note = noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim();
    }
    await DBService.saveMood(score, note: note);
    if (mounted) setState(() => _todayMood = score);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || !_enabled) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outline.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text("How are you feeling today?",
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(width: 4),
                const InfoButton(
                  title: "Daily Mood Check-In",
                  body:
                      "Tap an emoji to log your mood for today. One entry per day.\n\n"
                      "After 5+ days of logging, the Analytics screen shows a Mood & Spending correlation — revealing whether you spend more on stressed or low-mood days.\n\n"
                      "Your mood data is private and stored locally only.",
                  size: 13,
                ),
                const Spacer(),
                if (_todayMood != null)
                  Text(
                    "${_emojis[_todayMood! - 1]} ${_labels[_todayMood! - 1]}",
                    style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withValues(alpha: 0.5)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(5, (i) {
                final score = i + 1;
                final selected = _todayMood == score;
                return GestureDetector(
                  onTap: () => _setMood(score),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected
                          ? cs.primary.withValues(alpha: 0.15)
                          : Colors.transparent,
                      border: selected
                          ? Border.all(color: cs.primary, width: 2)
                          : null,
                    ),
                    child: Center(
                      child: Text(
                        _emojis[i],
                        style: TextStyle(fontSize: selected ? 22 : 18),
                      ),
                    ),
                  ),
                );
              }),
            ),
            if (_todayMood != null) ...[
              const SizedBox(height: 6),
              Text(
                "Mood logged ✓ — we'll correlate this with your spending patterns over time.",
                style: TextStyle(
                    fontSize: 11, color: cs.onSurface.withValues(alpha: 0.45)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── BILL CALENDAR MINI-CARD ───────────────────────────────────────────────────
/// BC-2: Shows next 3 upcoming financial events on the home screen.
/// Tapping navigates to the full Bill Calendar.
class _BillCalendarMiniCard extends StatelessWidget {
  final List<Map<String, dynamic>> recurring;
  final List<Map<String, dynamic>> debts;

  const _BillCalendarMiniCard({
    required this.recurring,
    required this.debts,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final cs = Theme.of(context).colorScheme;

    // Collect upcoming events (next 14 days)
    final events = <Map<String, dynamic>>[];

    for (final r in recurring) {
      try {
        final d = DateTime.parse(r['next_date'] as String);
        final diff = d.difference(now).inDays;
        if (diff >= 0 && diff <= 14) {
          events.add({
            'title': r['title'],
            'date': r['next_date'],
            'diff': diff,
            'type': (r['is_expense'] as int? ?? 1) == 1 ? 'bill' : 'income',
            'amount': (r['amount'] as num).toDouble(),
          });
        }
      } catch (_) {}
    }

    for (final d in debts) {
      final due = d['due_date'] as String?;
      if (due == null) continue;
      try {
        final dDate = DateTime.parse(due);
        final diff = dDate.difference(now).inDays;
        if (diff >= 0 && diff <= 14) {
          final remaining = (d['amount'] as num) - (d['paid_amount'] as num);
          if (remaining > 0) {
            events.add({
              'title': '${d['title']} (${d['person']})',
              'date': due,
              'diff': diff,
              'type': 'debt',
              'amount': remaining.toDouble(),
            });
          }
        }
      } catch (_) {}
    }

    if (events.isEmpty) return const SizedBox.shrink();

    events.sort((a, b) => (a['diff'] as int).compareTo(b['diff'] as int));
    final top3 = events.take(3).toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const BillCalendarScreen())),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.outline.withValues(alpha: 0.15)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.calendar_month_outlined, size: 15),
                  const SizedBox(width: 6),
                  const Text("Upcoming",
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const Spacer(),
                  Text("View calendar →",
                      style: TextStyle(fontSize: 11, color: cs.primary)),
                ],
              ),
              const SizedBox(height: 8),
              ...top3.map((e) {
                final diff = e['diff'] as int;
                final label = diff == 0
                    ? "Today"
                    : diff == 1
                        ? "Tomorrow"
                        : "In $diff days";
                final typeColor = e['type'] == 'income'
                    ? Colors.green
                    : e['type'] == 'debt'
                        ? Colors.red
                        : Colors.orange;
                final typeIcon = e['type'] == 'income'
                    ? Icons.arrow_downward
                    : e['type'] == 'debt'
                        ? Icons.handshake_outlined
                        : Icons.repeat;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(
                    children: [
                      Icon(typeIcon, size: 13, color: typeColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(e['title'] as String,
                            style: const TextStyle(fontSize: 12),
                            overflow: TextOverflow.ellipsis),
                      ),
                      Text(
                        "${CurrencyService.format(e['amount'] as double)}  ·  $label",
                        style: TextStyle(
                            fontSize: 11,
                            color: diff == 0
                                ? typeColor
                                : cs.onSurface.withValues(alpha: 0.5)),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

// ── DAILY CHALLENGES WIDGET (GM-1) ───────────────────────────────────────────
// ── WEEKLY CATEGORY SUMMARY ─────────────────────────────────────────────────
/// Shows each category's spending THIS week vs the 4-week average.
/// Labels each as High / Normal / Low with color coding.
/// Gives users actionable insight: "you're spending more on Food than usual this week."
class _WeeklyCategoryCard extends StatelessWidget {
  final List<dynamic> expenses;

  const _WeeklyCategoryCard({required this.expenses});

  static const _catIcons = <String, IconData>{
    'Food': Icons.restaurant_outlined,
    'Transportation': Icons.directions_bus_outlined,
    'Shopping': Icons.shopping_bag_outlined,
    'Entertainment': Icons.sports_esports_outlined,
    'Bills': Icons.receipt_long_outlined,
    'Health': Icons.favorite_border,
    'Education': Icons.school_outlined,
    'Gaming': Icons.videogame_asset_outlined,
    'Personal Care': Icons.spa_outlined,
    'Clothing': Icons.checkroom_outlined,
    'Gifts': Icons.card_giftcard_outlined,
    'Travel': Icons.flight_outlined,
    'Pets': Icons.pets_outlined,
    'Others': Icons.more_horiz,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();

    // This week: Mon–Sun of current week
    final weekStart = now.subtract(Duration(days: now.weekday - 1));
    final weekStartStr = weekStart.toIso8601String().substring(0, 10);
    final todayStr = now.toIso8601String().substring(0, 10);

    // This week's expenses
    final thisWeek = <String, double>{};
    for (final e in expenses) {
      final date = (e.date as String).substring(0, 10);
      if (date.compareTo(weekStartStr) >= 0 && date.compareTo(todayStr) <= 0) {
        thisWeek[e.category] = (thisWeek[e.category] ?? 0) + e.amount;
      }
    }

    if (thisWeek.isEmpty) return const SizedBox.shrink();

    // Past 4 complete weeks average per category
    final weeklyAvg = <String, double>{};
    for (int w = 1; w <= 4; w++) {
      final wStart = weekStart.subtract(Duration(days: 7 * w));
      final wEnd = wStart.add(const Duration(days: 6));
      final wStartStr = wStart.toIso8601String().substring(0, 10);
      final wEndStr = wEnd.toIso8601String().substring(0, 10);
      for (final e in expenses) {
        final date = (e.date as String).substring(0, 10);
        if (date.compareTo(wStartStr) >= 0 && date.compareTo(wEndStr) <= 0) {
          weeklyAvg[e.category] = (weeklyAvg[e.category] ?? 0) + e.amount / 4;
        }
      }
    }

    // Only show categories that appear this week
    final cats = thisWeek.keys.toList()
      ..sort((a, b) => thisWeek[b]!.compareTo(thisWeek[a]!));

    if (cats.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bar_chart_outlined,
                    size: 15, color: cs.onSurface.withValues(alpha: 0.55)),
                const SizedBox(width: 6),
                Text("This Week by Category",
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface.withValues(alpha: 0.55))),
                const SizedBox(width: 4),
                InfoButton(
                  title: "Weekly Category Summary",
                  body:
                      "Shows how much you spent in each category THIS week compared to your usual weekly average.\n\n"
                      "🔴 HIGH — more than 130% of your usual\n"
                      "🟡 NORMAL — 70–130% of your usual\n"
                      "🟢 LOW — less than 70% of your usual\n\n"
                      "Use this to spot categories where you're overspending before the month ends.",
                  size: 13,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...cats.take(5).map((cat) {
              final thisAmt = thisWeek[cat] ?? 0;
              final avgAmt = weeklyAvg[cat] ?? 0;
              final ratio = avgAmt > 0 ? thisAmt / avgAmt : -1.0;

              // Determine label, color, description
              final String label;
              final Color labelColor;
              final String tip;

              if (ratio < 0 || avgAmt < 10) {
                // No history — just show amount, no label
                label = 'New';
                labelColor = cs.onSurface.withValues(alpha: 0.4);
                tip = 'No past data yet';
              } else if (ratio > 1.30) {
                label = '↑ High';
                labelColor = Colors.red;
                tip =
                    '${(ratio * 100 - 100).toStringAsFixed(0)}% above your usual';
              } else if (ratio < 0.70) {
                label = '↓ Low';
                labelColor = Colors.green;
                tip =
                    '${(100 - ratio * 100).toStringAsFixed(0)}% below your usual';
              } else {
                label = '→ Normal';
                labelColor = Colors.orange.shade700;
                tip = 'Typical week for $cat';
              }

              final icon = _catIcons[cat] ?? Icons.category_outlined;

              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: [
                    Icon(icon,
                        size: 15, color: cs.onSurface.withValues(alpha: 0.55)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(cat,
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.8))),
                    ),
                    Text(CurrencyService.format(thisAmt),
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: labelColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Tooltip(
                        message: tip,
                        child: Text(label,
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: labelColor)),
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (cats.length > 5)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('+${cats.length - 5} more categories this week',
                    style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurface.withValues(alpha: 0.4))),
              ),
          ],
        ),
      ),
    );
  }
}

// ── DAILY CHALLENGES WIDGET ──────────────────────────────────────────────────
class _DailyChallengesWidget extends StatefulWidget {
  final List<Expense> expenses;
  final List<Budget> budgets;
  final int score;
  final double monthlyIncome;
  final bool incomeWalletMode;

  const _DailyChallengesWidget({
    required this.expenses,
    required this.budgets,
    required this.score,
    required this.monthlyIncome,
    this.incomeWalletMode = true,
  });

  @override
  State<_DailyChallengesWidget> createState() => _DailyChallengesWidgetState();
}

class _DailyChallengesWidgetState extends State<_DailyChallengesWidget> {
  int _streak = 0;

  @override
  void initState() {
    super.initState();
    _computeStreak();
  }

  Future<void> _computeStreak() async {
    // Count consecutive days with at least 1 expense logged
    final now = DateTime.now();
    int streak = 0;
    for (int d = 1; d <= 60; d++) {
      final checkDate = DateTime(now.year, now.month, now.day - d)
          .toIso8601String()
          .substring(0, 10);
      if (widget.expenses.any((e) => e.date == checkDate)) {
        streak++;
      } else {
        break;
      }
    }
    if (mounted) setState(() => _streak = streak);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final dayOfWeek = DateTime.now().weekday; // 1=Mon, 7=Sun

    // ── BUILD CHALLENGE POOL (varies by day) ──────────────────
    final hasLoggedToday = widget.expenses.any((e) => e.date == today);
    final todayExpenses =
        widget.expenses.where((e) => e.date == today).toList();
    final todaySpent = todayExpenses.fold(0.0, (s, e) => s + e.amount);
    final dailyBudget =
        widget.monthlyIncome > 0 ? widget.monthlyIncome / 30 : 0.0;
    final underBudgetToday = dailyBudget > 0 && todaySpent <= dailyBudget;
    final hasNeedToday = todayExpenses.any((e) => e.isWant != true);
    final hasWantToday = todayExpenses.any((e) => e.isWant == true);
    final loggedMultiple = todayExpenses.length >= 3;

    // All possible challenges — 4 shown per day based on day-of-week rotation
    final allChallenges = <Map<String, dynamic>>[
      {
        'title': 'Log an expense today',
        'done': hasLoggedToday,
        'icon': Icons.receipt_outlined,
        'color': Colors.blue
      },
      {
        'title': dailyBudget > 0
            ? 'Stay under ${CurrencyService.format(dailyBudget)} today'
            : 'Set income to unlock',
        'done': underBudgetToday && dailyBudget > 0,
        'icon': Icons.savings_outlined,
        'color': Colors.green,
        'requiresIncome': true, // hidden in Lightweight mode
      },
      {
        'title': 'Log a Need expense',
        'done': hasNeedToday,
        'icon': Icons.check_circle_outline,
        'color': Colors.teal
      },
      {
        'title': 'Log 3+ expenses today',
        'done': loggedMultiple,
        'icon': Icons.format_list_numbered,
        'color': Colors.indigo
      },
      {
        'title': 'Avoid Want spending today',
        'done': hasLoggedToday && !hasWantToday,
        'icon': Icons.shield_outlined,
        'color': Colors.orange
      },
      {
        'title': 'Check your Health Score',
        'done': widget.score > 0,
        'icon': Icons.monitor_heart_outlined,
        'color': Colors.purple
      },
      {
        'title': 'Update your wallet balance',
        'done': false, // can't easily check this without DB call
        'icon': Icons.account_balance_wallet,
        'color': Colors.green,
        'requiresIncome': true, // hidden in Lightweight mode
      },
      {
        'title': 'Spend only on Needs today',
        'done': hasLoggedToday && hasNeedToday && !hasWantToday,
        'icon': Icons.verified_outlined,
        'color': Colors.teal
      },
      {
        'title': 'Keep total under ₱200 today',
        'done': hasLoggedToday && todaySpent <= 200,
        'icon': Icons.money_off,
        'color': Colors.amber
      },
      {
        'title': 'Log before noon',
        'done': todayExpenses.any((e) {
          try {
            final h = int.parse(e.time?.substring(0, 2) ?? '99');
            return h < 12;
          } catch (_) {
            return false;
          }
        }),
        'icon': Icons.wb_sunny_outlined,
        'color': Colors.orange
      },
    ];

    // Filter out income/wallet quests when user is in Lightweight mode
    // (income_wallet_mode = false) — they can't be completed without income tracking.
    final availableChallenges = widget.incomeWalletMode
        ? allChallenges
        : allChallenges.where((c) => c['requiresIncome'] != true).toList();

    // Pick 4 challenges based on day rotation (deterministic per day)
    final seed = dayOfWeek + DateTime.now().day;
    final indices = <int>[];
    for (int i = 0; i < availableChallenges.length && indices.length < 4; i++) {
      indices.add((seed + i) % availableChallenges.length);
    }
    final challenges = indices.map((i) => availableChallenges[i]).toList();

    final doneCount = challenges.where((c) => c['done'] == true).length;
    final allDone = doneCount == challenges.length;
    final progress = challenges.isEmpty ? 0.0 : doneCount / challenges.length;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: allDone
              ? Colors.green.withValues(alpha: 0.08)
              : cs.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: allDone
                ? Colors.green.withValues(alpha: 0.3)
                : cs.outline.withValues(alpha: 0.15),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text("Daily Quests",
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(width: 4),
                // BF-9: Contextual explanation for Daily Quests
                const InfoButton(
                  title: 'Daily Quests',
                  body:
                      'Daily Quests are small financial challenges that reset each day. '
                      'Completing them builds good money habits over time.\n\n'
                      'The counter shows how many you\'ve completed today (e.g. 2 / 4).\n\n'
                      'Examples: "Log before noon", "Keep total under ₱200 today", '
                      '"Spend only on Needs today". Quests rotate based on your spending patterns.',
                  size: 13,
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: allDone
                        ? Colors.green.withValues(alpha: 0.15)
                        : cs.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    "$doneCount / ${challenges.length}",
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: allDone ? Colors.green : cs.primary),
                  ),
                ),
                const Spacer(),
                if (_streak > 0)
                  GestureDetector(
                    onTap: () => showDialog(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('🔥 Score Streak'),
                        content: Text(
                          'Your score streak is the number of consecutive days your '
                          'Financial Health Score was 60 or above (Fair or better).\n\n'
                          'Current streak: $_streak day${_streak == 1 ? '' : 's'}.\n\n'
                          'A streak breaks the moment your score drops below 60. '
                          'Keep logging and staying on budget to maintain it.',
                        ),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Got it'))
                        ],
                      ),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        "🔥 $_streak day streak",
                        style: const TextStyle(
                            fontSize: 10,
                            color: Colors.orange,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            // Progress bar
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: cs.outline.withValues(alpha: 0.1),
                valueColor:
                    AlwaysStoppedAnimation(allDone ? Colors.green : cs.primary),
              ),
            ),
            const SizedBox(height: 10),
            if (allDone)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    "🎉 All quests complete! Great job today.",
                    style: TextStyle(
                        fontSize: 12,
                        color: Colors.green[700],
                        fontWeight: FontWeight.w500),
                  ),
                ),
              )
            else
              ...challenges.map((c) {
                final done = c['done'] as bool;
                final color = c['color'] as Color;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        done
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 18,
                        color: done ? Colors.green : Colors.grey[400],
                      ),
                      const SizedBox(width: 8),
                      Icon(c['icon'] as IconData,
                          size: 14, color: done ? Colors.green : color),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          c['title'] as String,
                          style: TextStyle(
                            fontSize: 12,
                            color: done
                                ? Colors.green
                                : cs.onSurface.withValues(alpha: 0.7),
                            decoration:
                                done ? TextDecoration.lineThrough : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

// ── WHERE DID MY MONEY GO CARD (NI-1) ────────────────────────────────────────
class _WhereDidMoneyGoCard extends StatelessWidget {
  final List<Expense> expenses;
  final double monthlyIncome;
  final String currentMonth;

  const _WhereDidMoneyGoCard({
    required this.expenses,
    required this.monthlyIncome,
    required this.currentMonth,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final thisMonth =
        expenses.where((e) => e.date.startsWith(currentMonth)).toList();
    if (thisMonth.isEmpty) return const SizedBox.shrink();

    final total = thisMonth.fold(0.0, (s, e) => s + e.amount);
    final catTotals = <String, double>{};
    for (final e in thisMonth) {
      catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
    }
    final topCat = catTotals.entries.isEmpty
        ? null
        : (catTotals.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first;
    final savingsPct = monthlyIncome > 0
        ? ((monthlyIncome - total) / monthlyIncome * 100).clamp(0.0, 100.0)
        : 0.0;

    String summary;
    if (topCat != null) {
      final topPct = (topCat.value / total * 100).toStringAsFixed(0);
      summary = "You've spent ${CurrencyService.format(total)} this month. "
          "$topPct% went to ${topCat.key}.";
      if (savingsPct >= 20) {
        summary +=
            " You're saving ${savingsPct.toStringAsFixed(0)}% — on track! ✓";
      } else if (savingsPct > 0) {
        summary +=
            " Savings rate: ${savingsPct.toStringAsFixed(0)}% (target: 20%).";
      } else {
        summary += " Spending exceeds income this month.";
      }
    } else {
      summary = "No expenses this month yet.";
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: cs.primary.withValues(alpha: 0.10),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lightbulb_outline, color: cs.primary, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                summary,
                style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: cs.onSurface.withValues(alpha: 0.8)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── DONE SPENDING TODAY TOGGLE (NI-6) ────────────────────────────────────────
class _DoneSpendingToggle extends StatefulWidget {
  @override
  State<_DoneSpendingToggle> createState() => _DoneSpendingToggleState();
}

class _DoneSpendingToggleState extends State<_DoneSpendingToggle> {
  bool _isDone = false;
  bool _loading = true;
  static const _key = 'done_spending_today';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final val = await DBService.getSetting(_key);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (mounted)
      setState(() {
        _isDone = val == today;
        _loading = false;
      });
  }

  Future<void> _toggle() async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (_isDone) {
      await DBService.setSetting(_key, '');
      setState(() => _isDone = false);
    } else {
      await DBService.setSetting(_key, today);
      setState(() => _isDone = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: _toggle,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _isDone
                ? Colors.green.withValues(alpha: 0.10)
                : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: _isDone
                    ? Colors.green.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Icon(
                _isDone ? Icons.check_circle : Icons.radio_button_unchecked,
                color: _isDone ? Colors.green : Colors.grey,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isDone
                          ? "Done spending for today ✓"
                          : "Done spending for today?",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _isDone ? Colors.green : null,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const InfoButton(
                      title: "Done Spending Today",
                      body:
                          "Tap to mark that you're done spending for the day.\n\n"
                          "Why it matters: SmartSpend only scores logged days. If you stop spending but forget to log anything, the app may think you had an incomplete day.\n\n"
                          "Toggling this on signals a clean, complete day — which counts positively toward your Logging Consistency score.\n\n"
                          "You'll get a gentle reminder if you log more expenses after toggling it on.",
                      size: 12,
                    ),
                    Text(
                      _isDone
                          ? "You'll get a reminder if you log more expenses today"
                          : "Tap to commit — helps build spending discipline",
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── WEEKLY CHALLENGE WIDGET (GM-7) ───────────────────────────────────────────
class _WeeklyChallengeWidget extends StatefulWidget {
  final List<Expense> expenses;
  final List<Budget> budgets;
  final double monthlyIncome;

  const _WeeklyChallengeWidget({
    required this.expenses,
    required this.budgets,
    required this.monthlyIncome,
  });

  @override
  State<_WeeklyChallengeWidget> createState() => _WeeklyChallengeWidgetState();
}

class _WeeklyChallengeWidgetState extends State<_WeeklyChallengeWidget> {
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _checkDismissed();
  }

  Future<void> _checkDismissed() async {
    final now = DateTime.now();
    final weekKey = _isoWeekKey(now);
    final val = await DBService.getSetting('weekly_challenge_dismissed');
    if (mounted) setState(() => _dismissed = val == weekKey);
  }

  Future<void> _dismiss() async {
    final now = DateTime.now();
    final weekKey = _isoWeekKey(now);
    await DBService.setSetting('weekly_challenge_dismissed', weekKey);
    if (mounted) setState(() => _dismissed = true);
  }

  /// Returns a stable ISO week key like "2026-W18" — locale-independent.
  String _isoWeekKey(DateTime date) {
    // ISO 8601: week starts Monday, week 1 = week containing first Thursday
    final thursday = date.add(Duration(days: DateTime.thursday - date.weekday));
    final firstDayOfYear = DateTime(thursday.year, 1, 1);
    final weekNum = ((thursday.difference(firstDayOfYear).inDays) ~/ 7) + 1;
    return '${thursday.year}-W${weekNum.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();

    // Pick challenge based on week number (ISO 8601, locale-independent)
    final thursday = now.add(Duration(days: DateTime.thursday - now.weekday));
    final firstDayOfYear = DateTime(thursday.year, 1, 1);
    final weekNum = ((thursday.difference(firstDayOfYear).inDays) ~/ 7) + 1;
    final challenges = [
      ('🍽️', 'Food Budget Week', 'Spend less than ₱500 on Food this week'),
      ('📝', 'Log Every Day', 'Log at least one expense every day this week'),
      ('💰', 'No Impulse Buys', 'Tag zero expenses as "Want" this week'),
      (
        '🚌',
        'Transport Saver',
        'Spend less than ₱200 on Transportation this week'
      ),
    ];
    final challenge = challenges[weekNum % challenges.length];

    // Check progress
    final weekStart = now.subtract(Duration(days: now.weekday - 1));
    final weekExpenses = widget.expenses.where((e) {
      try {
        return !DateTime.parse(e.date).isBefore(weekStart);
      } catch (_) {
        return false;
      }
    }).toList();

    bool achieved = false;
    String progressStr = '';
    if (challenge.$1 == '🍽️') {
      final foodSpent = weekExpenses
          .where((e) => e.category == 'Food')
          .fold(0.0, (s, e) => s + e.amount);
      achieved = foodSpent <= 500;
      progressStr = '${CurrencyService.format(foodSpent)} / ₱500';
    } else if (challenge.$1 == '📝') {
      final loggedDays =
          weekExpenses.map((e) => e.date.substring(0, 10)).toSet().length;
      achieved = loggedDays >= now.weekday;
      progressStr = '$loggedDays / ${now.weekday} days';
    } else if (challenge.$1 == '💰') {
      final wantCount = weekExpenses.where((e) => e.isWant == true).length;
      achieved = wantCount == 0;
      progressStr = '$wantCount Want expenses';
    } else {
      final transportSpent = weekExpenses
          .where((e) => e.category == 'Transportation')
          .fold(0.0, (s, e) => s + e.amount);
      achieved = transportSpent <= 200;
      progressStr = '${CurrencyService.format(transportSpent)} / ₱200';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: achieved
              ? Colors.green.withValues(alpha: 0.08)
              : cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: achieved
                ? Colors.green.withValues(alpha: 0.3)
                : cs.outline.withValues(alpha: 0.15),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(challenge.$1, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text("Weekly Challenge",
                              style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurface.withValues(alpha: 0.5))),
                          const Spacer(),
                          if (achieved)
                            const Text("✓ Achieved!",
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.green,
                                    fontWeight: FontWeight.bold)),
                        ],
                      ),
                      Text(challenge.$3,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 16, color: Colors.grey),
                  onPressed: _dismiss,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              "Progress: $progressStr",
              style: TextStyle(
                  fontSize: 12, color: cs.onSurface.withValues(alpha: 0.6)),
            ),
          ],
        ),
      ),
    );
  }
}

// ── RECURRING CANDIDATE CARD ─────────────────────────────────────────────────
/// Self-contained StatefulWidget so dismiss/add buttons manage their own state
/// independently of the parent Dashboard widget tree.
class _RecurringCandidateCard extends StatefulWidget {
  final List<Map<String, dynamic>> candidates;
  final VoidCallback onDismissed;

  const _RecurringCandidateCard({
    required this.candidates,
    required this.onDismissed,
  });

  @override
  State<_RecurringCandidateCard> createState() =>
      _RecurringCandidateCardState();
}

class _RecurringCandidateCardState extends State<_RecurringCandidateCard> {
  late List<Map<String, dynamic>> _local;

  @override
  void initState() {
    super.initState();
    _local = List.from(widget.candidates);
  }

  @override
  void didUpdateWidget(_RecurringCandidateCard old) {
    super.didUpdateWidget(old);
    if (old.candidates != widget.candidates) {
      _local = List.from(widget.candidates);
    }
  }

  void _dismiss(int id) {
    setState(() => _local.removeWhere((c) => c['id'] == id));
    DBService.dismissRecurringCandidate(id).catchError((_) {});
    if (_local.isEmpty) widget.onDismissed();
  }

  @override
  Widget build(BuildContext context) {
    if (_local.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final first = _local.first;
    final count = _local.length;
    final desc = first['description'] as String? ?? 'Unknown';
    final freq = first['frequency'] as String? ?? 'monthly';
    final amt = (first['avg_amount'] as num?)?.toDouble() ?? 0;
    final id = first['id'] as int?;
    if (id == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.repeat_outlined, color: cs.primary, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  "Recurring pattern detected",
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              if (count > 1)
                Text("+${count - 1} more",
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.5))),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            "\"$desc\" appears $freq (~${CurrencyService.format(amt.roundToDouble())}/time). "
            "Want to track it as a recurring transaction?",
            style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.75),
                height: 1.4),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _dismiss(id),
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: BorderSide(
                          color: cs.onSurface.withValues(alpha: 0.2))),
                  child: const Text("Dismiss", style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.add, size: 14),
                  label: const Text("Add Recurring",
                      style: TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onPressed: () async {
                    // Auto-save the recurring entry directly — no need to open
                    // a separate screen. The user already confirmed by tapping.
                    final now = DateTime.now();
                    // Compute next_date based on frequency
                    DateTime nextDate;
                    switch (freq) {
                      case 'weekly':
                        nextDate = now.add(const Duration(days: 7));
                        break;
                      case 'daily':
                        nextDate = now.add(const Duration(days: 1));
                        break;
                      case 'yearly':
                        nextDate = DateTime(now.year + 1, now.month, now.day);
                        break;
                      case 'monthly':
                      default:
                        // Same day next month
                        final nextMonth = now.month == 12
                            ? DateTime(now.year + 1, 1, now.day)
                            : DateTime(now.year, now.month + 1, now.day);
                        nextDate = nextMonth;
                    }
                    // Infer category from description
                    final cat = AIChatService.suggestCategory(desc);
                    final todayStr = now.toIso8601String().substring(0, 10);
                    final nextStr = nextDate.toIso8601String().substring(0, 10);
                    try {
                      await DBService.insertRecurring({
                        'title': desc,
                        'amount': amt,
                        'category': cat.isEmpty ? 'Bills' : cat,
                        'frequency': freq,
                        'next_date': nextStr,
                        'start_date': todayStr,
                        'is_expense': 1,
                        'notes': 'Auto-added from recurring pattern',
                      });
                      _dismiss(id);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                                '✓ "$desc" added as $freq recurring (${CurrencyService.format(amt)})'),
                            backgroundColor: Colors.teal,
                            behavior: SnackBarBehavior.floating,
                            action: SnackBarAction(
                              label: 'View',
                              textColor: Colors.white,
                              onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const RecurringScreen())),
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      _dismiss(id);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Could not add recurring: $e'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── UNIFIED SPENDING LIMITS SHEET ────────────────────────────────────────────
/// Shows all 4 period limits (daily/weekly/monthly/yearly) at once.
/// Each is independently settable or clearable.
/// Opened from: home limit card tap, profile "Spending Limits" tile.
class SpendingLimitsSheet extends StatefulWidget {
  /// Called when any limit changes so the caller can reload state.
  final VoidCallback? onChanged;
  const SpendingLimitsSheet({super.key, this.onChanged});

  /// Open as a modal bottom sheet.
  static Future<void> show(BuildContext context, {VoidCallback? onChanged}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SpendingLimitsSheet(onChanged: onChanged),
    );
  }

  @override
  State<SpendingLimitsSheet> createState() => _SpendingLimitsSheetState();
}

class _SpendingLimitsSheetState extends State<SpendingLimitsSheet> {
  // One controller + current value per period
  final _ctrls = <String, TextEditingController>{};
  final _limits = <String, double>{};
  final _spent = <String, double>{};
  bool _loading = true;

  static const _periods = ['daily', 'weekly', 'monthly', 'yearly'];
  static const _labels = {
    'daily': 'Daily',
    'weekly': 'Weekly',
    'monthly': 'Monthly',
    'yearly': 'Yearly',
  };
  static const _icons = {
    'daily': Icons.today_outlined,
    'weekly': Icons.view_week_outlined,
    'monthly': Icons.calendar_month_outlined,
    'yearly': Icons.event_note_outlined,
  };
  static const _hints = {
    'daily': 'e.g. 300 for a ₱300/day cap',
    'weekly': 'e.g. 1500 for a ₱1,500/week cap',
    'monthly': 'e.g. 5000 for a ₱5,000/month cap',
    'yearly': 'e.g. 60000 for a ₱60,000/year cap',
  };

  @override
  void initState() {
    super.initState();
    for (final p in _periods) {
      _ctrls[p] = TextEditingController();
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) c.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final limits = await DBService.getAllLimits();
    final spent = await DBService.getAllSpent();
    setState(() {
      for (final p in _periods) {
        _limits[p] = limits[p] ?? 0;
        _spent[p] = spent[p] ?? 0;
        _ctrls[p]!.text =
            (_limits[p]! > 0) ? _limits[p]!.toStringAsFixed(0) : '';
      }
      _loading = false;
    });
  }

  Future<void> _save(String period) async {
    final val = double.tryParse(_ctrls[period]!.text) ?? 0;
    await DBService.setLimitForPeriod(period, val);
    setState(() => _limits[period] = val);
    widget.onChanged?.call();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(val > 0
            ? '${_labels[period]} limit set to ${CurrencyService.format(val)}'
            : '${_labels[period]} limit cleared'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
    }
  }

  Future<void> _clear(String period) async {
    _ctrls[period]!.clear();
    await DBService.setLimitForPeriod(period, 0);
    setState(() => _limits[period] = 0);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(Icons.speed_outlined, color: cs.primary, size: 22),
                const SizedBox(width: 8),
                const Text("Spending Limits",
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              "Set any combination of limits. Leave blank to skip that period.",
              style: TextStyle(fontSize: 12, color: Colors.grey[500]),
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else
              ..._periods.map((period) {
                final limit = _limits[period] ?? 0;
                final spent = _spent[period] ?? 0;
                final ratio = limit > 0 ? (spent / limit).clamp(0.0, 1.0) : 0.0;
                final isOver = limit > 0 && spent >= limit;
                final isWarn = limit > 0 && ratio >= 0.8 && !isOver;
                final color = isOver
                    ? Colors.red
                    : isWarn
                        ? Colors.orange
                        : cs.primary;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(_icons[period], size: 16, color: color),
                          const SizedBox(width: 6),
                          Text(_labels[period]!,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: color)),
                          const Spacer(),
                          if (limit > 0)
                            Text(
                              "${CurrencyService.format(spent)} / ${CurrencyService.format(limit)}",
                              style: TextStyle(fontSize: 11, color: color),
                            ),
                        ],
                      ),
                      if (limit > 0) ...[
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 5,
                            backgroundColor: color.withValues(alpha: 0.15),
                            valueColor: AlwaysStoppedAnimation<Color>(color),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isOver
                              ? "Over by ${CurrencyService.format(spent - limit)}"
                              : isWarn
                                  ? "${(ratio * 100).toStringAsFixed(0)}% used — ${CurrencyService.format(limit - spent)} left"
                                  : "${CurrencyService.format(limit - spent)} remaining",
                          style: TextStyle(fontSize: 10, color: color),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ctrls[period],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              style: const TextStyle(fontSize: 13),
                              decoration: InputDecoration(
                                prefixText: "₱ ",
                                hintText: _hints[period],
                                hintStyle: const TextStyle(fontSize: 11),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                              onSubmitted: (_) => _save(period),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.check_circle_outline,
                                size: 22),
                            color: cs.primary,
                            tooltip: "Save ${_labels[period]} limit",
                            onPressed: () => _save(period),
                          ),
                          if (limit > 0)
                            IconButton(
                              icon: const Icon(Icons.cancel_outlined, size: 20),
                              color: Colors.red,
                              tooltip: "Clear ${_labels[period]} limit",
                              onPressed: () => _clear(period),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Done"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── N2: Goals Timeline Card ───────────────────────────────────────────────────
/// Shows all active savings goals on a horizontal timeline with projected
/// completion dates based on each goal's current monthly contribution rate.
class _GoalsTimelineCard extends StatefulWidget {
  const _GoalsTimelineCard();

  @override
  State<_GoalsTimelineCard> createState() => _GoalsTimelineCardState();
}

class _GoalsTimelineCardState extends State<_GoalsTimelineCard> {
  List<Map<String, dynamic>> _goals = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final goals = await DBService.getGoals();
    if (mounted)
      setState(() {
        _goals = goals;
        _loading = false;
      });
  }

  /// Months until completion: (remaining / avgMonthlyContribution)
  /// Uses creation date vs current_amount to estimate avg monthly contribution.
  int? _monthsToComplete(Map<String, dynamic> g) {
    final target = (g['target_amount'] as num?)?.toDouble() ?? 0;
    final current = (g['current_amount'] as num?)?.toDouble() ?? 0;
    if (current >= target) return 0;
    final remaining = target - current;
    // Estimate monthly contribution from creation date
    final createdStr = g['created_at'] as String? ?? '';
    DateTime? created;
    try {
      created = DateTime.parse(createdStr);
    } catch (_) {}
    if (created == null || current <= 0) return null;
    final monthsElapsed = DateTime.now().difference(created).inDays / 30.0;
    if (monthsElapsed < 0.5) return null;
    final monthlyRate = current / monthsElapsed;
    if (monthlyRate <= 0) return null;
    return (remaining / monthlyRate).ceil();
  }

  DateTime? _projectedDate(int? months) {
    if (months == null) return null;
    return DateTime.now().add(Duration(days: months * 30));
  }

  String _fmtDate(DateTime? dt) {
    if (dt == null) return 'Unknown';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final active = _goals.where((g) {
      final target = (g['target_amount'] as num?)?.toDouble() ?? 0;
      final current = (g['current_amount'] as num?)?.toDouble() ?? 0;
      return target > 0 && current < target;
    }).toList();
    if (active.isEmpty) {
      final cs = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: GestureDetector(
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const SavingsGoalsScreen())),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
            ),
            child: Row(
              children: [
                const PesoMascot(size: 44, mood: PesoMood.thinking),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Set a savings goal!',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      Text(
                          'Tell Peso what you\'re saving for — laptop, vacation, emergency fund.',
                          style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurface.withValues(alpha: 0.55))),
                    ],
                  ),
                ),
                Icon(Icons.add_circle_outline, color: cs.primary, size: 22),
              ],
            ),
          ),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, color: cs.primary, size: 16),
                const SizedBox(width: 6),
                const Text('Goals Timeline',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const Spacer(),
                GestureDetector(
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const SavingsGoalsScreen())),
                  child: Text('Manage',
                      style: TextStyle(
                          fontSize: 12,
                          color: cs.primary,
                          fontWeight: FontWeight.w500)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Timeline: each goal is a dot with label
            SizedBox(
              height: 90,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: active.length,
                separatorBuilder: (_, __) => Row(
                  children: [
                    const SizedBox(width: 6),
                    Container(
                        width: 24,
                        height: 2,
                        color: cs.outline.withValues(alpha: 0.25)),
                    const SizedBox(width: 6),
                  ],
                ),
                itemBuilder: (_, i) {
                  final g = active[i];
                  final target = (g['target_amount'] as num?)?.toDouble() ?? 0;
                  final current =
                      (g['current_amount'] as num?)?.toDouble() ?? 0;
                  final pct =
                      target > 0 ? (current / target).clamp(0.0, 1.0) : 0.0;
                  final months = _monthsToComplete(g);
                  final projDate = _projectedDate(months);
                  final isOnTrack = months != null && months <= 36;

                  return SizedBox(
                    width: 100,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Progress circle
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: CircularProgressIndicator(
                                value: pct,
                                strokeWidth: 4,
                                backgroundColor:
                                    cs.outline.withValues(alpha: 0.15),
                                valueColor: AlwaysStoppedAnimation(
                                    isOnTrack ? cs.primary : Colors.orange),
                              ),
                            ),
                            Text(
                              '${(pct * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(
                                  fontSize: 10, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          g['name'] as String? ?? '',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          months == null
                              ? 'No data'
                              : months == 0
                                  ? '✓ Done'
                                  : _fmtDate(projDate),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            color: months == null
                                ? cs.onSurface.withValues(alpha: 0.4)
                                : months == 0
                                    ? Colors.green
                                    : isOnTrack
                                        ? cs.primary
                                        : Colors.orange,
                          ),
                        ),
                      ],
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
}

// ── MONTHLY WRAPPED CARD ──────────────────────────────────────────────────────
/// Shows a "Your Month in Review" card on days 1–3 of each new month.
/// Designed like Spotify Wrapped — shareable, visual, celebratory.
/// Uses Peso celebrating mood. Dismissible after first view.
class _MonthlyWrappedCard extends StatefulWidget {
  const _MonthlyWrappedCard();

  @override
  State<_MonthlyWrappedCard> createState() => _MonthlyWrappedCardState();
}

class _MonthlyWrappedCardState extends State<_MonthlyWrappedCard> {
  bool _dismissed = false;
  bool _loading = true;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    // Only show on days 1–3 of the month
    if (now.day > 3) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    // Check if dismissed this month
    final dismissKey = 'wrapped_dismissed_${now.year}_${now.month}';
    final dismissed = await DBService.getSetting(dismissKey) == 'true';
    if (dismissed) {
      if (mounted)
        setState(() {
          _dismissed = true;
          _loading = false;
        });
      return;
    }

    // Load last month's data
    final lastMonthDt = DateTime(now.year, now.month - 1);
    final lastMonth =
        '${lastMonthDt.year}-${lastMonthDt.month.toString().padLeft(2, '0')}';
    final expenses = await DBService.getExpenses(month: lastMonth);
    if (expenses.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final total = expenses.fold<double>(0, (s, e) => s + e.amount);
    final income = await DBService.getMonthlyIncome();

    // Top category
    final cats = <String, double>{};
    for (final e in expenses) {
      cats[e.category] = (cats[e.category] ?? 0) + e.amount;
    }
    final topCat = cats.entries.reduce((a, b) => a.value > b.value ? a : b);

    // Most logged item
    final items = <String, int>{};
    for (final e in expenses) {
      items[e.itemName] = (items[e.itemName] ?? 0) + 1;
    }
    final topItem = items.entries.reduce((a, b) => a.value > b.value ? a : b);

    // Savings rate
    final savings =
        income > 0 ? ((income - total) / income * 100).clamp(-999, 100) : 0.0;

    // Previous month's score for comparison
    final prevScore =
        int.tryParse(await DBService.getSetting('prev_fhs_score') ?? '') ?? 0;

    final monthName = DateFormat('MMMM').format(lastMonthDt);

    if (mounted) {
      setState(() {
        _data = {
          'month': monthName,
          'year': lastMonthDt.year,
          'total': total,
          'income': income,
          'savings': savings,
          'topCat': topCat.key,
          'topCatAmt': topCat.value,
          'topItem': topItem.key,
          'topItemCount': topItem.value,
          'score': prevScore,
          'txCount': expenses.length,
          'dismissKey': dismissKey,
        };
        _loading = false;
      });
    }
  }

  Future<void> _dismiss() async {
    final key = _data?['dismissKey'] as String?;
    if (key != null) await DBService.setSetting(key, 'true');
    if (mounted) setState(() => _dismissed = true);
  }

  Future<void> _share() async {
    if (_data == null) return;
    final d = _data!;
    final savingsLine = (d['income'] as double) > 0
        ? 'Savings rate: ${(d['savings'] as double).toStringAsFixed(0)}%\n'
        : '';
    final text = '📊 My ${d['month']} ${d['year']} in Review — SmartSpend\n\n'
        '💸 Total spent: ${CurrencyService.format(d['total'] as double)}\n'
        '${savingsLine}'
        '🏆 Top category: ${d['topCat']} (${CurrencyService.format(d['topCatAmt'] as double)})\n'
        '📝 Most logged: "${d['topItem']}" × ${d['topItemCount']}x\n'
        '❤️ FHS Score: ${d['score']}/100\n'
        '📌 ${d['txCount']} transactions logged\n\n'
        'Track yours with SmartSpend 📱';
    await Share.share(text, subject: 'My ${d['month']} Financial Recap');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _dismissed || _data == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final d = _data!;
    final savings = d['savings'] as double;
    final isPositive = savings >= 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              kPesoGreen.withValues(alpha: 0.12),
              kPesoGreen.withValues(alpha: 0.04),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kPesoGreen.withValues(alpha: 0.3)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row
              Row(
                children: [
                  const PesoMascot(size: 44, mood: PesoMood.celebrating),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${d['month']} ${d['year']} in Review',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${d['txCount']} transactions · ${CurrencyService.format(d['total'] as double)} spent',
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.55)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close,
                        size: 18, color: cs.onSurface.withValues(alpha: 0.35)),
                    onPressed: _dismiss,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Stats row
              Row(
                children: [
                  _statChip(
                    icon: Icons.category_outlined,
                    label: 'Top spend',
                    value: d['topCat'] as String,
                    color: cs.primary,
                    cs: cs,
                  ),
                  const SizedBox(width: 8),
                  _statChip(
                    icon: Icons.repeat_outlined,
                    label: 'Most logged',
                    value: '${d['topItem']}',
                    color: Colors.orange,
                    cs: cs,
                  ),
                  if ((d['income'] as double) > 0) ...[
                    const SizedBox(width: 8),
                    _statChip(
                      icon:
                          isPositive ? Icons.trending_up : Icons.trending_down,
                      label: 'Saved',
                      value: '${savings.toStringAsFixed(0)}%',
                      color: isPositive ? Colors.green : Colors.red,
                      cs: cs,
                    ),
                  ],
                ],
              ),

              // FHS bar
              if ((d['score'] as int) > 0) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text('FHS Score: ',
                        style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurface.withValues(alpha: 0.6))),
                    Text('${d['score']}/100',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: (d['score'] as int) >= 80
                                ? Colors.green
                                : (d['score'] as int) >= 60
                                    ? Colors.orange
                                    : Colors.red)),
                    const Spacer(),
                    Text(
                      (d['score'] as int) >= 80
                          ? '🏆 Great month!'
                          : (d['score'] as int) >= 60
                              ? '⭐ Good effort'
                              : '📈 Room to grow',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: ((d['score'] as int) / 100).clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: cs.outline.withValues(alpha: 0.12),
                    valueColor: AlwaysStoppedAnimation(
                      (d['score'] as int) >= 80
                          ? Colors.green
                          : (d['score'] as int) >= 60
                              ? Colors.orange
                              : Colors.red,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 14),
              // Share button
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _share,
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('Share my recap'),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: kPesoGreen.withValues(alpha: 0.5)),
                    foregroundColor: kPesoGreen,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statChip({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
    required ColorScheme cs,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(height: 3),
            Text(label,
                style: TextStyle(
                    fontSize: 9, color: cs.onSurface.withValues(alpha: 0.5))),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact priority alert banner shown at the top of the home card stack.
/// Tappable to navigate to the relevant screen; null onTap = informational only.
class _PriorityBannerTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String message;
  final VoidCallback? onTap;

  const _PriorityBannerTile({
    required this.icon,
    required this.color,
    required this.message,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(icon, color: color, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 12,
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.chevron_right, color: color, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── GOVERNMENT CONTRIBUTIONS MINI CARD ────────────────────────────────────────
/// Shows a quick summary of YTD government contributions (SSS, PhilHealth, Pag-IBIG)
/// with a link to the full screen
class _GovContributionsMiniCard extends StatefulWidget {
  const _GovContributionsMiniCard();

  @override
  State<_GovContributionsMiniCard> createState() =>
      _GovContributionsMiniCardState();
}

class _GovContributionsMiniCardState extends State<_GovContributionsMiniCard> {
  bool _loading = true;
  double _totalYTD = 0;
  int _daysToMonthEnd = 99;
  List<String> _missingAgencies = [];

  @override
  void initState() {
    super.initState();
    _loadTotal();
  }

  Future<void> _loadTotal() async {
    setState(() => _loading = true);
    try {
      final db = await DBService.getDB();
      final year = DateTime.now().year.toString();
      final now = DateTime.now();
      final monthKey = '${now.year}-${now.month.toString().padLeft(2, '0')}';

      final result = await db.rawQuery('''
        SELECT COALESCE(SUM(amount), 0) as total 
        FROM expenses 
        WHERE category IN ('SSS', 'PhilHealth', 'Pag-IBIG')
        AND strftime('%Y', date) = ?
      ''', [year]);

      final total = (result.first['total'] as num).toDouble();

      // FIX E: check per-agency contributions this month for deadline chip
      final lastDayOfMonth = DateTime(now.year, now.month + 1, 0).day;
      final daysToEnd = lastDayOfMonth - now.day;
      final showDeadlineChip = daysToEnd <= 7;
      final agencies = ['SSS', 'PhilHealth', 'Pag-IBIG'];
      final missingAgencies = <String>[];
      if (showDeadlineChip) {
        for (final agency in agencies) {
          final rows = await db.rawQuery('''
            SELECT COUNT(*) as c FROM expenses
            WHERE category = ? AND strftime('%Y-%m', date) = ?
          ''', [agency, monthKey]);
          final count = (rows.first['c'] as int? ?? 0);
          if (count == 0) missingAgencies.add(agency);
        }
      }

      if (mounted) {
        setState(() {
          _totalYTD = total;
          _loading = false;
          _daysToMonthEnd = daysToEnd;
          _missingAgencies = missingAgencies;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    // Show if contributions logged OR if deadline approaching with missing agencies
    final showDeadline = _daysToMonthEnd <= 7 && _missingAgencies.isNotEmpty;
    if (_totalYTD == 0 && !showDeadline) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final year = DateTime.now().year;
    final cardColor = showDeadline
        ? Colors.orange.withOpacity(0.08)
        : Colors.blue.withOpacity(0.08);
    final borderColor = showDeadline
        ? Colors.orange.withOpacity(0.35)
        : Colors.blue.withOpacity(0.25);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const GovContributionsScreen(),
              ),
            );
          },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: Colors.blue.withOpacity(0.15),
                  child: const Icon(
                    Icons.account_balance_outlined,
                    color: Colors.blue,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$year Government Contributions',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      if (showDeadline)
                        Text(
                          '${_missingAgencies.join(', ')} due in $_daysToMonthEnd day${_daysToMonthEnd == 1 ? '' : 's'}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.orange,
                          ),
                        )
                      else
                        Text(
                          'SSS, PhilHealth, Pag-IBIG',
                          style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurface.withOpacity(0.6),
                          ),
                        ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      CurrencyService.format(_totalYTD),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.blue,
                      ),
                    ),
                    Text(
                      'YTD Total',
                      style: TextStyle(
                        fontSize: 10,
                        color: cs.onSurface.withOpacity(0.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right,
                  color: cs.onSurface.withOpacity(0.4),
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
