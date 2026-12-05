import 'home_screen.dart' show SpendingLimitsSheet;
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import '../l10n/app_localizations.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:io';
import '../main.dart';
import '../models/user_profile.dart';
import '../services/auth_service.dart';
import '../services/theme_service.dart';
import '../services/db_service.dart';
import '../services/cloud_service.dart';
import '../services/score_service.dart';
import '../services/export_service.dart';
import '../services/tax_service.dart';
import '../services/demo_service.dart';
import '../services/backup_service.dart';
import '../services/currency_service.dart';
import '../services/event_bus.dart';
import '../services/debug_service.dart';
import '../services/app_lock_service.dart';
import 'package:local_auth/local_auth.dart';
import '../services/ai_chat_service.dart';
import '../services/undo_service.dart';
import '../services/category_service.dart';
import '../services/behavioral_feedback_service.dart';
import 'package:file_picker/file_picker.dart';
import 'phone_otp_screen.dart';
import 'login_screen.dart';
import 'about_screen.dart';
import 'feedback_screen.dart';
import 'bank_import_screen.dart';
import 'batch_image_import_screen.dart';
import 'help_screen.dart';
import 'pin_setup_screen.dart';
import 'manage_categories_screen.dart';
import 'manage_rules_screen.dart';
import 'settings_screen.dart';
import '../widgets/feature_tour.dart';
import '../widgets/info_button.dart';
import '../widgets/peso_mascot.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_voice_service.dart';
import 'achievements_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  /// Set to true before navigating to Profile to auto-scroll to FMS section.
  /// The ProfileScreen clears this flag after scrolling.
  static bool scrollToFMS = false;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  int _score = 0;
  int _expenseCount = 0;
  double _totalSpent = 0;
  double _totalIncome = 0;
  double _monthlyIncome = 0;
  double _totalAssets = 0;
  double _totalDebts = 0;
  List<Map<String, dynamic>> _scoreBreakdown = [];
  List<Map<String, dynamic>> _wallets = [];
  List<Map<String, dynamic>> _thisMonthExpenses = [];
  UserProfile? _profile;
  String _accountType = 'employed';
  String _incomeFrequency = 'monthly';
  bool _loading = true;
  bool _incomeWalletMode = true;
  double _spendingLimit = 0; // tightest active limit (for tip condition)

  final _scrollCtrl = ScrollController();
  final _fmsKey = GlobalKey();
  StreamSubscription<AppEvent>? _eventSub;

  @override
  void initState() {
    super.initState();
    _loadStats();
    // Auto-refresh FHS score when AI actions change expenses, budgets, or income.
    // Debounced so rapid multi-action sequences (plan_salary_split etc.) only
    // trigger one reload rather than one per fired event.
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.expenseChanged ||
          event == AppEvent.budgetChanged ||
          event == AppEvent.incomeChanged ||
          event == AppEvent.goalChanged) {
        // Small delay so the DB write fully commits before we re-query
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted) _loadStats();
        });
      }
    });
    // Scroll to FMS is handled inside _loadStats() after data has loaded —
    // do NOT clear the flag here, as data isn't ready yet.
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStats() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      final currentMonth = DateTime.now().toIso8601String().substring(0, 7);

      // Parallelize all independent DB reads
      // Note: we don't need full expense list — just count and this-month for score
      final totalFuture = DBService.getTotalSpent();
      final totalIncomeFuture = DBService.getTotalIncome();
      final incomeFuture = DBService.getMonthlyIncome();
      final budgetsFuture = DBService.getBudgets();
      final thisMonthFuture = DBService.getExpenses(month: currentMonth);
      final accountTypeFuture = DBService.getSetting('account_type');
      final incomeFreqFuture = DBService.getSetting('income_frequency');
      final expenseCountFuture = DBService.getExpenseCount();

      final total = await totalFuture;
      final totalIncome = await totalIncomeFuture;
      final income = await incomeFuture;
      final budgets = await budgetsFuture;
      final thisMonthExpenses = await thisMonthFuture;
      final accountType = (await accountTypeFuture) ?? 'employed';
      final incomeFreq = (await incomeFreqFuture) ?? 'monthly';
      final expenseCount = await expenseCountFuture;

      final expenseData = thisMonthExpenses
          .map((e) =>
              {'amount': e.amount, 'category': e.category, 'date': e.date})
          .toList();
      final iwMode = await DBService.getIncomeWalletMode();
      final tightest = await DBService.getTightestLimit();
      final spendLimit = tightest['limit'] as double;
      final spendPeriod = tightest['period'] as String;
      final rawScore = ScoreService.calculateScore(expenseData,
          budgets: budgets,
          monthlyIncome: iwMode ? income : 0,
          incomeFrequency: incomeFreq,
          lightweightMode: !iwMode,
          spendingLimit: spendLimit,
          spendingLimitPeriod: spendPeriod);
      final score = await ScoreService.applyAllAdjustments(rawScore);
      final breakdown = ScoreService.getBreakdown(expenseData,
          budgets: budgets,
          monthlyIncome: iwMode ? income : 0,
          incomeFrequency: incomeFreq,
          lightweightMode: !iwMode,
          spendingLimit: spendLimit,
          spendingLimitPeriod: spendPeriod);

      UserProfile? profile;
      if (user != null) {
        // Firebase user — load from local DB, fall back to cloud
        profile = await DBService.getProfile(user.uid);
        if (profile == null) {
          try {
            profile = await CloudService.fetchProfile()
                .timeout(const Duration(seconds: 5));
            if (profile != null) await DBService.saveProfile(profile);
          } catch (_) {}
        }
        profile ??= UserProfile(uid: user.uid, email: user.email);
      } else {
        // Local/demo mode — try loading local profile using 'local_user' uid
        profile = await DBService.getProfile('local_user');
        // For demo mode, try 'demo_user' uid (set by demo_service)
        if (profile == null) {
          final prefs = await SharedPreferences.getInstance();
          final wasDemo = prefs.getBool('was_demo_mode') ?? false;
          if (wasDemo) profile = await DBService.getProfile('demo_user');
        }
        // If still null, start blank — local user hasn't filled in their profile yet
        profile ??= UserProfile(uid: 'local_user');
      }

      if (mounted) {
        setState(() {
          _expenseCount = expenseCount;
          _totalSpent = total;
          _totalIncome = totalIncome;
          _monthlyIncome = income;
          _score = score;
          _scoreBreakdown = breakdown;
          _profile = profile;
          _accountType = accountType;
          _incomeFrequency = incomeFreq;
          _incomeWalletMode = iwMode;
          _spendingLimit = tightest['limit'] as double;
          _thisMonthExpenses = thisMonthExpenses
              .map((e) =>
                  {'amount': e.amount, 'category': e.category, 'date': e.date})
              .toList();
          _loading = false;
        });
        // If flagged to scroll to FMS (e.g. from Home screen strip), do it now
        // that data is loaded and FMS card will be visible in the next frame.
        if (ProfileScreen.scrollToFMS && mounted) {
          ProfileScreen.scrollToFMS = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Future.delayed(const Duration(milliseconds: 400), () {
              if (mounted && _fmsKey.currentContext != null) {
                Scrollable.ensureVisible(
                  _fmsKey.currentContext!,
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeInOut,
                  alignment: 0.1,
                );
              }
            });
          });
        }
      }

      // Load debts for net worth calculation
      // Only count "owe" type (money user owes) as liabilities — "lent" is an asset
      final debts = await DBService.getDebts();
      final totalDebts = debts
          .where((d) => (d['type'] as String? ?? 'owe') == 'owe')
          .fold<double>(
              0,
              (s, d) =>
                  s +
                  ((d['amount'] as num) - (d['paid_amount'] as num))
                      .toDouble()
                      .clamp(0, double.infinity));
      // Load manual assets from settings
      final assetsStr = await DBService.getSetting('manual_assets');
      final totalAssets = double.tryParse(assetsStr ?? '') ?? 0.0;
      // Include installment remaining balances in liabilities (#12)
      final installmentsDebt = await DBService.getInstallmentsRemainingTotal();
      // Load wallet balances
      List<Map<String, dynamic>> wallets = [];
      try {
        wallets = await DBService.getWallets();
      } catch (_) {}
      final walletTotal =
          wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));
      if (mounted)
        setState(() {
          _totalDebts = totalDebts + installmentsDebt;
          _totalAssets = walletTotal > 0 ? walletTotal : totalAssets;
          _wallets = wallets;
        });
    } catch (e) {
      // Something failed — still show the screen
      if (mounted) {
        final user = FirebaseAuth.instance.currentUser;
        setState(() {
          _profile = user != null
              ? UserProfile(uid: user.uid, email: user.email)
              : UserProfile(uid: 'local_user'); // local/demo mode
          _loading = false;
        });
      }
    }
  }

  void _openEditProfile() async {
    final updated = await Navigator.push<UserProfile>(
      context,
      MaterialPageRoute(builder: (_) => EditProfileScreen(profile: _profile!)),
    );
    if (updated != null) {
      await DBService.saveProfile(updated);
      setState(() => _profile = updated);
    }
  }

  /// Get the best available profile image: local file > stored URL > Google photo > null
  ImageProvider? _getProfileImage() {
    final photoUrl = _profile?.photoUrl;
    // 1. Local file photo (from gallery pick)
    if (photoUrl != null && photoUrl.startsWith('/')) {
      if (File(photoUrl).existsSync()) {
        return FileImage(File(photoUrl));
      }
    }
    // 2. Stored URL (e.g. from previous Google sign-in)
    if (photoUrl != null && photoUrl.startsWith('https://')) {
      return NetworkImage(photoUrl);
    }
    // 3. Fallback: Google account photo from Firebase Auth
    final googlePhoto = FirebaseAuth.instance.currentUser?.photoURL;
    if (googlePhoto != null && googlePhoto.isNotEmpty) {
      return NetworkImage(googlePhoto);
    }
    // 4. No photo available
    return null;
  }

  void _showWalletsDialog() async {
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => WalletsSheet(
        wallets: _wallets,
        onChanged: () async {
          final updated = await DBService.getWallets();
          if (mounted) setState(() => _wallets = updated);
        },
      ),
    );
    // Refresh after sheet closes
    final updated = await DBService.getWallets();
    if (mounted) {
      final walletTotal =
          updated.fold<double>(0, (s, w) => s + (w['balance'] as num));
      setState(() {
        _wallets = updated;
        _totalAssets = walletTotal;
      });
    }
  }

  void _showIncomeDialog() {
    final controller =
        TextEditingController(text: _monthlyIncome.toStringAsFixed(0));

    final isStudent = _accountType == 'student';
    final isUnemployed = _accountType == 'unemployed';

    final frequencyOptions = isStudent
        ? [
            ('daily', 'Daily allowance'),
            ('weekly', 'Weekly allowance'),
            ('bimonthly', 'Bi-monthly (15th & 30th)'),
            ('monthly', 'Monthly allowance'),
            ('manual', 'Manual — enter total')
          ]
        : isUnemployed
            ? [
                ('manual', 'Manual — enter total'),
                ('monthly', 'Monthly'),
                ('weekly', 'Weekly'),
              ]
            : _accountType == 'general'
                ? [
                    ('daily', 'Daily'),
                    ('weekly', 'Weekly'),
                    ('bimonthly', 'Bi-monthly (15th & 30th)'),
                    ('monthly', 'Monthly'),
                    ('manual', 'Manual — enter total'),
                  ]
                : [
                    ('daily', 'Daily wage'),
                    ('weekly', 'Weekly pay'),
                    ('bimonthly', 'Bi-monthly (15th & 30th)'),
                    ('monthly', 'Monthly salary'),
                    ('manual', 'Manual — enter total'),
                  ];

    // Load current frequency first, then show dialog
    DBService.getSetting('income_frequency').then((savedFreq) {
      String frequency = savedFreq ?? 'monthly';

      showDialog(
        context: context,
        builder: (_) => StatefulBuilder(
          builder: (ctx, setDialog) => AlertDialog(
            title: Text(_incomeLabel),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  onChanged: (_) =>
                      setDialog(() {}), // trigger rebuild for helper text
                  decoration: InputDecoration(
                      labelText: frequency == 'manual'
                          ? "How much money do you have right now?"
                          : "$_incomeLabel amount",
                      prefixText: "${CurrencyService.symbol} ",
                      helperText: () {
                        if (frequency == 'manual')
                          return "Stored as-is — no conversion";
                        final raw = double.tryParse(controller.text) ?? 0;
                        if (raw <= 0) return null;
                        double monthly = raw;
                        if (frequency == 'daily') monthly = raw * 22;
                        if (frequency == 'weekly') monthly = raw * 4.33;
                        if (frequency == 'bimonthly') monthly = raw * 2;
                        if (frequency == 'monthly') return null;
                        return "= ${CurrencyService.format(monthly)}/month equivalent";
                      }()),
                ),
                if (frequencyOptions.length > 1) ...[
                  const SizedBox(height: 14),
                  const Text("How often?",
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 6),
                  ...frequencyOptions.map((f) => InkWell(
                        onTap: () => setDialog(() => frequency = f.$1),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Icon(
                                frequency == f.$1
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 18,
                                color: frequency == f.$1
                                    ? Theme.of(ctx).colorScheme.primary
                                    : null,
                              ),
                              const SizedBox(width: 8),
                              Text(f.$2, style: const TextStyle(fontSize: 13)),
                            ],
                          ),
                        ),
                      )),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("Cancel")),
              ElevatedButton(
                onPressed: () async {
                  final raw = double.tryParse(controller.text);
                  if (raw != null && raw > 0) {
                    // Convert to monthly equivalent
                    // 'manual' = user entered total balance — store as-is
                    double monthly = raw;
                    if (frequency == 'daily') monthly = raw * 22;
                    if (frequency == 'weekly') monthly = raw * 4.33;
                    if (frequency == 'bimonthly') monthly = raw * 2;
                    // manual: monthly = raw (no conversion)
                    await DBService.setMonthlyIncome(monthly);
                    await DBService.setSetting('income_frequency', frequency);
                    fireEvent(AppEvent.incomeChanged);
                    if (ctx.mounted) Navigator.pop(ctx);
                    _loadStats();
                  }
                },
                child: const Text("Save"),
              ),
            ],
          ),
        ),
      );
    });
  }

  Future<void> _resetAllData() async {
    // Two-step confirmation with keyword
    final step1 = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Reset All Data"),
        content: const Text(
            "⚠️ This will permanently delete ALL your expenses, budgets, goals, income, debts, and recurring transactions.\n\n"
            "Your account and profile will NOT be deleted.\n\n"
            "This cannot be undone. Are you sure?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text("Continue"),
          ),
        ],
      ),
    );
    if (step1 != true || !mounted) return;

    // Second confirmation — type keyword
    final ctrl = TextEditingController();
    final step2 = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Confirm Reset"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Type "RESET" to confirm:',
                style: TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: "RESET",
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, ctrl.text == 'RESET'),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text("Delete Everything"),
          ),
        ],
      ),
    );
    if (step2 != true || !mounted) return;

    // Perform reset
    final db = await DBService.getDB();
    await db.delete('expenses');
    await db.delete('budgets');
    await db.delete('savings_goals');
    await db.delete('income');
    await db.delete('recurring');
    await db.delete('debts');
    await db.delete('score_history');
    await db.delete('chat_history');
    // Also clear tables that were previously missed
    try {
      await db.delete('installment_plans');
    } catch (_) {}
    try {
      await db.delete('installments');
    } catch (_) {}
    try {
      await db.delete('custom_categories');
      CategoryService.invalidate();
    } catch (_) {}
    try {
      await db.delete('mood_log');
    } catch (_) {}
    try {
      await db.delete('recurring_candidates');
    } catch (_) {}
    try {
      await db.delete('conversation_summaries');
    } catch (_) {}
    try {
      await db.update('wallets',
          {'balance': 0.0, 'updated_at': DateTime.now().toIso8601String()});
    } catch (_) {}
    // Push the cleared state to Firestore so data doesn't resurrect on next login
    try {
      await CloudService.pushAll(
        expenses: [],
        budgets: [],
        goals: [],
        income: [],
        recurring: [],
        debts: [],
        customCategories: [],
        installments: [],
        installmentPlans: [],
        wallets: await DBService.getWallets(),
        categoryRules: [],
      );
    } catch (_) {}

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("All data deleted."),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red,
        ),
      );
      _loadStats();
    }
  }

  /// Prepare Demo Phone — one-tap pre-defense setup:
  ///  • Removes duplicate Sept 01 entries (same item logged 4× in batch)
  ///  • Fixes "Shopee PayLater payment" → Bills category
  ///  • Logs 12 weekly income entries spanning the past 3 months
  ///    so FHS, Safe-to-Spend, and Quick Income chip all have real data
  ///  • Resets AI daily limit so demo starts fresh
  Future<void> _prepareDefenseDemo() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.rocket_launch, color: Colors.green),
          SizedBox(width: 8),
          Text("Prepare Demo Phone"),
        ]),
        content: const Text(
          "This will:\n"
          "• Remove duplicate Sept 01 test entries\n"
          "• Fix mislabeled expense categories\n"
          "• Log 12 weekly income entries (₱1,500/week)\n"
          "• Reset AI daily limit\n\n"
          "Your real data stays intact. Safe to run before the defense.",
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Prepare"),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    int fixed = 0;

    try {
      final db = await DBService.getDB();

      // 1. Remove duplicate Sept 01 entries: keep one Lunch + one Jeepney fare,
      //    delete the rest. Query by date + item_name + amount, keep lowest ID.
      for (final item in [
        ('Lunch', 75.0, '2026-09-01'),
        ('Jeepney fare', 30.0, '2026-09-01'),
      ]) {
        final rows = await db.query('expenses',
            where: "item_name = ? AND amount = ? AND date = ?",
            whereArgs: [item.$1, item.$2, item.$3],
            orderBy: 'id ASC');
        // Keep first (oldest), delete the rest
        for (int i = 1; i < rows.length; i++) {
          await DBService.deleteExpense(rows[i]['id'] as int);
          fixed++;
        }
      }

      // 2. Fix "Shopee PayLater payment" in Others → Bills
      final splRows = await db.query('expenses',
          where: "item_name LIKE ? AND category = 'Others'",
          whereArgs: ['%PayLater%']);
      for (final row in splRows) {
        await db.update('expenses', {'category': 'Bills'},
            where: 'id = ?', whereArgs: [row['id']]);
        fixed++;
      }

      // 3. Fix "Shopee" standalone entry in Shopping (item_name = 'Shopee') —
      //    generic name that could confuse the panel, rename to 'Shopee Purchase'
      final shopeeRows = await db
          .query('expenses', where: "item_name = 'Shopee'", whereArgs: []);
      for (final row in shopeeRows) {
        await db.update('expenses', {'item_name': 'Shopee Purchase'},
            where: 'id = ?', whereArgs: [row['id']]);
        fixed++;
      }

      // 4. Log 12 weekly income entries spanning the past ~3 months
      //    Only add if fewer than 5 income entries exist (avoids duplicating)
      final existingIncome = await DBService.getIncome();
      if (existingIncome.length < 5) {
        final now = DateTime.now();
        for (int week = 11; week >= 0; week--) {
          final d = now.subtract(Duration(days: week * 7));
          final dateStr = d.toIso8601String().substring(0, 10);
          await DBService.insertIncome({
            'title': 'Weekly Allowance',
            'amount': 1500.0,
            'category': 'Allowance',
            'date': dateStr,
          });
        }
        fixed += 12;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text("Setup error: $e"),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }

    // 5. Reset AI daily limit
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('ai_chat_count');
      await prefs.remove('ai_chat_date');
    } catch (_) {}

    fireEvent(AppEvent.expenseChanged);
    fireEvent(AppEvent.incomeChanged);
    if (mounted) {
      _loadStats();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            "✅ Demo ready! Fixed $fixed items, AI limit reset. Pull to refresh."),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ));
    }
  }

  Future<void> _loadDemo() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Load Demo Data"),
        content: const Text(
            "This replaces all your current data with a full demo dataset — "
            "realistic Filipino student expenses, budgets, goals, debts, wallets, "
            "income, installment plans, and more.\n\n"
            "You can still add, edit, or delete data after loading. "
            "Your account and profile will not be affected.\n\nContinue?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(foregroundColor: Colors.white),
            child: const Text("Load Demo"),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await DemoService.loadSampleData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Demo data loaded! Pull to refresh screens."),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.green),
      );
      _loadStats();
    }
  }

  Future<void> _resetDemoDefaults() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Reset to Demo Defaults"),
        content: const Text(
            "This wipes all current data and reloads the full demo dataset fresh — "
            "useful after editing demo data and wanting a clean slate.\n\n"
            "This cannot be undone. Continue?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange, foregroundColor: Colors.white),
            child: const Text("Reset to Defaults"),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await DemoService.loadSampleData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Demo data reset to defaults!"),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.orange),
      );
      _loadStats();
    }
  }

  Future<void> _showBIRBreakdown() async {
    if (_monthlyIncome <= 0) return;
    final tax = TaxService.estimateTax(_monthlyIncome);
    // PH government contributions — 2025 rates
    // SSS: 5% employee share, MSC range ₱4K–₱35K → employee max ₱1,750/mo
    final sss = (_monthlyIncome * 0.05).clamp(200.0, 1750.0);
    // PhilHealth: 5% total, 2.5% employee share, ₱500 floor / ₱5,000 ceiling total → ₱250/₱2,500 employee
    final philhealth =
        (_monthlyIncome * 0.025).clamp(250.0, 2500.0); // employee 2.5%
    const pagibig = 200.0; // max employee contribution
    final totalDeductions = tax + sss + philhealth + pagibig;
    final takeHome = _monthlyIncome - totalDeductions;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Monthly Deductions Estimate",
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text("Based on PH TRAIN Law + mandatory contributions",
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 16),
            _birRow("Gross Income", _monthlyIncome, Colors.green),
            const Divider(height: 20),
            _birRow("BIR Income Tax", -tax, Colors.red),
            _birRow("SSS (employee 4.5%)", -sss, Colors.orange),
            _birRow("PhilHealth (2.5%)", -philhealth, Colors.orange),
            _birRow("Pag-IBIG", -pagibig, Colors.orange),
            const Divider(height: 20),
            _birRow("Est. Take-Home Pay", takeHome,
                takeHome > 0 ? Colors.green : Colors.red,
                bold: true),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                "⚠️ Estimation only — not official tax advice. Actual amounts depend on your specific tax situation. Consult a licensed accountant for official BIR compliance.",
                style: TextStyle(fontSize: 11, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _birRow(String label, double amount, Color color,
      {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          Text(
            "${amount >= 0 ? '' : '-'}${CurrencyService.format(amount.abs())}",
            style: TextStyle(
                fontSize: 13,
                fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                color: color),
          ),
        ],
      ),
    );
  }

  Future<void> _showHealthCertificate() async {
    final now = DateTime.now();
    final monthStr = "${[
      '',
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
    ][now.month]} ${now.year}";
    final scoreLabel = _score >= 80
        ? "Excellent 🌟"
        : _score >= 60
            ? "Good ✅"
            : "In Progress 📈";

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.indigo.shade700, Colors.indigo.shade400],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  const Text("🏅 Financial Health Certificate",
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  Text(
                    "${_profile?.displayName ?? 'User'}",
                    style: const TextStyle(color: Colors.white, fontSize: 20),
                  ),
                  const SizedBox(height: 8),
                  Text("has achieved a Financial Health Score of",
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13)),
                  const SizedBox(height: 8),
                  Text("$_score / 100",
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 48,
                          fontWeight: FontWeight.bold)),
                  Text(scoreLabel,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 16)),
                  const SizedBox(height: 12),
                  Text("$monthStr · SmartSpend by Lucid Frame",
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 11)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  final text =
                      "🏅 My Financial Health Score: $_score/100 ($scoreLabel)\n"
                      "$monthStr — SmartSpend by Lucid Frame\n\n"
                      "Track your finances smarter with SmartSpend!";
                  await Share.share(text,
                      subject: "My SmartSpend Financial Health Certificate");
                  if (mounted) Navigator.pop(context);
                },
                icon: const Icon(Icons.share),
                label: const Text("Share Certificate"),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _export() async {
    try {
      final expenses = await DBService.getExpenses();
      if (expenses.isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text("No expenses to export.")));
        return;
      }
      await ExportService.exportToCSV(expenses);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("Export failed: $e")));
    }
  }

  Future<void> _backupToDrive() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text("Preparing backup..."),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5)),
    );
    try {
      final success = await BackupService.backup();
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        if (!success) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("Backup cancelled."),
            behavior: SnackBarBehavior.floating,
          ));
        }
        // Success: share sheet handled it — no extra snackbar needed
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "Backup error: ${e.toString().replaceAll('Exception: ', '')}"),
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _restoreFromDrive() async {
    // Pick a backup JSON file from device storage
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        dialogTitle: 'Select Smart Spend backup file',
      );

      if (result == null || result.files.isEmpty) return;
      final filePath = result.files.first.path;
      if (filePath == null) return;

      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text("Restore Backup"),
          content: Text("Import data from:\n${result.files.first.name}\n\n"
              "Existing data will not be deleted — restored items will be added alongside."),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text("Cancel")),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text("Restore"),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Restoring..."),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 30)),
      );

      final restoreResult = await BackupService.restoreFromFile(filePath);
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(restoreResult.message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: restoreResult.success ? Colors.green : null,
          duration: const Duration(seconds: 4),
        ));
        if (restoreResult.success) _loadStats();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "Restore error: ${e.toString().replaceAll('Exception: ', '')}"),
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _logout() async {
    final isLocal = await AuthService.isLocalMode();

    if (isLocal) {
      // ── LOCAL MODE LOGOUT ───────────────────────────────────────────────
      // Step 1: Warn the user and explain what will happen
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text("Save data before leaving?"),
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "You're using a Local Account. Your data only exists on this device.",
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
              SizedBox(height: 10),
              Text(
                "If you continue, SmartSpend will automatically save:",
                style: TextStyle(fontSize: 13),
              ),
              SizedBox(height: 6),
              Text("  📄  Backup file (.json) — all your data",
                  style: TextStyle(fontSize: 13)),
              Text("  📊  Expenses file (.csv) — spreadsheet-ready",
                  style: TextStyle(fontSize: 13)),
              SizedBox(height: 10),
              Text(
                "Both files will be saved to your phone storage so you can access them from the Files app.",
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              SizedBox(height: 8),
              Text(
                "After saving, all local data will be cleared.",
                style: TextStyle(fontSize: 12, color: Colors.orange),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  foregroundColor: Colors.white),
              child: const Text("Save & Exit"),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      // Step 2: Auto-save to device storage
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Saving your data to phone storage..."),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 30),
          ),
        );
      }

      final expenses = await DBService.getExpenses();
      final expenseMaps = expenses
          .map((e) => {
                'date': e.date,
                'item_name': e.itemName,
                'category': e.category,
                'amount': e.amount,
                'is_want': e.isWant == true ? 1 : 0,
                'payment_method': e.paymentMethod ?? 'Cash',
                'shop_name': e.shopName,
                'notes': e.notes,
              })
          .toList();

      final savedPath = await BackupService.saveToDeviceStorage(expenseMaps);

      if (mounted) ScaffoldMessenger.of(context).clearSnackBars();

      if (!mounted) return;

      // Step 3: Show where the files were saved
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: Text(
            savedPath != null ? "✅ Data saved!" : "⚠️ Could not save files",
          ),
          content: savedPath != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Your data was saved to:",
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.grey[100],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        savedPath.replaceAll(
                            '/storage/emulated/0', 'Internal Storage'),
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      "How to find your files:",
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      "1. Open the Files or My Files app\n"
                      "2. Go to Internal Storage → Android → data\n"
                      "3. Find com.lucidframe.smartspend_app\n"
                      "4. Open files → SmartSpend\n\n"
                      "You'll find a .json backup and a .csv spreadsheet.",
                      style: TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ],
                )
              : const Text(
                  "Files could not be saved to phone storage. You can still export your data manually from Profile → Export to CSV or Backup before logging out.",
                  style: TextStyle(fontSize: 13),
                ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("OK, clear my data"),
            ),
          ],
        ),
      );

      if (!mounted) return;

      // Step 4: Clear and go to login
      await DBService.clearLocalData();
      AIChatService.clearHistory();
      UndoService.clear();
      await AuthService.migrateLocalToFirebase();

      if (mounted) {
        Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const LoginScreen()),
            (_) => false);
      }
      return;
    }

    // ── FIREBASE USER LOGOUT ────────────────────────────────────────────────
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Log Out"),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Your data will be saved to the cloud before logging out.",
              style: TextStyle(fontSize: 13),
            ),
            SizedBox(height: 10),
            Text(
              "Local data will be cleared so the next account starts clean.",
              style: TextStyle(fontSize: 13),
            ),
            SizedBox(height: 10),
            Text(
              "Your data will be restored from the cloud when you log back in.",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text("Log Out"),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    // Firebase user — push data to cloud first
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Saving your data to cloud..."),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 30),
        ),
      );
    }
    try {
      await DBService.pushAllToCloud();
    } catch (_) {}

    // Clear local DB
    await DBService.clearLocalData();

    // Clear AI context and history
    AIChatService.clearHistory();
    UndoService.clear();

    // Sign out of Firebase + Google
    await AuthService.migrateLocalToFirebase();
    await AuthService.logout();

    if (mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      Navigator.pushAndRemoveUntil(context,
          MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
    }
  }

  String get _incomeLabel {
    // Frequency-aware label — reflects how the user receives their income
    final freqPrefix = () {
      switch (_incomeFrequency) {
        case 'daily':
          return 'Daily';
        case 'weekly':
          return 'Weekly';
        case 'bimonthly':
          return 'Bi-Monthly';
        case 'manual':
          return 'Current';
        default:
          return 'Monthly';
      }
    }();
    switch (_accountType) {
      case 'student':
        return '$freqPrefix Allowance';
      case 'unemployed':
        return '$freqPrefix Budget';
      case 'pensioner':
        return '$freqPrefix Pension';
      case 'freelancer':
        return '$freqPrefix Income';
      case 'general':
        return '$freqPrefix Income / Budget';
      default:
        return '$freqPrefix Income';
    }
  }

  Color _scoreColor(int s) {
    if (s >= 80) return Colors.green;
    if (s >= 60) return Colors.orange;
    return Colors.red;
  }

  String _accountTypeLabel(String type) {
    const labels = {
      'employed': 'Employed',
      'business': 'Business Owner',
      'student': 'Student',
      'working_student': 'Working Student',
      'unemployed': 'Unemployed',
      'freelancer': 'Freelancer',
      'pensioner': 'Pensioner / Retiree',
      'general': 'General / Other',
    };
    return labels[type] ?? type;
  }

  void _showAccountTypeDialog() {
    final types = [
      ('employed', Icons.work_outline, 'Employed', 'Regular salary or wages'),
      (
        'business',
        Icons.store_outlined,
        'Business Owner',
        'Self-employed or business income'
      ),
      (
        'freelancer',
        Icons.laptop_outlined,
        'Freelancer',
        'Project-based or contract income'
      ),
      (
        'student',
        Icons.school_outlined,
        'Student',
        'Allowance-based, no regular salary'
      ),
      (
        'working_student',
        Icons.work_history_outlined,
        'Working Student',
        'Part-time income while studying'
      ),
      (
        'pensioner',
        Icons.elderly_outlined,
        'Pensioner / Retiree',
        'Pension or retirement income'
      ),
      (
        'unemployed',
        Icons.person_outline,
        'Unemployed',
        'No regular income currently'
      ),
      (
        'general',
        Icons.person_pin_outlined,
        'General / Other',
        'Any income type — full flexibility'
      ),
    ];
    showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text("Account Type"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: types
                .map((t) => InkWell(
                      onTap: () async {
                        await DBService.setSetting('account_type', t.$1);
                        setState(() => _accountType = t.$1);
                        if (ctx.mounted) Navigator.pop(ctx);
                        // Fire event so other screens refresh
                        fireEvent(AppEvent.incomeChanged);
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 8),
                        child: Row(
                          children: [
                            Icon(t.$2,
                                size: 22,
                                color: _accountType == t.$1
                                    ? Theme.of(ctx).colorScheme.primary
                                    : null),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(t.$3,
                                      style: TextStyle(
                                          fontWeight: _accountType == t.$1
                                              ? FontWeight.bold
                                              : FontWeight.normal)),
                                  Text(t.$4,
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.grey)),
                                ],
                              ),
                            ),
                            if (_accountType == t.$1)
                              Icon(Icons.check_circle,
                                  color: Theme.of(ctx).colorScheme.primary,
                                  size: 18),
                          ],
                        ),
                      ),
                    ))
                .toList(),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text("Cancel")),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tax = TaxService.estimateTax(_monthlyIncome);
    final savings = TaxService.suggestedSavings(_monthlyIncome);
    final displayName = _profile?.displayName ?? '';
    final initials = _profile?.initials ?? '?';

    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.profileScreenTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PesoMascot(
              size: 30,
              mood: PesoMood.happy,
              tapMood: PesoMood.winking,
              idleSpeeches: PesoVoiceService.getAll(PesoContext.idleHome),
              onTap: () {
                PesoSoundService.playTalk();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoContextService.getTip(screen: 'profile')),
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
            title: "Profile",
            body:
                "Manage your account, settings, and financial preferences.\n\n"
                "📊 Financial Health Score — your overall money management rating.\n"
                "🎯 Savings Goals — track progress toward your targets.\n"
                "🔔 Notifications — configure alerts and reminders.\n"
                "🔒 App Lock — protect your data with a PIN.\n"
                "💾 Backup & Restore — export your data as a JSON file.\n\n"
                "Changes to income, account type, and currency sync across devices.",
          ),
          // UX-2: Share financial summary
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: "Share summary",
            onPressed: () {
              final now = DateTime.now();
              final month = "${[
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
              ][now.month - 1]} ${now.year}";
              final scoreLabel = _score >= 80
                  ? 'Good 🟢'
                  : _score >= 60
                      ? 'Fair 🟡'
                      : 'Needs Attention 🔴';
              final savings = _monthlyIncome > 0
                  ? (((_monthlyIncome - _totalSpent) / _monthlyIncome) * 100)
                      .clamp(0.0, 100.0)
                      .toStringAsFixed(0)
                  : null;
              final summary = StringBuffer();
              summary.writeln('📊 My Smart Spend Summary — $month');
              summary.writeln('');
              summary
                  .writeln('💰 Spent: ${CurrencyService.format(_totalSpent)}');
              if (_monthlyIncome > 0)
                summary.writeln(
                    '📈 Income: ${CurrencyService.format(_monthlyIncome)}');
              if (savings != null)
                summary.writeln('💵 Savings Rate: $savings%');
              summary.writeln(
                  '🏥 Financial Health Score: $_score/100 — $scoreLabel');
              if (_totalDebts > 0)
                summary.writeln(
                    '💳 Outstanding Debts: ${CurrencyService.format(_totalDebts)}');
              summary.writeln('');
              summary.writeln('Tracked with Smart Spend 📱');
              Share.share(summary.toString(),
                  subject: 'My Financial Summary — $month');
            },
          ),
          if (_profile != null)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: "Edit profile",
              onPressed: _openEditProfile,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadStats,
              child: SingleChildScrollView(
                controller: _scrollCtrl,
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    // ── PROFILE HEADER CARD ──────────────────────────────────
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            cs.primaryContainer,
                            cs.primaryContainer.withValues(alpha: 0.55),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: cs.primary.withValues(alpha: 0.12),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
                      child: Column(
                        children: [
                          // Avatar with edit button
                          Stack(
                            children: [
                              CircleAvatar(
                                radius: 48,
                                backgroundColor: cs.primary,
                                backgroundImage: _getProfileImage(),
                                child: _getProfileImage() == null
                                    ? Text(initials,
                                        style: TextStyle(
                                            fontSize: 32,
                                            color: cs.onPrimary,
                                            fontWeight: FontWeight.bold))
                                    : null,
                              ),
                              Positioned(
                                bottom: 0,
                                right: 0,
                                child: GestureDetector(
                                  onTap: _openEditProfile,
                                  child: Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: cs.primary,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: cs.surface, width: 2),
                                    ),
                                    child: Icon(Icons.edit,
                                        size: 14, color: cs.onPrimary),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          // Peso mascot — decorative, greets the user on profile
                          PesoMascot(size: 40, mood: PesoMood.happy),
                          const SizedBox(height: 6),
                          if (displayName.isNotEmpty)
                            Text(displayName,
                                style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: cs.onPrimaryContainer)),
                          const SizedBox(height: 3),
                          Text(
                              _profile?.email ??
                                  FirebaseAuth.instance.currentUser?.email ??
                                  '',
                              style: TextStyle(
                                  fontSize: 13,
                                  color: cs.onPrimaryContainer
                                      .withValues(alpha: 0.65))),
                          const SizedBox(height: 20),
                          // Stats row inside header card
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _statCard(context, "Expenses", "$_expenseCount"),
                              Container(
                                  width: 1,
                                  height: 36,
                                  color: cs.onPrimaryContainer
                                      .withValues(alpha: 0.15)),
                              _statCard(context, "Total Spent",
                                  CurrencyService.format(_totalSpent)),
                              Container(
                                  width: 1,
                                  height: 36,
                                  color: cs.onPrimaryContainer
                                      .withValues(alpha: 0.15)),
                              _statCard(context, "Health Score", "$_score/100",
                                  color: _scoreColor(_score)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Net Worth card — only shown in income/wallet mode
                    if (_incomeWalletMode)
                      FutureBuilder<String?>(
                          future: DBService.getSetting('balance_mode'),
                          builder: (context, balModeSnap) {
                            final balanceMode = balModeSnap.data == 'true';
                            final isAllowanceBased =
                                _accountType == 'student' ||
                                    _accountType == 'unemployed';
                            final walletTotal = _wallets.fold<double>(
                                0, (s, w) => s + (w['balance'] as num));
                            final balance = _monthlyIncome - _totalSpent;
                            final netWorth = _totalIncome +
                                (walletTotal > 0 ? walletTotal : _totalAssets) -
                                _totalSpent -
                                _totalDebts;
                            // Balance mode: show wallet total as primary
                            final displayValue = balanceMode
                                ? walletTotal
                                : isAllowanceBased
                                    ? balance
                                    : netWorth;
                            final isPositive = displayValue >= 0;
                            final label = balanceMode
                                ? "Wallet Balance"
                                : isAllowanceBased
                                    ? "Remaining Balance (This Month)"
                                    : "Net Worth";
                            return GestureDetector(
                              onTap: () => _showWalletsDialog(),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: isPositive
                                      ? Colors.green.withValues(alpha: 0.1)
                                      : Colors.red.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isPositive
                                        ? Colors.green.withValues(alpha: 0.3)
                                        : Colors.red.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Text(label,
                                                    style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey)),
                                                const SizedBox(width: 4),
                                                const InfoButton(
                                                  title: "Net Worth / Balance",
                                                  body:
                                                      "This card shows one of three values depending on your settings:\n\n"
                                                      "💰 Net Worth — total income earned + wallet balances − total spending − outstanding debts. Updates when you add wallets or record debt payments.\n\n"
                                                      "📊 Remaining Balance — for students/allowance-based accounts: income this month minus spending so far.\n\n"
                                                      "🏦 Wallet Balance (Balance Mode) — just the sum of your wallet balances. Enable via App Settings → Balance Mode.\n\n"
                                                      "Tap the card to manage wallet balances.",
                                                  size: 11,
                                                ),
                                                const SizedBox(width: 4),
                                                const Icon(
                                                    Icons
                                                        .account_balance_wallet_outlined,
                                                    size: 12,
                                                    color: Colors.grey),
                                                const SizedBox(width: 2),
                                                const Text(
                                                    "Tap to manage wallets",
                                                    style: TextStyle(
                                                        fontSize: 10,
                                                        color: Colors.grey)),
                                              ],
                                            ),
                                            Text(
                                              "${isPositive ? '+' : ''}${CurrencyService.format(displayValue.abs())}",
                                              style: TextStyle(
                                                fontSize: 22,
                                                fontWeight: FontWeight.bold,
                                                color: isPositive
                                                    ? Colors.green
                                                    : Colors.red,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Icon(
                                          isPositive
                                              ? Icons.trending_up
                                              : Icons.trending_down,
                                          color: isPositive
                                              ? Colors.green
                                              : Colors.red,
                                          size: 32,
                                        ),
                                      ],
                                    ),
                                    if (!isAllowanceBased) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                              "Assets: ${CurrencyService.format(_totalIncome + (walletTotal > 0 ? walletTotal : _totalAssets))}",
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.green)),
                                          Text(
                                              "Liabilities: ${CurrencyService.format(_totalSpent + _totalDebts)}",
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.red)),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      // NI-5: Net worth trend sparkline using score history as proxy
                                      FutureBuilder<List<Map<String, dynamic>>>(
                                        future:
                                            DBService.getScoreHistory(days: 30),
                                        builder: (ctx, snap) {
                                          final history = snap.data ?? [];
                                          if (history.length < 3)
                                            return const SizedBox.shrink();
                                          // Use score as a proxy trend indicator
                                          final scores = history
                                              .map((h) => (h['score'] as num)
                                                  .toDouble())
                                              .toList();
                                          final maxScore = scores
                                              .reduce((a, b) => a > b ? a : b)
                                              .clamp(1.0, 100.0);
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                  "Financial health trend (30 days)",
                                                  style: TextStyle(
                                                      fontSize: 10,
                                                      color: Colors.grey[500])),
                                              const SizedBox(height: 4),
                                              SizedBox(
                                                height: 24,
                                                child: CustomPaint(
                                                  size: const Size(
                                                      double.infinity, 24),
                                                  painter: _SparklinePainter(
                                                      scores,
                                                      maxScore,
                                                      isPositive
                                                          ? Colors.green
                                                          : Colors.orange),
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      ),
                                      const SizedBox(height: 4),
                                      Text("Tap to manage assets",
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey[500])),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }),

                    const SizedBox(height: 16),

                    // Income card — only shown in income/wallet mode
                    if (_incomeWalletMode)
                      GestureDetector(
                        onTap: _showIncomeDialog,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_incomeLabel,
                                      style: TextStyle(
                                          color: cs.onPrimaryContainer
                                              .withValues(alpha: 0.7),
                                          fontSize: 12)),
                                  Text(
                                      _incomeFrequency == 'daily' &&
                                              _monthlyIncome > 0
                                          ? CurrencyService.format(
                                              _monthlyIncome / 22)
                                          : CurrencyService.format(
                                              _monthlyIncome),
                                      style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          color: cs.onPrimaryContainer)),
                                  // Low income warning
                                  if (_monthlyIncome > 0 &&
                                      _monthlyIncome < 1000) ...[
                                    const SizedBox(height: 2),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.orange
                                            .withValues(alpha: 0.3),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        "⚠️ Looks low — tap to update",
                                        style: TextStyle(
                                            fontSize: 10, color: Colors.orange),
                                      ),
                                    ),
                                  ],
                                  // Show per-period breakdown when not monthly
                                  if (_incomeFrequency != 'monthly' &&
                                      _incomeFrequency != 'manual' &&
                                      _monthlyIncome > 0) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      () {
                                        switch (_incomeFrequency) {
                                          case 'daily':
                                            // Primary already shows daily; show monthly equiv here
                                            return '≈ ${CurrencyService.format(_monthlyIncome)}/month equivalent';
                                          case 'weekly':
                                            return '≈ ${CurrencyService.format(_monthlyIncome / 4.33)}/week · ${CurrencyService.format(_monthlyIncome)}/mo equiv.';
                                          case 'bimonthly':
                                            return '≈ ${CurrencyService.format(_monthlyIncome / 2)}/release · ${CurrencyService.format(_monthlyIncome)}/mo equiv.';
                                          default:
                                            return '';
                                        }
                                      }(),
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: cs.onPrimaryContainer
                                              .withValues(alpha: 0.55)),
                                    ),
                                  ],
                                ],
                              ),
                              // Only show tax/savings for employed/business/working_student/freelancer
                              if (_accountType != 'student' &&
                                  _accountType != 'unemployed' &&
                                  _accountType != 'pensioner' &&
                                  _accountType != 'general')
                                GestureDetector(
                                  onTap: () => _showBIRBreakdown(),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                          "Tax: ~${CurrencyService.format(tax)}/mo",
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onPrimaryContainer
                                                  .withValues(alpha: 0.7))),
                                      Text(
                                          "Save: ${CurrencyService.format(savings)}",
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.green[
                                                  Theme.of(context)
                                                              .brightness ==
                                                          Brightness.dark
                                                      ? 300
                                                      : 700])),
                                      Text("Tap for BIR breakdown",
                                          style: TextStyle(
                                              fontSize: 9,
                                              color: cs.onPrimaryContainer
                                                  .withValues(alpha: 0.4))),
                                    ],
                                  ),
                                ),
                              Icon(Icons.edit,
                                  size: 16,
                                  color: cs.onPrimaryContainer
                                      .withValues(alpha: 0.5)),
                            ],
                          ),
                        ),
                      ),

                    const SizedBox(height: 16),

                    // N3: True Net Worth Chart
                    const _NetWorthCard(),

                    const SizedBox(height: 16),

                    // Score breakdown
                    if (_scoreBreakdown.isNotEmpty) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text("Score Breakdown",
                            style: Theme.of(context).textTheme.titleMedium),
                      ),
                      const SizedBox(height: 10),
                      Card(
                        child: Column(
                          children: _scoreBreakdown.map((item) {
                            final pts = item['points'] as int;
                            final reason = item['reason'] as String;
                            final component =
                                item['component'] as String? ?? '';
                            final positive = pts >= 0;

                            // Actionable tips per component
                            String? tip;
                            if (!positive || pts < 20) {
                              switch (component) {
                                case 'savings_rate':
                                  tip =
                                      'Try to spend less than 80% of your income. Even saving 10% is a good start.';
                                  break;
                                case 'overspend_control':
                                  tip =
                                      'Check which days you overspent and what you bought. Set a daily spending reminder.';
                                  break;
                                case 'budget_adherence':
                                  tip =
                                      'Review which budget categories are exceeded and reduce spending there first.';
                                  break;
                                case 'logging_consistency':
                                  tip =
                                      'Log expenses daily — even a quick note helps. Use Quick Log chips for common items.';
                                  break;
                                // Lightweight mode components
                                case 'spending_restraint':
                                  tip = _incomeWalletMode
                                      ? null
                                      : (_spendingLimit == 0
                                          ? 'Set a spending limit in Settings → Spending Limits to track restraint more accurately.'
                                          : 'Your spending is pushing the limit. Try reducing discretionary purchases.');
                                  break;
                                case 'category_balance':
                                  tip =
                                      'Try spreading spending across more categories. One dominant category can hide overspending.';
                                  break;
                                case 'habit_streak':
                                  tip =
                                      'Log at least one expense every day to build your streak. Even ₱0 days count if you note them.';
                                  break;
                              }
                            }

                            final isUnmeasured = item['unmeasured'] == true;

                            return ListTile(
                              dense: true,
                              leading: isUnmeasured
                                  ? const Icon(Icons.help_outline,
                                      color: Colors.grey, size: 18)
                                  : Icon(
                                      positive
                                          ? Icons.add_circle_outline
                                          : Icons.remove_circle_outline,
                                      color:
                                          positive ? Colors.green : Colors.red,
                                      size: 18,
                                    ),
                              title: Text(reason,
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: isUnmeasured
                                          ? Colors.grey[600]
                                          : null,
                                      fontStyle: isUnmeasured
                                          ? FontStyle.italic
                                          : FontStyle.normal)),
                              subtitle: tip != null
                                  ? Text(tip,
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.orange))
                                  : null,
                              trailing: isUnmeasured
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.grey.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                            color: Colors.grey
                                                .withValues(alpha: 0.3)),
                                      ),
                                      child: const Text('Unmeasured',
                                          style: TextStyle(
                                              fontSize: 10,
                                              color: Colors.grey,
                                              fontWeight: FontWeight.w600)),
                                    )
                                  : Text(
                                      "${positive ? '+' : ''}${item['points']}pts",
                                      style: TextStyle(
                                          color: positive
                                              ? Colors.green
                                              : Colors.red,
                                          fontWeight: FontWeight.bold),
                                    ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Financial Management Score — separate from FHS
                    // Measures HOW WELL the user is using SmartSpend
                    // _fmsKey is used by the scroll-to-FMS feature (tapping
                    // "See breakdown →" on the Home screen FMS strip)
                    SizedBox(key: _fmsKey, height: 0),
                    FutureBuilder<Map<String, dynamic>>(
                      future: () async {
                        final goals = await DBService.getGoals();
                        final budgets = await DBService.getBudgets();
                        return FinancialManagement.getFinancialManagementScore(
                          thisMonthExpenses: _thisMonthExpenses,
                          budgets: budgets,
                          goals: goals,
                          monthlyIncome: _monthlyIncome,
                          incomeWalletMode: _incomeWalletMode,
                          wallets: _wallets,
                        );
                      }(),
                      builder: (ctx, snap) {
                        if (!snap.hasData) return const SizedBox.shrink();
                        final fms = snap.data!;
                        final fmsScore = fms['score'] as int;
                        final fmsLabel = fms['label'] as String;
                        final fmsBd =
                            fms['breakdown'] as List<Map<String, dynamic>>;
                        final fmsColor = fmsScore >= 85
                            ? Colors.purple
                            : fmsScore >= 70
                                ? Colors.blue
                                : fmsScore >= 50
                                    ? Colors.teal
                                    : Colors.grey;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Row(children: [
                                Text("Financial Management",
                                    style: Theme.of(ctx).textTheme.titleMedium),
                                const SizedBox(width: 6),
                                const InfoButton(
                                  title: "Financial Management Score",
                                  body:
                                      "Measures how well you USE SmartSpend — separate from your actual financial health.\n\n"
                                      "Components:\n"
                                      "• Logging Consistency — recording expenses daily\n"
                                      "• Budget Setup — having category budgets configured\n"
                                      "• Goal Tracking — savings goals with progress\n"
                                      "• Data Completeness — income and wallet data entered\n\n"
                                      "Based on: MindsBudget spending-discipline methodology + research recommendation to separate financial health outcomes from management behavior.",
                                  size: 14,
                                ),
                              ]),
                            ),
                            const SizedBox(height: 8),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Text("$fmsScore / 100",
                                          style: TextStyle(
                                              fontSize: 26,
                                              fontWeight: FontWeight.bold,
                                              color: fmsColor)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                          child: Text(fmsLabel,
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  color: fmsColor,
                                                  fontWeight:
                                                      FontWeight.w500))),
                                    ]),
                                    const SizedBox(height: 10),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: fmsScore / 100,
                                        minHeight: 7,
                                        backgroundColor:
                                            fmsColor.withValues(alpha: 0.12),
                                        valueColor:
                                            AlwaysStoppedAnimation(fmsColor),
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    ...fmsBd.map((item) {
                                      final pts = item['points'] as int;
                                      return Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 6),
                                        child: Row(children: [
                                          Expanded(
                                              child: Text(
                                                  '${item['label']} — ${item['reason']}',
                                                  style: const TextStyle(
                                                      fontSize: 11))),
                                          Text('$pts/25',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: pts >= 20
                                                      ? Colors.green
                                                      : pts >= 12
                                                          ? Colors.orange
                                                          : Colors.red)),
                                        ]),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),

                            // BF-7: FMS next-step guidance card in Profile
                            Builder(builder: (ctx2) {
                              final nextStep =
                                  BehavioralFeedbackService.getFmsNextStep(
                                      fmsBd);
                              if (nextStep.isEmpty)
                                return const SizedBox.shrink();
                              final cs = Theme.of(ctx2).colorScheme;
                              return Container(
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 16),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer
                                      .withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color:
                                          cs.primary.withValues(alpha: 0.18)),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(Icons.arrow_circle_right_outlined,
                                        size: 16,
                                        color:
                                            cs.primary.withValues(alpha: 0.8)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text('Next Step',
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: cs.primary)),
                                          const SizedBox(height: 2),
                                          Text(nextStep,
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: cs.onSurface
                                                      .withValues(alpha: 0.75),
                                                  height: 1.35)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        );
                      },
                    ),

                    // Settings
                    Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.07),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Column(
                          children: [
                            ListTile(
                              leading: const Icon(Icons.badge_outlined),
                              title: const Text("Account Type"),
                              subtitle: Text(_accountTypeLabel(_accountType)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _showAccountTypeDialog,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.g_mobiledata,
                                  color: Color(0xFFDB4437), size: 28),
                              title: const Text("Google Account"),
                              subtitle: Text(
                                AuthService.isGoogleLinked
                                    ? "Linked — sign in with Google enabled"
                                    : "Not linked — tap to connect",
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: AuthService.isGoogleLinked
                                  ? const Icon(Icons.check_circle,
                                      color: Colors.green)
                                  : const Icon(Icons.chevron_right),
                              onTap: AuthService.isGoogleLinked
                                  ? null
                                  : () async {
                                      try {
                                        final user = await AuthService
                                            .linkGoogleToCurrentUser();
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(
                                            content: Text(user != null
                                                ? "Google account linked!"
                                                : "Linking cancelled."),
                                            behavior: SnackBarBehavior.floating,
                                            backgroundColor: user != null
                                                ? Colors.green
                                                : null,
                                          ));
                                          if (user != null) setState(() {});
                                        }
                                      } catch (e) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(
                                            content: Text(
                                                "Could not link Google: ${e.toString().replaceAll('Exception: ', '')}"),
                                            behavior: SnackBarBehavior.floating,
                                          ));
                                        }
                                      }
                                    },
                            ),
                            // ── Data section header ──
                            _sectionHeader('Data'),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.download_outlined),
                              title: const Text("Export to CSV"),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _export,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: Icon(Icons.workspace_premium_outlined,
                                  color: cs.primary),
                              title: const Text("Financial Health Certificate"),
                              subtitle: const Text(
                                  "Share your FHS score as an image",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _showHealthCertificate,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: Icon(Icons.backup_outlined,
                                  color: Theme.of(context).colorScheme.primary),
                              title: const Text("Backup Data"),
                              subtitle: const Text(
                                  "Export backup file — save to phone, Drive, email, etc.",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _backupToDrive,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.restore_outlined,
                                  color: Colors.green),
                              title: const Text("Restore from Backup"),
                              subtitle: const Text(
                                  "Pick a backup .json file to restore from",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _restoreFromDrive,
                            ),
                            const Divider(height: 1),
                            // ── Support section header ──
                            _sectionHeader('Support'),
                            ListTile(
                              leading: const Icon(Icons.feedback_outlined),
                              title: const Text('Send Feedback'),
                              subtitle: const Text(
                                  'Bug reports · Feature ideas · Suggestions'),
                              trailing:
                                  const Icon(Icons.chevron_right, size: 18),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const FeedbackScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(
                                  Icons.account_balance_outlined,
                                  color: Colors.teal),
                              title: const Text("Import from Bank / GCash"),
                              subtitle: const Text(
                                  "Paste GCash, BPI, BDO, Maya, or any bank history",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const BankImportScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.photo_library_outlined,
                                  color: Colors.indigo),
                              title: const Text("Batch Screenshot Import"),
                              subtitle: const Text(
                                  "Import from Steam, Shopee, Lazada, GCash screenshots — up to 10 at once",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const BatchImageImportScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.rocket_launch_outlined,
                                  color: Colors.green),
                              title: const Text("Prepare Demo Phone",
                                  style: TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.w600)),
                              subtitle: const Text(
                                  "Fix data, log income, reset AI — one tap before defense",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right,
                                  color: Colors.green),
                              onTap: _prepareDefenseDemo,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.science_outlined),
                              title: const Text("Load Demo Data"),
                              subtitle: const Text(
                                  "Fill app with sample data for demo",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _loadDemo,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.restart_alt,
                                  color: Colors.orange),
                              title: const Text("Reset to Demo Defaults",
                                  style: TextStyle(color: Colors.orange)),
                              subtitle: const Text(
                                  "Wipe current data and reload full demo dataset",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right,
                                  color: Colors.orange),
                              onTap: _resetDemoDefaults,
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.delete_forever_outlined,
                                  color: Colors.red),
                              title: const Text("Reset All Data",
                                  style: TextStyle(color: Colors.red)),
                              subtitle: const Text(
                                  "Delete all expenses, budgets, goals & income",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right,
                                  color: Colors.red),
                              onTap: _resetAllData,
                            ),
                            const Divider(height: 1),
                            // App Lock settings
                            FutureBuilder<bool>(
                              future: AppLockService.isEnabled(),
                              builder: (ctx, snap) {
                                final enabled = snap.data ?? false;
                                return ListTile(
                                  leading: Icon(
                                    enabled
                                        ? Icons.lock_outline
                                        : Icons.lock_open_outlined,
                                    color: enabled ? cs.primary : null,
                                  ),
                                  title: const Text("App Lock"),
                                  subtitle: Text(
                                    enabled
                                        ? "PIN + biometric lock active"
                                        : "Require PIN when reopening app",
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () async {
                                    final hasPin =
                                        await AppLockService.hasPin();
                                    if (!hasPin || !enabled) {
                                      // Set up PIN
                                      final result = await Navigator.push<bool>(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                const PinSetupScreen()),
                                      );
                                      if (result == true && mounted) {
                                        setState(() {});
                                      }
                                    } else {
                                      // Toggle off — confirm first
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (_) => AlertDialog(
                                          title: const Text("Disable App Lock"),
                                          content: const Text(
                                              "Remove PIN and disable app lock?"),
                                          actions: [
                                            TextButton(
                                                onPressed: () => Navigator.pop(
                                                    context, false),
                                                child: const Text("Cancel")),
                                            ElevatedButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, true),
                                              style: ElevatedButton.styleFrom(
                                                  backgroundColor: Colors.red,
                                                  foregroundColor:
                                                      Colors.white),
                                              child: const Text("Disable"),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirm == true) {
                                        await AppLockService.removePin();
                                        if (mounted) setState(() {});
                                      }
                                    }
                                  },
                                );
                              },
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.emoji_events_outlined,
                                  color: Colors.amber),
                              title: const Text("Achievements"),
                              subtitle: const Text(
                                  "View your badges and progress",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const AchievementsScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.help_outline),
                              title: const Text("Replay Tutorial"),
                              subtitle: const Text(
                                  "Show the feature tour again",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                await FeatureTour.reset();
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          "Tutorial reset — go to Home to see it"),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.bug_report_outlined,
                                  color: Colors.grey),
                              title: const Text("Export Debug Log"),
                              subtitle: const Text(
                                  "Share full data + chat log as .txt for QA",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                try {
                                  await DebugService.exportDebugLog();
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            "Export failed: ${e.toString().replaceAll('Exception: ', '')}"),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.category_outlined),
                              title: const Text("Manage Categories"),
                              subtitle: const Text(
                                  "Add custom expense categories",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const ManageCategoriesScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.rule_outlined,
                                  color: Colors.deepPurple),
                              title: const Text("Auto-Categorization Rules"),
                              subtitle: const Text(
                                  "Keyword → category rules for faster logging",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const ManageRulesScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.speed_outlined,
                                  color: Colors.teal),
                              title: const Text("Spending Limits"),
                              subtitle: const Text(
                                  "Set daily, weekly, monthly & yearly caps",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => SpendingLimitsSheet.show(context,
                                  onChanged: () => setState(() {})),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.settings_outlined,
                                  color: Colors.blueGrey),
                              title: const Text("App Settings"),
                              subtitle: Text(
                                  "${themeService.isDark ? 'Dark' : 'Light'} · ${themeService.appTheme.label} · ${themeService.textScaleLabel} · Lite Mode, behavior & more",
                                  style: const TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const SettingsScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.help_outline),
                              title: const Text("Help & Guide"),
                              subtitle: const Text("How to use each feature",
                                  style: TextStyle(fontSize: 11)),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const HelpScreen())),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const Icon(Icons.info_outline),
                              title: const Text("About Smart Spend"),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const AboutScreen())),
                            ),
                          ],
                        ), // Column
                      ), // ClipRRect
                    ), // Container

                    const SizedBox(height: 20),

                    // ── LOCAL MODE: Connect Account banner ────────────────
                    FutureBuilder<bool>(
                      future: AuthService.isLocalMode(),
                      builder: (_, snap) {
                        final isLocal = snap.data ?? false;
                        if (!isLocal) return const SizedBox.shrink();
                        final cs = Theme.of(context).colorScheme;
                        return Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: cs.primary.withValues(alpha: 0.2)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Icon(Icons.phone_android_outlined,
                                    size: 16, color: cs.primary),
                                const SizedBox(width: 8),
                                Text("Local Account",
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: cs.primary,
                                        fontSize: 13)),
                              ]),
                              const SizedBox(height: 6),
                              const Text(
                                "Your data is saved on this device only. "
                                "Connect a free account to sync across devices and back up to the cloud.",
                                style: TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () =>
                                          Navigator.pushReplacement(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                const LoginScreen()),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        side: BorderSide(
                                            color: cs.primary
                                                .withValues(alpha: 0.5)),
                                      ),
                                      child: const Text("Connect Account",
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () =>
                                          Navigator.pushReplacement(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                const LoginScreen()),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        side: BorderSide(
                                            color: cs.primary
                                                .withValues(alpha: 0.5)),
                                      ),
                                      child: const Text("Register Free",
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.logout),
                        label: const Text("Logout / Switch Account"),
                        onPressed: _logout,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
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

  Widget _statCard(BuildContext context, String label, String value,
      {Color? color}) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(value,
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color ?? cs.primary)),
        const SizedBox(height: 4),
        Text(label,
            style: TextStyle(
                color: cs.onSurface.withValues(alpha: 0.6), fontSize: 12)),
      ],
    );
  }

  Widget _sectionHeader(String title) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: cs.primary,
        ),
      ),
    );
  }
}

// ── EDIT PROFILE SCREEN ───────────────────────────────────────────────────────

class EditProfileScreen extends StatefulWidget {
  final UserProfile profile;
  const EditProfileScreen({super.key, required this.profile});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _middleName;
  late final TextEditingController _email;
  late final TextEditingController _address;
  late final TextEditingController _phone;
  late final TextEditingController _birthdate;
  String _birthdateIso = '';
  String? _photoPath;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _firstName = TextEditingController(text: widget.profile.firstName ?? '');
    _lastName = TextEditingController(text: widget.profile.lastName ?? '');
    _middleName = TextEditingController(text: widget.profile.middleName ?? '');
    _email = TextEditingController(text: widget.profile.email ?? '');
    _address = TextEditingController(text: widget.profile.address ?? '');
    _phone = TextEditingController(text: widget.profile.phone ?? '');
    _birthdateIso = widget.profile.birthdate ?? '';
    _birthdate = TextEditingController(
      text: _birthdateIso.isNotEmpty ? _formatBirthdate(_birthdateIso) : '',
    );
    _photoPath = widget.profile.photoUrl;
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _middleName.dispose();
    _email.dispose();
    _address.dispose();
    _phone.dispose();
    _birthdate.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final photo = await picker.pickImage(
        source: ImageSource.gallery, imageQuality: 70, maxWidth: 400);
    if (photo != null) setState(() => _photoPath = photo.path);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthdate.text.isNotEmpty
          ? DateTime.tryParse(_isoFromDisplay(_birthdate.text)) ?? now
          : DateTime(2000),
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (picked != null) {
      // Store ISO internally but display human-readable
      _birthdateIso = picked.toIso8601String().substring(0, 10);
      _birthdate.text = _formatBirthdate(_birthdateIso);
    }
  }

  String _formatBirthdate(String iso) {
    try {
      final d = DateTime.parse(iso);
      const months = [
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
      return '${months[d.month - 1]} ${d.day}, ${d.year}';
    } catch (_) {
      return iso;
    }
  }

  String _isoFromDisplay(String display) {
    // If already ISO format, return as-is
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(display)) return display;
    return _birthdateIso;
  }

  Future<void> _save() async {
    final newPhone = _phone.text.trim().isEmpty ? null : _phone.text.trim();
    final oldPhone = widget.profile.phone;
    final phoneChanged = newPhone != null && newPhone != oldPhone;

    if (phoneChanged) {
      // Phone changed — verify via SMS OTP before saving
      final result = await Navigator.push<PhoneOtpResult>(
        context,
        MaterialPageRoute(
            builder: (_) => PhoneOtpScreen(phoneNumber: newPhone)),
      );
      if (result == null) {
        // User cancelled OTP screen
        return;
      }
      // Link phone credential to Firebase Auth and fall through to save
      setState(() => _saving = true);
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user != null) {
          await user.updatePhoneNumber(result.credential);
        }
      } on FirebaseAuthException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Could not link phone to account: ${e.message ?? e.code}'),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ));
        }
        setState(() => _saving = false);
        return;
      }
    } else {
      setState(() => _saving = true);
    }

    final updated = widget.profile.copyWith(
      firstName: _firstName.text.trim(),
      lastName: _lastName.text.trim(),
      middleName: _middleName.text.trim(),
      email: _email.text.trim(),
      address: _address.text.trim(),
      phone: newPhone,
      birthdate: _birthdateIso.isNotEmpty ? _birthdateIso : null,
      photoUrl: _photoPath,
    );
    Navigator.pop(context, updated);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Edit Profile"),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text("Save",
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            // Photo picker
            GestureDetector(
              onTap: _pickPhoto,
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 52,
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    backgroundImage: _photoPath != null
                        ? (_photoPath!.startsWith('https://')
                            ? NetworkImage(_photoPath!) as ImageProvider
                            : (File(_photoPath!).existsSync()
                                ? FileImage(File(_photoPath!)) as ImageProvider
                                : null))
                        : null,
                    child: _photoPath == null
                        ? const Icon(Icons.person,
                            size: 52, color: Colors.white)
                        : null,
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      child: const Icon(Icons.camera_alt,
                          size: 16, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text("Tap to change photo",
                style: TextStyle(color: Colors.grey, fontSize: 12)),
            const SizedBox(height: 24),

            _field(_firstName, "First Name", Icons.person_outline),
            const SizedBox(height: 14),
            _field(_middleName, "Middle Name / Initial", Icons.person_outline),
            const SizedBox(height: 14),
            _field(_lastName, "Last Name", Icons.person_outline),
            const SizedBox(height: 14),
            _field(_email, "Email", Icons.email_outlined,
                type: TextInputType.emailAddress),
            const SizedBox(height: 14),
            TextField(
              controller: _birthdate,
              readOnly: true,
              onTap: _pickDate,
              decoration: InputDecoration(
                labelText: "Birthdate",
                prefixIcon: const Icon(Icons.cake_outlined),
                suffixIcon: const Icon(Icons.calendar_today, size: 18),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 14),
            _field(_address, "Address", Icons.home_outlined, maxLines: 2),
            const SizedBox(height: 14),
            _field(_phone, "Phone Number (optional)", Icons.phone_outlined,
                type: TextInputType.phone),
            const SizedBox(height: 28),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text("Save Profile"),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? type, int maxLines = 1}) {
    return TextField(
      controller: ctrl,
      keyboardType: type,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

// ── SPARKLINE PAINTER (NI-5) ─────────────────────────────────────────────────
class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final double maxValue;
  final Color color;

  const _SparklinePainter(this.values, this.maxValue, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final path = Path();
    for (int i = 0; i < values.length; i++) {
      final x = i / (values.length - 1) * size.width;
      final y = size.height - (values[i] / maxValue * size.height);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.values != values || old.color != color;
}

// ── WALLETS SHEET ─────────────────────────────────────────────────────────────

class WalletsSheet extends StatefulWidget {
  final List<Map<String, dynamic>> wallets;
  final VoidCallback onChanged;
  const WalletsSheet({required this.wallets, required this.onChanged});

  @override
  State<WalletsSheet> createState() => WalletsSheetState();
}

class WalletsSheetState extends State<WalletsSheet> {
  late List<Map<String, dynamic>> _wallets;
  bool _integrityLock = false;

  static const _presets = [
    // ── CASH ──────────────────────────────────────────────────────────────────
    ('Cash on Hand', 'cash', '💵'),
    // ── E-WALLETS (BSP-supervised) ────────────────────────────────────────────
    ('GCash', 'ewallet', '📱'),
    ('Maya', 'ewallet', '💜'),
    ('GrabPay', 'ewallet', '🟢'),
    ('ShopeePay', 'ewallet', '🟠'),
    ('Coins.ph', 'ewallet', '🪙'),
    // ── ONLINE SHOPPING WALLETS ───────────────────────────────────────────────
    ('Lazada Wallet', 'ewallet', '🛒'),
    ('TikTok Shop Wallet', 'ewallet', '🎵'),
    // ── INTERNATIONAL / FREELANCE ─────────────────────────────────────────────
    ('PayPal', 'ewallet', '🅿️'),
    ('Wise', 'ewallet', '💸'),
    // ── DIGITAL BANKS (BSP-licensed) ──────────────────────────────────────────
    ('GoTyme Bank', 'bank', '🏦'),
    ('Tonik', 'bank', '🏦'),
    ('UNObank', 'bank', '🏦'),
    ('UnionDigital', 'bank', '🏦'),
    // ── UNIVERSAL / COMMERCIAL BANKS ──────────────────────────────────────────
    ('BDO', 'bank', '🏦'),
    ('BPI', 'bank', '🏦'),
    ('Metrobank', 'bank', '🏦'),
    ('Landbank', 'bank', '🏦'),
    ('PNB', 'bank', '🏦'),
    ('RCBC', 'bank', '🏦'),
    ('Security Bank', 'bank', '🏦'),
    ('Chinabank', 'bank', '🏦'),
    ('UnionBank', 'bank', '🏦'),
    ('EastWest Bank', 'bank', '🏦'),
    ('Seabank', 'bank', '🌊'),
    ('PSBank', 'bank', '🏦'),
    ('Maybank', 'bank', '🏦'),
    // ── REMITTANCE / PAWNSHOP ─────────────────────────────────────────────────
    ('Cebuana Lhuillier', 'remittance', '🏪'),
    ('M Lhuillier', 'remittance', '🏪'),
    ('Palawan Pawnshop', 'remittance', '🏪'),
    ('Western Union', 'remittance', '🏪'),
    ('LBC', 'remittance', '📦'),
    ('Tambunting', 'remittance', '🏪'),
    ('USSC', 'remittance', '🏪'),
  ];

  @override
  void initState() {
    super.initState();
    _wallets = List.from(widget.wallets);
    _loadIntegrityLock();
  }

  Future<void> _loadIntegrityLock() async {
    final val = await DBService.getSetting('wallet_integrity_lock');
    if (mounted) setState(() => _integrityLock = val == 'true');
  }

  Future<void> _editBalance(Map<String, dynamic> wallet) async {
    if (_integrityLock) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            '🔒 Wallet Integrity Mode is on — balances can only change through expense transactions.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    // Biometric / PIN lock before any manual balance edit
    final auth = LocalAuthentication();
    final deviceSupported = await auth.isDeviceSupported();
    final available = deviceSupported
        ? await auth.getAvailableBiometrics()
        : <BiometricType>[];
    final hasAuth = deviceSupported && available.isNotEmpty;
    if (hasAuth) {
      try {
        final ok = await auth.authenticate(
          localizedReason: 'Confirm wallet balance change',
          options: const AuthenticationOptions(biometricOnly: false),
        );
        if (!ok) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content:
                    Text('Authentication required to edit wallet balance.'),
                behavior: SnackBarBehavior.floating));
          return;
        }
      } catch (_) {/* platform not supported — allow edit */}
    }
    final ctrl = TextEditingController(
        text: (wallet['balance'] as num) > 0
            ? (wallet['balance'] as num).toStringAsFixed(2)
            : '');
    final result = await showDialog<double>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text("${wallet['icon']} ${wallet['name']}"),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          autofocus: true,
          decoration: InputDecoration(
            labelText: "Current balance",
            prefixText: "${CurrencyService.symbol} ",
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(context, double.tryParse(ctrl.text) ?? 0),
            child: const Text("Save"),
          ),
        ],
      ),
    );
    if (result != null && mounted) {
      final prev = (wallet['balance'] as num).toDouble();
      final delta = result - prev;
      final reason = delta == 0
          ? 'Balance confirmed (no change)'
          : delta > 0
              ? 'Manual top-up (+${CurrencyService.format(delta)})'
              : 'Manual adjustment (${CurrencyService.format(delta)})';
      await DBService.setWalletBalance(wallet['id'] as int, result,
          reason: reason, source: 'manual_set');
      final updated = await DBService.getWallets();
      setState(() => _wallets = updated);
      widget.onChanged();
    }
  }

  Future<void> _addWallet(String name, String type, String icon) async {
    // Check if already exists
    final exists = _wallets
        .any((w) => (w['name'] as String).toLowerCase() == name.toLowerCase());
    if (exists) return;
    await DBService.insertWallet(
        {'name': name, 'type': type, 'balance': 0.0, 'icon': icon});
    final updated = await DBService.getWallets();
    if (mounted) setState(() => _wallets = updated);
    widget.onChanged();
  }

  Future<void> _showHistory(Map<String, dynamic> wallet) async {
    var history = await DBService.getWalletHistory(wallet['id'] as int);
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final fmt = DateFormat('MMM d, y h:mm a');
    // Filter chip options: All / Manual / Auto-deduct / Transfers
    const filters = ['All', 'Manual', 'Auto-deduct', 'Transfers'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) {
        // activeFilter lives outside StatefulBuilder so it survives rebuilds
        String activeFilter = 'All';
        List<Map<String, dynamic>> filtered(String f) {
          if (f == 'All') return history;
          if (f == 'Manual') {
            return history
                .where((h) =>
                    (h['source'] as String? ?? '').startsWith('manual') ||
                    (h['source'] as String? ?? '') == 'restore_snapshot')
                .toList();
          }
          if (f == 'Auto-deduct') {
            return history
                .where((h) =>
                    (h['source'] as String? ?? '') == 'auto_deduct' ||
                    (h['source'] as String? ?? '') == 'expense_deduct' ||
                    (h['source'] as String? ?? '') == 'delete_reversal')
                .toList();
          }
          if (f == 'Transfers') {
            return history
                .where((h) =>
                    (h['source'] as String? ?? '').startsWith('transfer'))
                .toList();
          }
          return history;
        }

        return StatefulBuilder(builder: (ctx, setS) {
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            minChildSize: 0.35,
            maxChildSize: 0.92,
            builder: (_, ctrl) => Column(
              children: [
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
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "${wallet['name']} — Balance History",
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                    // Mark as verified button — clears the divergence badge
                    Builder(builder: (hCtx) {
                      final lvb = wallet['last_verified_balance'];
                      final bal = (wallet['balance'] as num).toDouble();
                      final hasDivergence = lvb != null &&
                          (bal - (lvb as num).toDouble()).abs() > 0.01;
                      if (!hasDivergence) return const SizedBox.shrink();
                      return TextButton.icon(
                        onPressed: () async {
                          await DBService.markWalletVerified(
                              wallet['id'] as int);
                          final updated = await DBService.getWallets();
                          if (mounted) {
                            setState(() => _wallets = updated);
                            widget.onChanged();
                          }
                          if (hCtx.mounted) Navigator.pop(hCtx);
                        },
                        icon: const Icon(Icons.check_circle_outline, size: 16),
                        label: const Text('Mark verified',
                            style: TextStyle(fontSize: 12)),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      );
                    }),
                  ]),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    "${history.length} change${history.length == 1 ? '' : 's'} recorded",
                    style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withValues(alpha: 0.5)),
                  ),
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
                                  color:
                                      selected ? cs.onPrimary : cs.onSurface)),
                          selected: selected,
                          onSelected: (_) => setS(() => activeFilter = f),
                          backgroundColor: cs.surfaceContainerLow,
                          selectedColor: cs.primary,
                          showCheckmark: false,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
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
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.history,
                                  size: 48, color: Colors.grey[300]),
                              const SizedBox(height: 12),
                              const Text("No history yet",
                                  style: TextStyle(color: Colors.grey)),
                              const SizedBox(height: 6),
                              Text(
                                "Balance changes will appear here\nafter you next edit this wallet.",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 12,
                                    color:
                                        cs.onSurface.withValues(alpha: 0.45)),
                              ),
                            ],
                          ),
                        )
                      : Builder(builder: (ctx3) {
                          final visible = filtered(activeFilter);
                          if (visible.isEmpty) {
                            return Center(
                              child: Text(
                                "No $activeFilter entries",
                                style: TextStyle(
                                    color: cs.onSurface.withValues(alpha: 0.5)),
                              ),
                            );
                          }
                          return ListView.builder(
                            controller: ctrl,
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            itemCount: visible.length,
                            itemBuilder: (_, i) {
                              final h = visible[i];
                              final histId = h['id'] as int;
                              final walletId = wallet['id'] as int;
                              final delta = (h['delta'] as num).toDouble();
                              final isPositive = delta > 0;
                              final isZero = delta == 0;
                              final deltaColor = isZero
                                  ? cs.onSurface.withValues(alpha: 0.4)
                                  : isPositive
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
                              final sourceIcon = source == 'ai'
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
                              final newBal =
                                  (h['new_balance'] as num).toDouble();
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: deltaColor.withValues(alpha: 0.2)),
                                ),
                                child: Row(
                                  children: [
                                    Text(sourceIcon,
                                        style: const TextStyle(fontSize: 18)),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(children: [
                                            Text(
                                              isZero
                                                  ? 'No change'
                                                  : isPositive
                                                      ? '+${CurrencyService.format(delta)}'
                                                      : '−${CurrencyService.format(delta.abs())}',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.bold,
                                                color: deltaColor,
                                              ),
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
                                          if (reason != null &&
                                              reason.isNotEmpty)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.only(top: 2),
                                              child: Text(reason,
                                                  style: TextStyle(
                                                      fontSize: 12,
                                                      color: cs.onSurface
                                                          .withValues(
                                                              alpha: 0.55))),
                                            ),
                                          Text(timeLabel,
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: cs.onSurface
                                                      .withValues(alpha: 0.4))),
                                        ],
                                      ),
                                    ),
                                    // Old balance (struck-through)
                                    Text(
                                      CurrencyService.format(
                                          (h['old_balance'] as num).toDouble()),
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: cs.onSurface
                                              .withValues(alpha: 0.35),
                                          decoration:
                                              TextDecoration.lineThrough),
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
                                          context: ctx3,
                                          shape: const RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.vertical(
                                                      top:
                                                          Radius.circular(16))),
                                          builder: (c) => Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                                20, 20, 20, 32),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Text(
                                                  'Restore wallet to this balance?',
                                                  style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 15),
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  CurrencyService.format(
                                                      newBal),
                                                  style: const TextStyle(
                                                      fontSize: 22,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                ),
                                                const SizedBox(height: 20),
                                                Row(children: [
                                                  Expanded(
                                                    child: OutlinedButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              c, false),
                                                      child:
                                                          const Text('Cancel'),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 12),
                                                  Expanded(
                                                    child: ElevatedButton(
                                                      onPressed: () =>
                                                          Navigator.pop(
                                                              c, true),
                                                      child:
                                                          const Text('Restore'),
                                                    ),
                                                  ),
                                                ]),
                                              ],
                                            ),
                                          ),
                                        );
                                        if (confirmed != true) return;
                                        final restored = await DBService
                                            .restoreWalletToSnapshot(
                                                walletId, histId);
                                        if (restored != null) {
                                          await DBService.markWalletVerified(
                                              walletId);
                                        }
                                        final updated =
                                            await DBService.getWallets();
                                        if (mounted) {
                                          setState(() => _wallets = updated);
                                          widget.onChanged();
                                        }
                                        if (ctx3.mounted) {
                                          Navigator.pop(ctx3);
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        }),
                ),
              ],
            ),
          );
        });
      },
    );
  }

  Future<void> _deleteWallet(int id) async {
    final wallet = _wallets.where((w) => w['id'] == id).firstOrNull;
    final name = wallet?['name'] as String? ?? 'this wallet';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Wallet"),
        content: Text(
            "Delete \"$name\"? Any recorded balance history will also be removed."),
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
    await DBService.deleteWallet(id);
    final updated = await DBService.getWallets();
    if (mounted) setState(() => _wallets = updated);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _wallets.fold<double>(0, (s, w) => s + (w['balance'] as num));

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (_, ctrl) => Column(
          children: [
            const SizedBox(height: 12),
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("My Wallets",
                            style: TextStyle(
                                fontSize: 17, fontWeight: FontWeight.bold)),
                        Text("Tap to edit balance · Long-press to see history",
                            style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text("Total Liquid",
                          style:
                              TextStyle(fontSize: 11, color: Colors.grey[500])),
                      Text(CurrencyService.format(total),
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: cs.primary)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                controller: ctrl,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  // Existing wallets
                  ..._wallets.map((w) {
                    final bal = (w['balance'] as num).toDouble();
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      child: ListTile(
                        leading: Text(w['icon'] as String? ?? '💵',
                            style: const TextStyle(fontSize: 24)),
                        title: Text(w['name'] as String,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: Text(
                            bal > 0
                                ? CurrencyService.format(bal)
                                : "Tap to set balance",
                            style: TextStyle(
                                fontSize: 13,
                                color: bal > 0 ? cs.primary : Colors.grey,
                                fontWeight: bal > 0
                                    ? FontWeight.w600
                                    : FontWeight.normal)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.history, size: 18),
                              onPressed: () => _showHistory(w),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Balance history',
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () => _editBalance(w),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                            const SizedBox(width: 8),
                            // Don't allow deleting Cash on Hand or GCash (defaults)
                            if ((w['id'] as int) > 2)
                              IconButton(
                                icon: Icon(Icons.delete_outline,
                                    size: 18, color: Colors.red[300]),
                                onPressed: () => _deleteWallet(w['id'] as int),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                          ],
                        ),
                        onTap: () => _editBalance(w),
                        onLongPress: () => _showHistory(w),
                      ),
                    );
                  }),

                  // Add preset wallets not yet added
                  const Divider(),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text("Add wallet",
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                            fontWeight: FontWeight.w600)),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _presets
                        .where((p) => !_wallets.any((w) =>
                            (w['name'] as String).toLowerCase() ==
                            p.$1.toLowerCase()))
                        .map((p) => ActionChip(
                              avatar: Text(p.$3,
                                  style: const TextStyle(fontSize: 14)),
                              label: Text(p.$1,
                                  style: const TextStyle(fontSize: 12)),
                              onPressed: () => _addWallet(p.$1, p.$2, p.$3),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── N3: True Net Worth Card ───────────────────────────────────────────────────
/// Shows a 6-month rolling net worth trend using real data:
/// Net Worth = wallet_balances + goal_savings − debt_balances
class _NetWorthCard extends StatefulWidget {
  const _NetWorthCard();

  @override
  State<_NetWorthCard> createState() => _NetWorthCardState();
}

class _NetWorthCardState extends State<_NetWorthCard> {
  bool _loading = true;
  List<FlSpot> _spots = [];
  List<String> _labels = [];
  double _current = 0;
  double _minY = 0;
  double _maxY = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    final wallets = await DBService.getWallets();
    final goals = await DBService.getGoals();
    final debts = await DBService.getDebts(type: 'owe');
    final expenses = await DBService.getExpenses();
    final income = await DBService.getIncome();

    // Current snapshot
    final walletTotal = wallets.fold<double>(
        0, (s, w) => s + ((w['balance'] as num?)?.toDouble() ?? 0));
    final goalSavings = goals.fold<double>(
        0, (s, g) => s + ((g['current_amount'] as num?)?.toDouble() ?? 0));
    final debtTotal = debts.fold<double>(0, (s, d) {
      final amt = (d['amount'] as num?)?.toDouble() ?? 0;
      final paid = (d['paid_amount'] as num?)?.toDouble() ?? 0;
      return s + (amt - paid).clamp(0, double.infinity);
    });
    // Include installment plan remaining balances as liabilities
    // (GLoan, ShopeePayLater etc. are in installment_plans, not debts table)
    final installmentsRemaining =
        await DBService.getInstallmentsRemainingTotal();
    _current = walletTotal + goalSavings - debtTotal - installmentsRemaining;

    // Build 6-month rolling estimates
    // Each month: cumulative income − cumulative expenses for that month and prior
    final spots = <FlSpot>[];
    final labels = <String>[];

    // Use income entries and expense entries to estimate cumulative NW per month
    for (int m = 5; m >= 0; m--) {
      final dt = DateTime(now.year, now.month - m, 1);
      final monthKey = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

      // Income for this month
      final monthIncome = income
          .where((i) => (i['date'] as String? ?? '').startsWith(monthKey))
          .fold<double>(
              0, (s, i) => s + ((i['amount'] as num?)?.toDouble() ?? 0));

      // Expenses for this month
      final monthExp = expenses
          .where((e) => e.date.startsWith(monthKey))
          .fold<double>(0, (s, e) => s + e.amount);

      // Net for the month (income − expense) as delta
      spots.add(FlSpot((5 - m).toDouble(), monthIncome - monthExp));
      labels.add(
          '${dt.month.toString().padLeft(2, '0')}/${dt.year.toString().substring(2)}');
    }

    // Convert deltas to running NW from base (_current - sum of all deltas + each point's cumsum)
    // Recalculate as cumulative
    final totalDelta = spots.fold<double>(0, (s, sp) => s + sp.y);
    final base = _current - totalDelta;
    double running = base;
    final cumSpots = <FlSpot>[];
    for (final sp in spots) {
      running += sp.y;
      cumSpots.add(FlSpot(sp.x, running));
    }

    final allY = cumSpots.map((s) => s.y).toList();
    allY.sort();

    setState(() {
      _spots = cumSpots;
      _labels = labels;
      _minY = allY.first * (allY.first < 0 ? 1.15 : 0.85);
      _maxY = allY.last * (allY.last >= 0 ? 1.15 : 0.85);
      if (_maxY <= _minY) _maxY = _minY + 1000;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final isPositive = _current >= 0;

    return Container(
      padding: const EdgeInsets.all(16),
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
              Icon(Icons.account_balance_outlined, color: cs.primary, size: 16),
              const SizedBox(width: 8),
              const Text('Net Worth',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isPositive
                      ? Colors.green.withValues(alpha: 0.12)
                      : Colors.red.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  CurrencyService.format(_current),
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isPositive ? Colors.green : Colors.red),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Wallets + Savings − Debts',
            style: TextStyle(
                fontSize: 11, color: cs.onSurface.withValues(alpha: 0.5)),
          ),
          const SizedBox(height: 14),
          if (_spots.length >= 2)
            SizedBox(
              height: 120,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: 5,
                  minY: _minY,
                  maxY: _maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (v) => FlLine(
                      color: cs.outline.withValues(alpha: 0.12),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 22,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= _labels.length)
                            return const SizedBox.shrink();
                          return Text(_labels[i],
                              style: const TextStyle(fontSize: 9));
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipItems: (pts) => pts
                          .map((p) => LineTooltipItem(
                                CurrencyService.format(p.y),
                                const TextStyle(
                                    fontSize: 11, fontWeight: FontWeight.bold),
                              ))
                          .toList(),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: _spots,
                      isCurved: true,
                      color: isPositive ? Colors.green : Colors.red,
                      barWidth: 2.5,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        color: (isPositive ? Colors.green : Colors.red)
                            .withValues(alpha: 0.08),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Log income and expenses for at least 2 months to see the trend.',
                style: TextStyle(
                    fontSize: 12, color: cs.onSurface.withValues(alpha: 0.5)),
              ),
            ),
        ],
      ),
    );
  }
}
