import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shake/shake.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:async';
import '../widgets/peso_mascot.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../services/ai_chat_service.dart';
import '../services/db_service.dart';
import '../services/llm_service.dart';
import '../services/ocr_service.dart';
import '../services/peso_voice_service.dart';
import '../services/score_service.dart';
import '../services/barcode_lookup_service.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import '../services/voice_service.dart';
import '../services/event_bus.dart';
import '../services/currency_service.dart';
import '../services/debug_service.dart';
import '../services/remittance_service.dart';
import '../services/undo_service.dart';
import '../services/behavioral_feedback_service.dart';
import '../services/app_config.dart';
import '../services/analytics_service.dart';
import '../services/notification_service.dart';
import '../services/rate_limit_service.dart';
import '../main.dart' show themeService;
import '../models/expense.dart';
import '../widgets/info_button.dart';
import 'chat_history_screen.dart';
import 'smart_camera_screen.dart';
import 'package:local_auth/local_auth.dart';
import 'feedback_screen.dart';
import 'scan_review_screen.dart';
import 'add_expense_screen.dart';
import 'batch_manual_entry_screen.dart';
import 'bank_import_screen.dart';
import 'batch_image_import_screen.dart';

class AIScreen extends StatefulWidget {
  /// Optional message to pre-fill the input field on open.
  /// Used by contextual "Ask Peso" shortcuts across the app.
  final String? initialMessage;
  const AIScreen({super.key, this.initialMessage});

  @override
  State<AIScreen> createState() => _AIScreenState();
}

class _AIScreenState extends State<AIScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _voiceService = VoiceService();
  final List<Map<String, String>> _messages = [];
  bool _sending = false;
  bool _contextLoaded = false;
  // ── CLIPBOARD NUDGE ──────────────────────────────────────────────────────
  // Detects GCash/bank transaction text in clipboard on screen open
  String? _clipboardNudgeText; // null = no nudge shown
  bool _clipboardNudgeDismissed = false;
  bool _historyRestored =
      false; // prevents double-restoration on silent refreshes
  bool _clipboardCheckDone = false; // prevents redundant clipboard reads
  bool _isListening = false;
  String _topSpendingCategory = 'Food'; // dynamic what-if chip
  String? _lastUserMessage; // for retry button
  // ── SESSION SUMMARY CARD ─────────────────────────────────────────────────
  // Shows recorded/skipped/failed counts after each AI response with actions.
  bool _sessionSummaryDismissed = true; // true = hidden; false = shown
  List<AiSessionResultItem> _sessionSummaryItems = [];
  StreamSubscription? _eventSub;
  ShakeDetector? _shakeDetector;
  Timer? _debounceTimer;
  // ── AI ADVICE DISCLAIMER ─────────────────────────────────────────────────
  // One-time dialog shown before the first financial advice response.
  // Satisfies RA 11765 responsible-AI positioning: "not a licensed adviser".
  PesoMood _pesoChatMood = PesoMood.happy;
  bool _adviceDisclaimerShown = false;
  bool _privacyDisclaimerShown = false;

  @override
  void initState() {
    super.initState();
    _loadContext();
    // Pre-fill input if an initialMessage was provided by a contextual shortcut
    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _controller.text = widget.initialMessage!);
        }
      });
    }
    // _checkClipboardForTransaction is deferred to didChangeDependencies so
    // it only fires when the AI tab is actually opened, not at HomeScreen
    // startup (all tabs are pre-initialized in an IndexedStack on Android 12+
    // the clipboard read triggers an OS "pasted from clipboard" toast).
    _loadAdviceDisclaimerState(); // restore one-time advice disclaimer flag
    _loadPrivacyDisclaimerState(); // restore privacy disclosure flag
    _checkShareIntent(); // check if app was opened via Android share intent
    // Silently refresh AI context when data changes elsewhere (debounced)
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.expenseChanged ||
          event == AppEvent.budgetChanged ||
          event == AppEvent.incomeChanged ||
          event == AppEvent.goalChanged) {
        // Debounce: cancel previous timer, wait 200ms before refreshing
        // (reduced from 500ms — manual entries should reflect quickly)
        // Still debounced to avoid 12 rapid reloads during plan_salary_split
        _debounceTimer?.cancel();
        _debounceTimer = Timer(const Duration(milliseconds: 200), () {
          _loadContext(silent: true);
        });
      }
      // Clipboard check: deferred until the AI tab is first opened so the
      // Android 12+ "pasted from clipboard" OS toast does not appear on the
      // initial Home screen load.
      if (event == AppEvent.aiTabOpened && !_clipboardCheckDone) {
        _clipboardCheckDone = true;
        _checkClipboardForTransaction();
      }
    });
    // Shake to undo — firm shake threshold, shows confirmation sheet
    // Wrapped in try/catch — some devices don't support setAccelerationSamplingPeriod
    if (!kIsWeb) {
      try {
        _shakeDetector = ShakeDetector.autoStart(
          shakeThresholdGravity: 2.7,
          onPhoneShake: () {
            if (UndoService.canUndo && mounted) {
              _showUndoSheet();
            }
          },
        );
      } catch (_) {
        // Shake not supported on this device — feature silently disabled
      }
    }
  }

  @override
  void dispose() {
    _shakeDetector?.stopListening();
    _debounceTimer?.cancel();
    UndoService.clear();
    _eventSub?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Called when inherited widget dependencies change (also on first build).
  /// We defer the clipboard check here — after the first frame — so it only
  /// fires when the user has explicitly navigated to the AI tab, not during
  /// the HomeScreen's initial IndexedStack setup.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_clipboardCheckDone) {
      // Check if this screen is currently the active route.  In the
      // IndexedStack the route is always "current", so we additionally
      // require that the widget has been fully painted at least once before
      // reading the clipboard (WidgetsBinding post-frame).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_clipboardCheckDone) {
          _clipboardCheckDone = true;
          // Delay slightly so the clipboard read doesn't coincide with the
          // very first frame drawn on app launch (which is always tab 0).
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted) _checkClipboardForTransaction();
          });
        }
      });
    }
  }

  /// Checks clipboard for GCash/bank transaction text on screen open.
  void _setPesoChatMood(PesoMood mood, {int revertMs = 0}) {
    if (!mounted) return;
    setState(() => _pesoChatMood = mood);
    if (revertMs > 0) {
      Future.delayed(Duration(milliseconds: revertMs), () {
        if (mounted) setState(() => _pesoChatMood = PesoMood.happy);
      });
    }
  }

  PesoMood _moodFromReply(String reply) {
    final t = reply.toLowerCase();
    if (t.contains('🎉') ||
        t.contains('congratulations') ||
        t.contains('nabayaran') ||
        t.contains('goal reached') ||
        t.contains('badge') ||
        t.contains('unlocked')) {
      return PesoMood.celebrating;
    }
    if (t.contains('error') ||
        t.contains('sorry') ||
        t.contains('hindi ko') ||
        t.contains('failed') ||
        t.contains('unavailable')) {
      return PesoMood.sad;
    }
    if (t.contains('over budget') ||
        t.contains('nag-overspend') ||
        t.contains('lampas') ||
        t.contains('warning') ||
        t.contains('malapit na')) {
      return PesoMood.worried;
    }
    if (t.contains('great job') ||
        t.contains('galing') ||
        t.contains('consistent') ||
        t.contains('savings rate') ||
        t.contains('well done')) {
      return PesoMood.proud;
    }
    return PesoMood.happy;
  }

  /// Load the one-time advice disclaimer flag from DB.
  Future<void> _loadAdviceDisclaimerState() async {
    try {
      final seen = await DBService.getSetting('ai_advice_disclaimer_shown');
      if (seen == 'true' && mounted) {
        setState(() => _adviceDisclaimerShown = true);
      }
    } catch (_) {}
  }

  /// Load the one-time privacy disclosure flag from DB.
  Future<void> _loadPrivacyDisclaimerState() async {
    try {
      final seen = await DBService.getSetting('ai_privacy_disclosed');
      if (seen == 'true' && mounted) {
        setState(() => _privacyDisclaimerShown = true);
      }
    } catch (_) {}
  }

  /// Show the one-time privacy disclosure bottom sheet.
  /// Does NOT block sending — just informs the user, then returns.
  Future<void> _showPrivacyDisclaimer() async {
    final cs = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              const Text('🔒 About Peso AI',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(
                'When you send a message to Peso, your text is processed by an AI '
                'provider (Gemini, Groq, or your local server in Local AI mode).\n\n'
                'Your expense data and history are summarized locally and included '
                'as context — this helps Peso give you personalized answers.\n\n'
                'No data is sold or used for advertising. In Local AI mode, '
                'nothing leaves your device.\n\n'
                'You can change your AI provider anytime in Settings → AI Model.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: cs.onSurface.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    setState(() => _privacyDisclaimerShown = true);
                    await DBService.setSetting('ai_privacy_disclosed', 'true');
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: Text(AppLocalizations.of(context)!.gotIt),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () async {
                    // Mark seen even if user taps "Switch to Local AI" —
                    // they've acknowledged the disclosure either way.
                    setState(() => _privacyDisclaimerShown = true);
                    await DBService.setSetting('ai_privacy_disclosed', 'true');
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Switch to Local AI — go to Settings'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Show the one-time financial advice disclaimer dialog.
  /// Returns true if user accepted, false if dismissed.
  Future<bool> _showAdviceDisclaimer() async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Row(children: [
          const Text("⚠️ ", style: TextStyle(fontSize: 20)),
          Text(AppLocalizations.of(context)!.financialAdviceNotice),
        ]),
        content: const Text(
          "Peso gives general financial guidance based on your logged data — "
          "not professional financial advice.\n\n"
          "SmartSpend AI:\n"
          "• Is not a licensed financial adviser\n"
          "• Cannot predict market performance\n"
          "• May make errors — always verify important decisions\n\n"
          "For major financial decisions (loans, investments, insurance), "
          "consult a licensed professional.",
          style: TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context)!.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppLocalizations.of(context)!.iUnderstand),
          ),
        ],
      ),
    );
    if (result == true) {
      setState(() => _adviceDisclaimerShown = true);
      await DBService.setSetting('ai_advice_disclaimer_shown', 'true');
    }
    return result == true;
  }

  /// Check if the app was launched via Android ACTION_SEND share intent.
  /// If shared text looks like a financial transaction, route it to the
  /// same clipboard nudge banner used for manually copied text.
  static const _shareChannel =
      MethodChannel('com.lucidframe.smartspend_app/share_intent');

  Future<void> _checkShareIntent() async {
    try {
      final sharedText =
          await _shareChannel.invokeMethod<String>('getSharedText');
      if (sharedText == null || sharedText.trim().isEmpty) return;
      // Reuse clipboard nudge logic — set the shared text as the nudge text
      if (mounted) {
        setState(() {
          _clipboardNudgeText = sharedText.trim();
          _clipboardNudgeDismissed = false;
        });
      }
    } catch (_) {
      // Share intent not available (non-Android or no pending intent) — ignore
    }

    // Also listen for warm-start shares (app already running)
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedTextReceived') {
        final text = call.arguments as String?;
        if (text != null && text.isNotEmpty && mounted) {
          setState(() {
            _clipboardNudgeText = text.trim();
            _clipboardNudgeDismissed = false;
          });
        }
      }
    });
  }

  /// If detected, shows a non-intrusive banner offering to paste it into chat.
  Future<void> _checkClipboardForTransaction() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || text.length > 500) return;
      // Detect common GCash/bank SMS/notification patterns
      final lower = text.toLowerCase();
      final isFinancial = (lower.contains('gcash') ||
              lower.contains('bpi') ||
              lower.contains('bdo') ||
              lower.contains('maya') ||
              lower.contains('metrobank') ||
              lower.contains('unionbank') ||
              lower.contains('seabank') ||
              lower.contains('gotyme') ||
              lower.contains('tonik') ||
              lower.contains('paid') ||
              lower.contains('sent') ||
              lower.contains('received') ||
              lower.contains('transferred') ||
              lower.contains('transaction') ||
              lower.contains('deducted')) &&
          RegExp(r'\d{2,}').hasMatch(text); // has a number (likely amount)

      if (isFinancial && mounted) {
        setState(() {
          _clipboardNudgeText =
              text.length > 80 ? '${text.substring(0, 77)}...' : text;
          _clipboardNudgeDismissed = false;
        });
      }
    } catch (_) {} // clipboard access is best-effort
  }

  Future<void> _loadContext({bool silent = false}) async {
    if (!silent) setState(() => _contextLoaded = false);

    final currentMonth = DateFormat('yyyy-MM').format(DateTime.now());

    // Parallelize all independent DB reads
    final expensesFuture = DBService.getExpenses();
    final monthExpensesFuture = DBService.getExpenses(month: currentMonth);
    final budgetsFuture = DBService.getBudgets();
    final incomeFuture = DBService.getMonthlyIncome();
    final totalSpentFuture = DBService.getTotalSpent(month: currentMonth);
    final accountTypeFuture = DBService.getSetting('account_type');
    final goalsFuture = DBService.getGoals();
    final debtsFuture = DBService.getDebts();
    final recurringFuture = DBService.getRecurring();

    final expenses = await expensesFuture;
    final monthExpenses = await monthExpensesFuture;
    final budgets = await budgetsFuture;
    final income = await incomeFuture;
    final totalSpent = await totalSpentFuture;
    final accountType = (await accountTypeFuture) ?? 'employed';
    final goals = await goalsFuture;
    final debts = await debtsFuture;
    final recurring = await recurringFuture;

    // Compute authoritative all-time total and per-month totals from DB
    final allTimeTotal = expenses.fold<double>(0, (s, e) => s + e.amount);
    final monthlyTotals = <String, double>{};
    for (final e in expenses) {
      try {
        final d = DateTime.parse(e.date);
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        monthlyTotals[key] = (monthlyTotals[key] ?? 0) + e.amount;
      } catch (_) {}
    }

    // NI-4: Load quiz challenge for personalization
    final quizChallenge = await DBService.getSetting('quiz_challenge') ?? '';
    // Load installments for AI context
    List<Map<String, dynamic>> installments = [];
    try {
      final db = await DBService.getDB();
      installments = await db.query('installments', orderBy: 'start_date DESC');
    } catch (_) {}
    // Load installment_plans (ShopeePayLater, GLoan, HomeCredit, etc.) — separate from legacy installments
    List<Map<String, dynamic>> installmentPlans = [];
    try {
      final db = await DBService.getDB();
      installmentPlans =
          await db.query('installment_plans', orderBy: 'created_at DESC');
    } catch (_) {}
    // Load wallets for AI context
    List<Map<String, dynamic>> wallets = [];
    try {
      wallets = await DBService.getWallets();
    } catch (_) {}
    // Load custom categories for AI context
    List<String> customCategories = [];
    try {
      final cats = await DBService.getCustomCategories();
      customCategories = cats.map((c) => c['name'] as String).toList();
    } catch (_) {}

    // FC-1: Load today's mood for AI context
    int? todayMoodScore;
    String? todayMoodNote;
    try {
      final mood = await DBService.getTodayMood();
      if (mood != null) {
        todayMoodScore = mood['mood_score'] as int?;
        todayMoodNote = mood['note'] as String?;
      }
    } catch (_) {}
    // Load insurance policies for AI context
    List<Map<String, dynamic>> insurancePolicies = [];
    try {
      insurancePolicies = await DBService.getInsurancePolicies();
    } catch (_) {}

    // Load auto-categorization rules for AI context
    List<Map<String, dynamic>> categoryRules = [];
    try {
      categoryRules = await DBService.getCategoryRules();
    } catch (_) {}

    // Load gap-awareness data for AI context
    int gapPenaltyDays = 0;
    int gapCleanDays = 0;
    try {
      gapPenaltyDays =
          int.tryParse(await DBService.getSetting(kGapPenaltyKey) ?? '0') ?? 0;
      gapCleanDays =
          int.tryParse(await DBService.getSetting(kGapCleanKey) ?? '0') ?? 0;
    } catch (_) {}

    // Load lightweight mode + all spending limits for AI context
    final incomeWalletMode = await DBService.getIncomeWalletMode();
    final allLimits = await DBService.getAllLimits();
    final allSpent = await DBService.getAllSpent();
    // Use tightest active limit for FHS lightweight Spending Restraint component
    final tightest = await DBService.getTightestLimit();
    final spendingLimit = tightest['limit'] as double;
    final spendingLimitPeriod = tightest['period'] as String;
    final spentInPeriod = tightest['spent'] as double;
    final incomeFreq =
        (await DBService.getSetting('income_frequency')) ?? 'monthly';
    final spentMap = <String, double>{};
    for (final e in monthExpenses) {
      spentMap[e.category] = (spentMap[e.category] ?? 0) + e.amount;
    }

    final expenseData = monthExpenses
        .map(
            (e) => {'amount': e.amount, 'category': e.category, 'date': e.date})
        .toList();
    final rawScore = ScoreService.calculateScore(
      expenseData,
      budgets: budgets,
      monthlyIncome: incomeWalletMode ? income : 0,
      incomeFrequency: incomeFreq,
      lightweightMode: !incomeWalletMode,
      spendingLimit: spendingLimit,
      spendingLimitPeriod: spendingLimitPeriod,
    );
    final score = await ScoreService.applyAllAdjustments(rawScore);
    final fhsBreakdown = ScoreService.getBreakdown(
      expenseData,
      budgets: budgets,
      monthlyIncome: incomeWalletMode ? income : 0,
      incomeFrequency: incomeFreq,
      lightweightMode: !incomeWalletMode,
      spendingLimit: spendingLimit,
      spendingLimitPeriod: spendingLimitPeriod,
    );

    AIChatService.setFullContext(
      expenses: expenses
          .take(
              100) // keep context compact — recent 10 detailed + older summarized by category
          .map((e) => {
                'item_name': e.itemName,
                'category': e.category,
                'amount': e.amount,
                'date': e.date,
                'shop_name': e.shopName ?? '',
                'notes': e.notes ?? '',
                'is_want': e.isWant == true ? 1 : 0,
              })
          .toList(),
      monthExpenses: monthExpenses
          .take(100)
          .map((e) => {
                'item_name': e.itemName,
                'category': e.category,
                'amount': e.amount,
                'date': e.date,
                'payment_method': e.paymentMethod ?? 'Cash',
              })
          .toList(),
      budgets: budgets
          .map((b) => {
                'category': b.category,
                'budget': b.amount,
                'spent': spentMap[b.category] ?? 0,
              })
          .toList(),
      monthlyIncome: income,
      healthScore: score,
      totalSpent: totalSpent,
      accountType: accountType,
      goals: goals,
      debts: debts,
      recurring: recurring,
      installments: installments,
      installmentPlans: installmentPlans,
      customCategories: customCategories,
      wallets: wallets,
      todayMoodScore: todayMoodScore,
      todayMoodNote: todayMoodNote,
      quizChallenge: quizChallenge,
      allTimeTotal: allTimeTotal,
      monthlyTotals: monthlyTotals,
      fhsBreakdown: fhsBreakdown,
      insurancePolicies: insurancePolicies,
      gapPenaltyDays: gapPenaltyDays,
      gapCleanDays: gapCleanDays,
      incomeWalletMode: incomeWalletMode,
      spendingLimit: spendingLimit,
      spendingLimitPeriod: spendingLimitPeriod,
      spentInPeriod: spentInPeriod,
      allLimits: allLimits,
      allSpent: allSpent,
      categoryRules: categoryRules,
    );

    // Restore chat history into AI memory on first load only
    // (not on silent refreshes — that would reset the conversation)
    if (!silent && !_historyRestored) {
      _historyRestored = true;
      // Load only the current session's messages for display
      int sessionId = -1;
      try {
        sessionId = await DBService.getCurrentSessionId();
      } catch (_) {}
      final savedHistory = sessionId >= 0
          ? await DBService.getChatHistoryBySession(sessionId, limit: 50)
          : await DBService.getChatHistory(limit: 50);
      if (savedHistory.isNotEmpty) {
        AIChatService.restoreHistory(savedHistory);
        if (mounted) {
          setState(() {
            for (final msg in savedHistory) {
              final rawText = msg['message'] as String;
              // Decode persisted error metadata prefix:
              // "||ERR:{...json...}||<display text>"
              if (rawText.startsWith('||ERR:')) {
                try {
                  final sepIdx = rawText.indexOf('||', 6);
                  if (sepIdx != -1) {
                    final metaJson = rawText.substring(6, sepIdx);
                    final displayText = rawText.substring(sepIdx + 2);
                    final meta = jsonDecode(metaJson) as Map<String, dynamic>;
                    _messages.add({
                      "role": msg['role'] as String,
                      "text": displayText,
                      "is_error": meta['is_error'] as String? ?? 'true',
                      "error_type": meta['error_type'] as String? ?? 'other',
                      "original_user_msg":
                          meta['original_user_msg'] as String? ?? '',
                    });
                    continue;
                  }
                } catch (_) {
                  // Malformed prefix — fall through to plain text
                }
              }
              _messages.add({
                "role": msg['role'] as String,
                "text": rawText,
                "ts": ((msg['timestamp'] as String?) ?? '').length >= 10
                    ? (msg['timestamp'] as String).substring(0, 10)
                    : DateTime.now().toIso8601String().substring(0, 10),
              });
            }
          });
          // Scroll to bottom after restoring history
          WidgetsBinding.instance
              .addPostFrameCallback((_) => _scrollToBottom());
        }
      }
    }

    if (mounted) {
      // Derive top spending category for dynamic what-if chip
      // Exclude 'Others' and 'Bills' — not actionable for "what if I cut X"
      const _skipCats = {'Others', 'Bills', 'Education'};
      final catTotals = <String, double>{};
      for (final e in expenses.take(50)) {
        if (!_skipCats.contains(e.category)) {
          catTotals[e.category] = (catTotals[e.category] ?? 0) + e.amount;
        }
      }
      final topCat = catTotals.entries.isEmpty
          ? 'Food'
          : (catTotals.entries.toList()
                ..sort((a, b) => b.value.compareTo(a.value)))
              .first
              .key;
      setState(() {
        _contextLoaded = true;
        _topSpendingCategory = topCat;
      });
    }
  }

  void _showUndoSheet() {
    final action = UndoService.last;
    if (action == null) return;
    final secondsLeft =
        60 - DateTime.now().difference(action.timestamp).inSeconds;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.undo, size: 36, color: Colors.orange),
            const SizedBox(height: 12),
            const Text("Undo last AI action?",
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(
              "Action: ${action.type.replaceAll('_', ' ')}\n"
              "Window: $secondsLeft seconds remaining",
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("Cancel"),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.undo),
                    label: const Text("Undo"),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange,
                        foregroundColor: Colors.white),
                    onPressed: () async {
                      Navigator.pop(context);
                      final ok = await UndoService.undo();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(
                              ok ? "Action undone ✓" : "Undo window expired"),
                          backgroundColor: ok ? Colors.green : Colors.orange,
                          behavior: SnackBarBehavior.floating,
                        ));
                        if (ok) await _loadContext(silent: true);
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _send({String? retryText}) async {
    final text = retryText ?? _controller.text.trim();
    if (text.isEmpty || _sending) return;

    // ── PRIVACY DISCLAIMER — show once on first ever AI message sent ──
    if (!_privacyDisclaimerShown) {
      await _showPrivacyDisclaimer();
    }

    // ── ADVICE DISCLAIMER — show once before first financial advice query ──
    // Detects advice-type queries before sending; shows dialog only once ever.
    if (!_adviceDisclaimerShown) {
      final taskType = AIChatService.detectTaskTypePublic(text);
      if (taskType == 'financial_advice') {
        final accepted = await _showAdviceDisclaimer();
        if (!accepted) return; // user cancelled — don't send
      }
    }

    setState(() {
      _messages.add({
        "role": "user",
        "text": text,
        "ts": DateTime.now().toIso8601String().substring(0, 10),
      });
      _sending = true;
      _lastUserMessage = text;
    });
    if (retryText == null) _controller.clear();
    _scrollToBottom();
    if (retryText == null) {
      AnalyticsService.logAiMessage(AppConfig.effectiveModelId);
    }

    try {
      // Track session message count for chat_session_10 badge
      try {
        final prefs = await SharedPreferences.getInstance();
        final count = (prefs.getInt('peso_session_msg_count') ?? 0) + 1;
        await prefs.setInt('peso_session_msg_count', count);
      } catch (_) {}

      // Save user message to DB immediately — so it persists even if AI fails
      await DBService.saveChatMessage(role: 'user', message: text);

      // Always refresh context from live DB before sending — fixes stale data
      await _loadContext(silent: true);

      _setPesoChatMood(PesoMood.thinking);
      final (reply, actions) = await AIChatService.sendMessage(text);
      _setPesoChatMood(_moodFromReply(reply), revertMs: 2500);

      // Apply action allowlist — chat context allows all 34 actions.
      // Import/OCR contexts (when routed here) only allow expense logging.
      final filteredActions =
          AIChatService.filterActionsBySource(actions, 'chat');

      // Execute all filtered actions immediately
      for (final action in filteredActions) {
        await _executeAction(action);
      }
      // Refresh context after actions so next message sees updated DB
      if (filteredActions.isNotEmpty) await _loadContext(silent: true);

      await DBService.saveChatMessage(role: 'ai', message: reply);

      if (mounted) {
        final resultItems = AIChatService.lastResponseItems;
        setState(() {
          _messages.add({
            "role": "ai",
            "text": reply,
            "ts": DateTime.now().toIso8601String().substring(0, 10),
          });
          _lastUserMessage = null; // clear retry on success
          // Show session summary card if any actions were logged/skipped
          if (resultItems.isNotEmpty) {
            _sessionSummaryItems = List.from(resultItems);
            _sessionSummaryDismissed = false;
          }
          // Show quick undo snackbar if something was logged (shake also works)
          if (filteredActions.any((a) =>
                  a.type == 'log_expense' ||
                  a.type == 'log_multiple_expenses') &&
              UndoService.canUndo) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              duration: const Duration(seconds: 5),
              behavior: SnackBarBehavior.floating,
              content: const Text('Expense logged ✅'),
              action: SnackBarAction(
                label: 'Undo',
                onPressed: () async {
                  final undone = await UndoService.undo();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      duration: const Duration(seconds: 2),
                      behavior: SnackBarBehavior.floating,
                      content:
                          Text(undone ? 'Undone ✓' : 'Undo window expired'),
                    ));
                    if (undone) _loadContext(silent: true);
                  }
                },
              ),
            ));
          }
        });
        _scrollToBottom();
      }
    } catch (e) {
      final errMsg = e.toString().replaceAll('Exception: ', '');
      final isTimeout = errMsg.contains('timed out') ||
          errMsg.contains('timeout') ||
          errMsg.contains('SocketException') ||
          errMsg.contains('connection');
      final isAuthError = errMsg.contains('401') ||
          errMsg.contains('402') ||
          errMsg.contains('403') ||
          errMsg.contains('payment_required') ||
          errMsg.contains('Payment required');
      final isLimitError = errMsg.contains('Daily AI limit') ||
          errMsg.contains('429') ||
          errMsg.contains('rate limit') ||
          errMsg.contains('all models');

      // ── SILENT AUTO-RETRY ON TIMEOUT ──────────────────────────────────────
      // Timeouts and connection errors mean the current provider is slow/down.
      // Silently switch to the next provider and retry once before showing any
      // error to the user. This mirrors what sendMessage already does for 401/429.
      // Only do this on the first failure (not if we already retried).
      if ((isTimeout || isAuthError) && !errMsg.contains('all models')) {
        final switched = AppConfig.autoFallback();
        if (switched) {
          // Remove the "user message" bubble we already added, re-send silently
          // with the next provider — user sees nothing except a slight delay.
          try {
            // Show a brief "switching model" indicator in the input hint
            if (mounted) setState(() {}); // trigger rebuild for label update
            final (reply, actions) =
                await AIChatService.sendMessage(text, isFallbackRetry: true);
            final filteredActions =
                AIChatService.filterActionsBySource(actions, 'chat');
            for (final action in filteredActions) {
              await _executeAction(action);
            }
            if (filteredActions.isNotEmpty) await _loadContext(silent: true);
            await DBService.saveChatMessage(role: 'ai', message: reply);
            if (mounted) {
              final retryResultItems = AIChatService.lastResponseItems;
              setState(() {
                _messages.add({
                  "role": "ai",
                  "text": reply,
                  "ts": DateTime.now().toIso8601String().substring(0, 10),
                });
                _lastUserMessage = null;
                if (retryResultItems.isNotEmpty) {
                  _sessionSummaryItems = List.from(retryResultItems);
                  _sessionSummaryDismissed = false;
                }
              });
              _scrollToBottom();
            }
            return; // success on retry — don't show error
          } catch (_) {
            // Retry also failed — fall through to show error
          }
        }
      }

      // Determine failure type for appropriate messaging
      String errorText;
      String errorType;
      if (isTimeout) {
        errorText =
            "⏱️ All AI providers timed out — your connection may be slow. Tap Retry to try again.";
        errorType = 'timeout';
      } else if (isAuthError) {
        errorText =
            "🔑 All AI providers failed authentication. Check Firebase Remote Config for updated keys.";
        errorType = 'auth';
      } else if (isLimitError) {
        errorText =
            "📊 Daily AI limit reached across all models. The AI can't respond right now.";
        errorType = 'limit';
      } else {
        errorText = "⚠️ The AI couldn't respond right now. ($errMsg)";
        errorType = 'other';
      }

      // Save error to DB so it persists, including metadata needed to
      // restore the Retry / Switch Model / Log Manually action buttons.
      // We encode the metadata as a compact JSON prefix on the message string:
      // "||ERR:{"is_error":"true","error_type":"auth","original_user_msg":"..."}||<display text>"
      // The restore logic in _loadContext strips the prefix for display but
      // injects the metadata keys back into the message map.
      try {
        final meta = {
          'is_error': 'true',
          'error_type': errorType,
          'original_user_msg': text,
        };
        final encoded = '||ERR:${jsonEncode(meta)}||$errorText';
        await DBService.saveChatMessage(role: 'ai', message: encoded);
      } catch (_) {
        // Fallback: save plain text if encoding fails
        try {
          await DBService.saveChatMessage(role: 'ai', message: errorText);
        } catch (_) {}
      }

      if (mounted) {
        _setPesoChatMood(PesoMood.sad, revertMs: 2000);
        setState(() => _messages.add({
              "role": "ai",
              "text": errorText,
              "is_error": "true",
              "error_type": errorType,
              "original_user_msg": text,
              "ts": DateTime.now().toIso8601String().substring(0, 10),
            }));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _executeAction(AIAction action) async {
    try {
      switch (action.type) {
        case 'set_budget':
          final category = action.params['category'] as String?;
          final amount = (action.params['amount'] as num?)?.toDouble();
          if (category != null && amount != null && amount > 0) {
            // Record previous budget for undo
            final prevBudgets = await DBService.getBudgets();
            final prev =
                prevBudgets.where((b) => b.category == category).firstOrNull;
            await DBService.setBudget(category, amount, source: 'ai');
            UndoService.record(UndoableAction(
              type: 'set_budget',
              snapshot: {
                'category': category,
                'prev_amount': prev?.amount,
              },
            ));
            _showActionSnackbar(
                "Budget set: $category → ${CurrencyService.format(amount)}");
          }
          break;

        case 'set_income':
          final amount = (action.params['amount'] as num?)?.toDouble();
          if (amount != null && amount > 0) {
            await DBService.setMonthlyIncome(amount, source: 'ai');
            fireEvent(AppEvent.incomeChanged); // notify all screens
            _showActionSnackbar(
                "Income updated to ${CurrencyService.format(amount)}/mo");
          }
          break;

        case 'log_expense':
          final itemName = action.params['item_name'] as String? ?? 'Expense';
          final category = action.params['category'] as String? ?? 'Others';
          final amount = (action.params['amount'] as num?)?.toDouble();
          final shopName = action.params['shop_name'] as String?;
          if (amount != null && amount > 0) {
            final now = DateTime.now();
            // Support custom date from AI (e.g., "I spent 50 yesterday")
            final customDate = action.params['date'] as String?;
            final customTime = action.params['time'] as String?;
            final expenseDate =
                customDate ?? now.toIso8601String().substring(0, 10);
            // Validate customTime — only accept HH:mm or HH:mm:ss format.
            // The AI occasionally returns natural-language strings like
            // "after brunch" or "morning" which corrupt the time field.
            final timeRegex = RegExp(r'^\d{1,2}:\d{2}(:\d{2})?$');
            final expenseTime =
                (customTime != null && timeRegex.hasMatch(customTime.trim()))
                    ? customTime.trim()
                    : now.toIso8601String().substring(11, 19);

            // ── DB-LEVEL DUPLICATE GUARD ─────────────────────────────────────
            // Reject if identical (name + amount + date) was already saved
            // within the last 90 seconds — catches AI double-fire on retry.
            // Does NOT block legitimate repeat purchases (different day / hour).
            //
            // ALSO: cross-session duplicate guard — if the exact same item +
            // amount + date already exists (logged via screenshot import, a
            // previous chat session, or manual entry), skip silently.
            // This catches cases like Steam games logged twice via chat + batch
            // import without relying on a time window.
            try {
              final db = await DBService.getDB();
              // 1. 90-second window guard (same session rapid-fire)
              final cutoff =
                  now.subtract(const Duration(seconds: 90)).toIso8601String();
              final recentDup = await db.rawQuery(
                '''SELECT id FROM expenses
                   WHERE LOWER(item_name) = LOWER(?)
                     AND ABS(amount - ?) < 0.01
                     AND date = ?
                     AND COALESCE(updated_at, '1970-01-01') >= ?
                   LIMIT 1''',
                [itemName, amount, expenseDate, cutoff],
              );
              if (recentDup.isNotEmpty) {
                // Silently skip — duplicate within 90-second window
                break;
              }
              // 2. Cross-session guard — blocks re-importing the same item from
              // screenshots, GCash history, or batch imports. Also prevents the
              // same AI-logged entry from a prior session being double-fired.
              //
              // IMPORTANT: this guard must NOT block legitimate same-day repeats
              // (e.g. two jeepney fares at ₱30 each, two coffees, etc.).
              // Strategy: only block if the existing record is NOT a very-recent
              // AI-logged entry (i.e. it was imported, manually entered, or logged
              // in a previous session that ended > 5 minutes ago).
              // Recent AI entries from this session are already caught by the 90s
              // window guard above — so here we only block older duplicates.
              final fiveMinAgo =
                  now.subtract(const Duration(minutes: 5)).toIso8601String();
              final crossSessionDup = await db.rawQuery(
                '''SELECT id FROM expenses
                   WHERE LOWER(item_name) = LOWER(?)
                     AND ABS(amount - ?) < 0.01
                     AND date = ?
                     AND NOT (ai_generated = 1 AND COALESCE(updated_at, '1970-01-01') >= ?)
                   LIMIT 1''',
                [itemName, amount, expenseDate, fiveMinAgo],
              );
              if (crossSessionDup.isNotEmpty) {
                // Record in session skipped log so AI knows this item exists in DB
                AIChatService.recordSkippedDuplicate(itemName, expenseDate);
                // Show a brief toast so the user knows we skipped it, not
                // an error — this is expected when re-importing the same data.
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        '⚠️ "$itemName" on $expenseDate already logged — skipped duplicate.',
                        style: const TextStyle(fontSize: 13),
                      ),
                      duration: const Duration(seconds: 3),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
                break;
              }
            } catch (_) {
              // Guard failure is non-fatal — proceed with insert
            }
            // FC-3: Use is_want from AI response if provided, otherwise infer from category
            int isWant;
            if (action.params.containsKey('is_want')) {
              final rawWant = action.params['is_want'];
              // Handle both bool and string representations
              if (rawWant is bool) {
                isWant = rawWant ? 1 : 0;
              } else if (rawWant is String) {
                isWant = rawWant.toLowerCase() == 'true' ? 1 : 0;
              } else {
                // Fall back to category-based inference
                const wantCats = [
                  'Shopping',
                  'Entertainment',
                  'Gaming',
                  'Clothing',
                  'Gifts',
                  'Travel'
                ];
                isWant = wantCats.contains(category) ? 1 : 0;
              }
            } else {
              // Fallback: Shopping/Entertainment/Gaming/Clothing/Gifts/Travel = Want, others = Need
              const wantCategories = [
                'Shopping',
                'Entertainment',
                'Gaming',
                'Clothing',
                'Gifts',
                'Travel'
              ];
              isWant = wantCategories.contains(category) ? 1 : 0;
            }
            await DBService.insertExpense({
              'item_name': itemName,
              'category': category,
              'amount': amount,
              'date': expenseDate,
              'time': expenseTime,
              'payment_method':
                  action.params['payment_method'] as String? ?? 'Cash',
              'shop_name': shopName,
              'notes': 'Logged via AI chat',
              'ai_generated': 1,
              // Confidence varies by category quality:
              // 1.0 = matched user-defined rule
              // 0.9 = AI gave specific category (not Others)
              // 0.65 = category is Others (AI couldn't classify)
              'confidence_score': category == 'Others' ? 0.65 : 0.9,
              'is_want': isWant,
            });
            // Record in per-response result card
            AIChatService.recordSuccessItem(
                itemName, amount, expenseDate, category);
            // Record for undo — get the inserted ID
            try {
              final db = await DBService.getDB();
              final rows = await db
                  .rawQuery('SELECT id FROM expenses ORDER BY id DESC LIMIT 1');
              if (rows.isNotEmpty) {
                UndoService.record(UndoableAction(
                  type: 'log_expense',
                  snapshot: {
                    'ids': [rows.first['id'] as int]
                  },
                ));
              }
            } catch (_) {}
            _showActionSnackbar(
                "Logged: $itemName ${CurrencyService.format(amount)}");

            // Auto-deduct from matching wallet based on payment method
            // Only deduct for today's entries — past-date expenses didn't
            // affect the current wallet balance at the time they happened.
            try {
              final autoDeductSetting =
                  await DBService.getSetting('wallet_auto_deduct');
              if (autoDeductSetting == 'false') throw Exception('disabled');
              if (expenseDate !=
                  DateTime.now().toIso8601String().substring(0, 10))
                throw Exception('backdated');
              // Optional confirm-before-deduct (same as manual entry)
              final confirmDeduct =
                  await DBService.getSetting('wallet_confirm_deduct') == 'true';
              final minAmountStr =
                  await DBService.getSetting('wallet_confirm_min_amount');
              final minAmount = double.tryParse(minAmountStr ?? '') ?? 10.0;
              final paymentMethod =
                  action.params['payment_method'] as String? ?? 'Cash';
              String? walletName;
              if (paymentMethod == 'Cash' || paymentMethod == 'cash') {
                walletName = 'Cash on Hand';
              } else if (paymentMethod == 'GCash' || paymentMethod == 'gcash') {
                walletName = 'GCash';
              } else if (paymentMethod == 'Maya' || paymentMethod == 'maya') {
                walletName = 'Maya';
              } else if (paymentMethod == 'GrabPay') {
                walletName = 'GrabPay';
              } else if (paymentMethod == 'ShopeePay') {
                walletName = 'ShopeePay';
              }
              if (walletName != null) {
                final wallet = await DBService.findWalletByName(walletName);
                if (wallet != null && (wallet['balance'] as num) > 0) {
                  // Only show deduct dialog for amounts at or above the user-configured
                  // minimum (default ₱10). Users who want confirmation on every amount
                  // can set the threshold to ₱0 in Settings.
                  final shouldConfirm = confirmDeduct && amount >= minAmount;
                  // Optional confirm-before-deduct dialog
                  if (shouldConfirm && mounted) {
                    final bal = (wallet['balance'] as num).toDouble();
                    final proceed = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Deduct from wallet?'),
                        content: Text(
                            'Deduct ${CurrencyService.format(amount)} from '
                            '$walletName?\n\nCurrent balance: ${CurrencyService.format(bal)}'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Skip')),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Deduct')),
                        ],
                      ),
                    );
                    if (proceed != true) throw Exception('user_skipped');
                  }
                  final oldBal = (wallet['balance'] as num).toDouble();
                  final newBal = (oldBal - amount).clamp(0.0, double.infinity);
                  await DBService.setWalletBalance(wallet['id'] as int, newBal,
                      reason:
                          'Auto-deduct: $itemName ₱${amount.toStringAsFixed(2)}',
                      source: 'auto_deduct');
                  // Link the expense row to this wallet deduction
                  try {
                    final db = await DBService.getDB();
                    final lastRows = await db.rawQuery(
                        'SELECT id FROM expenses ORDER BY id DESC LIMIT 1');
                    if (lastRows.isNotEmpty) {
                      await DBService.linkExpenseToWallet(
                          lastRows.first['id'] as int,
                          wallet['id'] as int,
                          amount);
                    }
                  } catch (_) {}
                  // Show snackbar confirmation with undo
                  if (mounted) {
                    final walletId = wallet['id'] as int;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          '💳 Deducted from $walletName → ₱${newBal.toStringAsFixed(2)}'),
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 5),
                      action: SnackBarAction(
                        label: 'Undo',
                        onPressed: () async {
                          await DBService.setWalletBalance(walletId, oldBal,
                              reason: 'Undo deduct', source: 'manual_undo');
                          fireEvent(AppEvent.incomeChanged);
                        },
                      ),
                    ));
                  }
                }
              }
            } catch (_) {}
            // ── DATE GUARD: only fire per-transaction warnings for current-period entries ──
            // Logging a historical expense (last month, last year) should not
            // trigger budget alerts, "that's higher than usual", or price memory
            // snackbars — those compare against current-period limits/averages.
            final expenseDateKey =
                expenseDate; // already set above (YYYY-MM-DD)
            final currentDayKey =
                DateTime.now().toIso8601String().substring(0, 10);
            final currentMonthKey =
                DateTime.now().toIso8601String().substring(0, 7);
            final isCurrentMonth = expenseDateKey.startsWith(currentMonthKey);
            final isCurrentDay = expenseDateKey == currentDayKey;

            try {
              final allExp = await DBService.getExpenses();
              final catAmounts = allExp
                  .where((e) => e.category == category && e.amount > 0)
                  .map((e) => e.amount)
                  .toList();
              if (isCurrentMonth && catAmounts.length >= 3) {
                final avg =
                    catAmounts.reduce((a, b) => a + b) / catAmounts.length;
                if (amount > avg * 2.5) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "⚠️ That's higher than your usual $category spend of ${CurrencyService.format(avg.roundToDouble())}"),
                      backgroundColor: Colors.orange,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                    ));
                  }
                }
              }
              // Price Memory — only show for current-day entries
              if (isCurrentDay) {
                final sameItems = allExp
                    .where((e) =>
                        e.itemName.toLowerCase() == itemName.toLowerCase() &&
                        e.amount > 0 &&
                        e.amount != amount)
                    .toList();
                if (sameItems.isNotEmpty && mounted) {
                  final lastPrice = sameItems.first.amount;
                  if (amount > lastPrice * 1.15) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "📈 Price up: $itemName was ${CurrencyService.format(lastPrice)} last time (+${((amount / lastPrice - 1) * 100).toStringAsFixed(0)}%)"),
                      backgroundColor: Colors.orange,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 3),
                    ));
                  }
                }
              }
            } catch (_) {}

            // Budget insight — only for current-month entries
            if (isCurrentMonth) {
              try {
                final budgets = await DBService.getBudgets();
                final budget =
                    budgets.where((b) => b.category == category).firstOrNull;
                if (budget != null && budget.amount > 0) {
                  final currentMonth =
                      DateFormat('yyyy-MM').format(DateTime.now());
                  final catExpenses = await DBService.getExpensesByCategory(
                      category,
                      month: currentMonth);
                  final catTotal =
                      catExpenses.fold<double>(0, (s, e) => s + e.amount);
                  final ratio = catTotal / budget.amount;
                  if (ratio >= 1.0 && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "🚨 $category budget exceeded! Spent ${CurrencyService.format(catTotal)} of ${CurrencyService.format(budget.amount)} budget."),
                      backgroundColor: Colors.red,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 5),
                    ));
                  } else if (ratio >= 0.8 && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "⚠️ $category budget at ${(ratio * 100).toStringAsFixed(0)}% — ${CurrencyService.format(budget.amount - catTotal)} remaining."),
                      backgroundColor: Colors.orange,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                    ));
                  }
                }
              } catch (_) {}
            } // end isCurrentMonth budget check

            // ── GUARDRAIL: register this action in the session fingerprint log ──
            // Prevents the model from re-firing the same item in subsequent turns.
            AIChatService.recordFiredAction(itemName, amount, expenseDate);

            // BF-3: Purchase commentary — show contextual snackbar after logging
            // Replaces the generic "Logged: X ₱Y" with context-aware feedback.
            if (mounted && isCurrentDay) {
              try {
                final commentary =
                    await BehavioralFeedbackService.getPurchaseCommentary(
                  itemName: itemName,
                  category: category,
                  amount: amount,
                  isWant:
                      (action.params['want_need'] as String?)?.toLowerCase() ==
                          'want',
                  date: expenseDate,
                );
                if (commentary != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Row(
                      children: [
                        Text(commentary.emoji,
                            style: const TextStyle(fontSize: 18)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(commentary.message,
                              style: const TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    behavior: SnackBarBehavior.floating,
                    backgroundColor: commentary.tone == CommentaryTone.nudge
                        ? Colors.orange[700]
                        : commentary.tone == CommentaryTone.praise
                            ? Colors.green[700]
                            : null,
                    duration: const Duration(seconds: 4),
                    margin: const EdgeInsets.all(12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ));
                  return; // skip the default action snackbar
                }
              } catch (_) {}
            }
          }
          break;

        case 'add_goal':
          final name = action.params['name'] as String?;
          final target = (action.params['target'] as num?)?.toDouble();
          if (name != null && target != null && target > 0) {
            await DBService.insertGoal({
              'name': name,
              'target_amount': target,
              'current_amount': 0.0,
              'start_date': DateTime.now().toIso8601String().substring(0, 10),
              'created_at': DateTime.now().toIso8601String(),
            });
            // Record for undo
            try {
              final goals = await DBService.getGoals();
              if (goals.isNotEmpty) {
                UndoService.record(UndoableAction(
                  type: 'add_goal',
                  snapshot: {'id': goals.first['id'] as int},
                ));
                // Wire auto_remind notification: show a monthly reminder for new goals
                // only when this month's contributions are below the monthly target.
                if (!kIsWeb) {
                  final newGoal = goals.first;
                  final monthlyTarget =
                      (newGoal['monthly_target'] as num?)?.toDouble() ?? 0;
                  if (monthlyTarget > 0) {
                    // Guard: skip if user already contributed >= target this month
                    final now = DateTime.now();
                    final monthKey =
                        '${now.year}-${now.month.toString().padLeft(2, '0')}';
                    double contributed = 0;
                    try {
                      final history =
                          await DBService.getGoalContributionHistory(
                              newGoal['id'] as int);
                      for (final h in history) {
                        final ts = h['timestamp'] as String? ?? '';
                        if (ts.startsWith(monthKey)) {
                          contributed += (h['delta'] as num?)?.toDouble() ?? 0;
                        }
                      }
                    } catch (_) {}
                    if (contributed < monthlyTarget) {
                      await NotificationService.scheduleGoalReminder(
                        goalId: newGoal['id'] as int,
                        goalName: name,
                        shortfall: monthlyTarget - contributed,
                      );
                    }
                  }
                }
              }
            } catch (_) {}
            _showActionSnackbar(
                "Goal created: $name (${CurrencyService.format(target)})");
          }
          break;

        case 'set_account_type':
          final accountType = action.params['account_type'] as String?;
          if (accountType != null) {
            await DBService.setSetting('account_type', accountType);
            fireEvent(AppEvent.incomeChanged);
            _showActionSnackbar("Account type updated to $accountType");
          }
          break;

        case 'update_goal':
          // Contribute an amount to a savings goal, or update its deadline
          final goalName = action.params['name'] as String?;
          final contribution = (action.params['amount'] as num?)?.toDouble();
          final newDeadline = action.params['deadline'] as String?;
          if (goalName != null) {
            final goals = await DBService.getGoals();
            final match = goals
                .where((g) => (g['name'] as String)
                    .toLowerCase()
                    .contains(goalName.toLowerCase()))
                .firstOrNull;
            if (match != null) {
              // Update deadline if provided
              if (newDeadline != null && newDeadline.isNotEmpty) {
                await DBService.updateGoal({...match, 'deadline': newDeadline});
                _showActionSnackbar(
                    "Goal deadline updated: ${match['name']} → $newDeadline");
              }
              // Contribute amount if provided
              if (contribution != null && contribution > 0) {
                final newAmount =
                    ((match['current_amount'] as num).toDouble() + contribution)
                        .clamp(0.0, (match['target_amount'] as num).toDouble());
                await DBService.updateGoal(
                    {...match, 'current_amount': newAmount},
                    source: 'ai');
                _showActionSnackbar(
                    "Added ${CurrencyService.format(contribution)} to ${match['name']}");
              }
            } else {
              _showActionSnackbar("Goal '$goalName' not found");
            }
          }
          break;

        case 'add_income':
          // Log a one-time income entry
          final incomeTitle = action.params['title'] as String? ?? 'Income';
          final incomeAmount = (action.params['amount'] as num?)?.toDouble();
          final incomeCategory =
              action.params['category'] as String? ?? 'Others';
          if (incomeAmount != null && incomeAmount > 0) {
            await DBService.insertIncome({
              'title': incomeTitle,
              'amount': incomeAmount,
              'category': incomeCategory,
              'date': DateTime.now().toIso8601String().substring(0, 10),
              'is_recurring': 0,
            });
            // Record for undo
            try {
              final income = await DBService.getIncome();
              if (income.isNotEmpty) {
                UndoService.record(UndoableAction(
                  type: 'add_income',
                  snapshot: {'id': income.first['id'] as int},
                ));
              }
            } catch (_) {}
            _showActionSnackbar(
                "Income logged: $incomeTitle ${CurrencyService.format(incomeAmount)}");
          }
          break;

        case 'add_debt':
          // Log a debt (money owed) or lending (money lent)
          final debtTitle = action.params['title'] as String? ?? 'Debt';
          final debtPerson = action.params['person'] as String? ?? 'Unknown';
          final debtAmount = (action.params['amount'] as num?)?.toDouble();
          final debtType = action.params['debt_type'] as String? ?? 'owe';
          if (debtAmount != null && debtAmount > 0) {
            await DBService.insertDebt({
              'title': debtTitle,
              'person': debtPerson,
              'amount': debtAmount,
              'paid_amount': 0.0,
              'type': debtType == 'lent' ? 'lent' : 'owe',
              'due_date': action.params['due_date'] as String?,
              'notes': null,
              'created_at': DateTime.now().toIso8601String(),
            });
            // Record for undo
            try {
              final debts = await DBService.getDebts();
              if (debts.isNotEmpty) {
                UndoService.record(UndoableAction(
                  type: 'add_debt',
                  snapshot: {'id': debts.first['id'] as int},
                ));
              }
            } catch (_) {}
            _showActionSnackbar(
                "${debtType == 'lent' ? 'Lent' : 'Owe'} ${CurrencyService.format(debtAmount)} — $debtPerson");
          }
          break;

        case 'add_recurring':
          // Create a recurring transaction
          final recurTitle = action.params['title'] as String? ?? 'Recurring';
          final recurAmount = (action.params['amount'] as num?)?.toDouble();
          final recurCategory = action.params['category'] as String? ?? 'Bills';
          final recurFrequency =
              action.params['frequency'] as String? ?? 'monthly';
          final recurIsExpense = (action.params['is_expense'] as bool?) ?? true;
          if (recurAmount != null && recurAmount > 0) {
            // Calculate next_date based on frequency
            final now2 = DateTime.now();
            final nextDate = (() {
              switch (recurFrequency) {
                case 'daily':
                  return now2.add(const Duration(days: 1));
                case 'weekly':
                  return now2.add(const Duration(days: 7));
                case 'yearly':
                  return DateTime(now2.year + 1, now2.month, now2.day);
                default: // monthly
                  final nextMonth = now2.month == 12 ? 1 : now2.month + 1;
                  final nextYear = now2.month == 12 ? now2.year + 1 : now2.year;
                  final lastDay = DateTime(nextYear, nextMonth + 1, 0).day;
                  return DateTime(
                      nextYear, nextMonth, now2.day.clamp(1, lastDay));
              }
            })()
                .toIso8601String()
                .substring(0, 10);
            await DBService.insertRecurring({
              'title': recurTitle,
              'amount': recurAmount,
              'category': recurCategory,
              'frequency': recurFrequency,
              'next_date': nextDate,
              'start_date': now2.toIso8601String().substring(0, 10),
              'is_expense': recurIsExpense ? 1 : 0,
            });
            // Record for undo
            try {
              final recurring = await DBService.getRecurring();
              if (recurring.isNotEmpty) {
                UndoService.record(UndoableAction(
                  type: 'add_recurring',
                  snapshot: {'id': recurring.last['id'] as int},
                ));
              }
            } catch (_) {}
            _showActionSnackbar(
                "Recurring added: $recurTitle ${CurrencyService.format(recurAmount)}/$recurFrequency");
          }
          break;

        case 'update_expense':
          // Update an existing expense by ID or by matching name+date
          final expenseId = action.params['id'] as int?;
          final matchName = action.params['item_name'] as String?;
          final newCategory = action.params['category'] as String?;
          final newAmount = (action.params['amount'] as num?)?.toDouble();
          final newItemName = action.params['new_item_name'] as String?;
          final newDate = action.params['date'] as String?;
          final newTime = action.params['time'] as String?;

          // Find the expense to update
          final allExpenses = await DBService.getExpenses();
          Expense? target;
          if (expenseId != null) {
            target = allExpenses.where((e) => e.id == expenseId).firstOrNull;
          } else if (matchName != null) {
            // Match by name (case-insensitive, most recent first)
            target = allExpenses
                .where((e) =>
                    e.itemName.toLowerCase().contains(matchName.toLowerCase()))
                .firstOrNull;
          }

          if (target != null) {
            // Record undo snapshot BEFORE applying the change
            UndoService.record(UndoableAction(
              type: 'update_expense',
              snapshot: {'prev': target.toMap()},
            ));
            final updated = target.copyWith(
              itemName: newItemName ?? target.itemName,
              category: newCategory ?? target.category,
              amount: newAmount ?? target.amount,
              date: newDate ?? target.date,
              time: newTime ?? target.time,
            );
            await DBService.updateExpense(updated);
            _showActionSnackbar(
                "Updated: ${updated.itemName} → ${updated.category} ${CurrencyService.format(updated.amount)}");
          } else {
            _showActionSnackbar("Could not find expense to update");
          }
          break;

        case 'delete_expense':
          // Delete an expense — REQUIRES user to have typed "DELETE" to confirm
          final delId = action.params['id'] as int?;
          final delName = action.params['item_name'] as String?;
          final confirmed = action.params['confirmed'] as bool? ?? false;

          if (!confirmed) {
            // Blocked — AI should ask user to type DELETE first
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text(
                    "⚠️ Deletion blocked. Type DELETE in chat to confirm."),
                backgroundColor: Colors.orange,
                behavior: SnackBarBehavior.floating,
              ));
            }
            break;
          }

          final allExp = await DBService.getExpenses();
          Expense? toDelete;
          if (delId != null) {
            toDelete = allExp.where((e) => e.id == delId).firstOrNull;
          } else if (delName != null) {
            toDelete = allExp
                .where((e) =>
                    e.itemName.toLowerCase().contains(delName.toLowerCase()))
                .firstOrNull;
          }

          if (toDelete != null && toDelete.id != null) {
            await DBService.deleteExpense(toDelete.id!);
            _showActionSnackbar("Deleted: ${toDelete.itemName}");
          } else {
            _showActionSnackbar(
                "Could not find expense. Delete manually from Transactions screen.");
          }
          break;

        case 'delete_by_date':
          // Delete all expenses within a date range
          final delByDateConfirmed =
              action.params['confirmed'] as bool? ?? false;
          if (!delByDateConfirmed) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text(
                    "⚠️ Bulk deletion blocked. Type DELETE in chat to confirm."),
                backgroundColor: Colors.orange,
                behavior: SnackBarBehavior.floating,
              ));
            }
            break;
          }
          final startDate = action.params['start_date'] as String?;
          final endDate = action.params['end_date'] as String?;
          if (startDate != null && endDate != null) {
            final allExpForDel = await DBService.getExpenses();
            final toDeleteList = allExpForDel.where((e) {
              return e.date.compareTo(startDate) >= 0 &&
                  e.date.compareTo(endDate) <= 0;
            }).toList();
            if (toDeleteList.isNotEmpty) {
              for (final exp in toDeleteList) {
                if (exp.id != null) await DBService.deleteExpense(exp.id!);
              }
              _showActionSnackbar(
                  "Deleted ${toDeleteList.length} expenses ($startDate to $endDate)");
            } else {
              _showActionSnackbar("No expenses found in that date range");
            }
          }
          break;

        case 'delete_by_logged_date':
          // Delete expenses by when they were LOGGED (updated_at), not transaction date
          final delByLoggedConfirmed =
              action.params['confirmed'] as bool? ?? false;
          if (!delByLoggedConfirmed) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text(
                    "⚠️ Bulk deletion blocked. Type DELETE in chat to confirm."),
                backgroundColor: Colors.orange,
                behavior: SnackBarBehavior.floating,
              ));
            }
            break;
          }
          final loggedDate = action.params['logged_date'] as String?;
          if (loggedDate != null) {
            final allExpForLogDel = await DBService.getExpenses();
            final toDeleteByLogged = allExpForLogDel.where((e) {
              // Match by updated_at date (the logged date)
              final logDate = e.updatedAt != null && e.updatedAt!.length >= 10
                  ? e.updatedAt!.substring(0, 10)
                  : e.date.substring(0, 10);
              return logDate == loggedDate;
            }).toList();
            if (toDeleteByLogged.isNotEmpty) {
              for (final exp in toDeleteByLogged) {
                if (exp.id != null) await DBService.deleteExpense(exp.id!);
              }
              _showActionSnackbar(
                  "Deleted ${toDeleteByLogged.length} expenses logged on $loggedDate");
            } else {
              _showActionSnackbar(
                  "No expenses found that were logged on $loggedDate");
            }
          }
          break;

        case 'add_installment_plan':
          // Create a Payment Plan (ShopeePayLater, GCash GLoan, HomeCredit, etc.)
          final planTitle = action.params['title'] as String? ?? 'Payment Plan';
          final planProvider = action.params['provider'] as String?;
          final planTotal = (action.params['total_amount'] as num?)?.toDouble();
          final planMonthly =
              (action.params['monthly_payment'] as num?)?.toDouble();
          final planMonths = (action.params['months_total'] as int?) ??
              (planTotal != null && planMonthly != null && planMonthly > 0
                  ? (planTotal / planMonthly).ceil()
                  : 3);
          final planDueDay = (action.params['due_day'] as int?) ?? 5;
          final planInterest =
              (action.params['interest_rate'] as num?)?.toDouble();

          if (planMonthly != null && planMonthly > 0) {
            final total = planTotal ?? planMonthly * planMonths;
            final planData = {
              'title': planTitle,
              'provider': planProvider,
              'total_amount': total,
              'monthly_payment': planMonthly,
              'months_total': planMonths,
              'months_paid': 0,
              'due_day': planDueDay,
              'interest_rate': planInterest,
              'start_date': DateTime.now().toIso8601String().substring(0, 10),
              'category': 'Bills',
              'notes': 'Added via AI chat',
              'created_at': DateTime.now().toIso8601String(),
            };
            // Generate schedule for the new plan using the returned ID
            try {
              final newPlanId = await DBService.insertInstallmentPlan(planData);
              final db = await DBService.getDB();
              final planRows = await db.query('installment_plans',
                  where: 'id = ?', whereArgs: [newPlanId], limit: 1);
              if (planRows.isNotEmpty) {
                await DBService.generateScheduleForPlan(planRows.first);
              }
            } catch (e) {
              debugPrint('Schedule generation failed: $e');
              _showActionSnackbar(
                  'Plan created but schedule generation failed: $e');
            }
            _showActionSnackbar(
                "Payment plan created: $planTitle ${CurrencyService.format(planMonthly)}/mo × $planMonths months");
          }
          break;

        case 'log_plan_payment':
          // Record a payment against a plan's pending period
          final lpPlanId = (action.params['plan_id'] as num?)?.toInt();
          final lpAmount = (action.params['amount'] as num?)?.toDouble();
          final lpNotes = action.params['notes'] as String?;
          if (lpPlanId != null && lpAmount != null && lpAmount > 0) {
            final db = await DBService.getDB();
            final planRows = await db.query('installment_plans',
                where: 'id = ?', whereArgs: [lpPlanId], limit: 1);
            if (planRows.isNotEmpty) {
              final plan = planRows.first;
              // Lazily generate schedule if missing
              var schedule = await DBService.getScheduleForPlan(lpPlanId);
              if (schedule.isEmpty) {
                await DBService.generateScheduleForPlan(plan);
                schedule = await DBService.getScheduleForPlan(lpPlanId);
              }
              final pending = await DBService.getPendingPeriod(lpPlanId);
              if (pending != null) {
                await DBService.recordPayment(
                  lpPlanId,
                  pending['id'] as int,
                  lpAmount,
                  notes: lpNotes ?? 'Payment via AI chat',
                );
                final planTitle = plan['title'] as String? ?? 'Payment Plan';
                _showActionSnackbar(
                    "Payment recorded: ${CurrencyService.format(lpAmount)} for $planTitle (period ${pending['period_index']})");
              } else {
                _showActionSnackbar(
                    "All periods for plan #$lpPlanId are paid.");
              }
            } else {
              _showActionSnackbar("Plan #$lpPlanId not found.");
            }
          }
          break;

        case 'update_debt':
          // Record a payment toward a debt, or update its due date
          final debtPerson = action.params['person'] as String?;
          final debtPayment = (action.params['payment'] as num?)?.toDouble();
          final newDueDate = action.params['due_date'] as String?;
          if (debtPerson != null) {
            final debts = await DBService.getDebts();
            final match = debts
                .where((d) => (d['person'] as String)
                    .toLowerCase()
                    .contains(debtPerson.toLowerCase()))
                .firstOrNull;
            if (match != null) {
              // Record undo snapshot BEFORE any writes so the previous state
              // can be restored by shake-to-undo within the 60-second window.
              UndoService.record(UndoableAction(
                type: 'update_debt',
                snapshot: {
                  'id': match['id'] as int,
                  'prev_paid_amount': (match['paid_amount'] as num).toDouble(),
                  'prev_due_date': match['due_date'] as String?,
                },
              ));
              // Update due date if provided
              if (newDueDate != null && newDueDate.isNotEmpty) {
                await DBService.updateDebt({...match, 'due_date': newDueDate});
                _showActionSnackbar(
                    "Due date updated for ${match['person']}: $newDueDate");
              }
              // Record payment if provided
              if (debtPayment != null && debtPayment > 0) {
                final newPaid =
                    ((match['paid_amount'] as num).toDouble() + debtPayment)
                        .clamp(0.0, (match['amount'] as num).toDouble());
                await DBService.updateDebt({...match, 'paid_amount': newPaid});
                _showActionSnackbar(
                    "Recorded ₱${debtPayment.toStringAsFixed(0)} payment to ${match['person']}");
              }
            } else {
              _showActionSnackbar("Could not find debt for '$debtPerson'");
            }
          }
          break;

        case 'delete_goal':
          // Delete a savings goal by name
          final goalName = action.params['name'] as String?;
          if (goalName != null) {
            final goals = await DBService.getGoals();
            final match = goals
                .where((g) => (g['name'] as String)
                    .toLowerCase()
                    .contains(goalName.toLowerCase()))
                .firstOrNull;
            if (match != null) {
              await DBService.deleteGoal(match['id'] as int);
              _showActionSnackbar("Goal deleted: ${match['name']}");
            }
          }
          break;

        case 'delete_recurring':
          // Delete a recurring transaction by title
          final recurTitle = action.params['title'] as String?;
          if (recurTitle != null) {
            final recurring = await DBService.getRecurring();
            final match = recurring
                .where((r) => (r['title'] as String)
                    .toLowerCase()
                    .contains(recurTitle.toLowerCase()))
                .firstOrNull;
            if (match != null) {
              await DBService.deleteRecurring(match['id'] as int);
              _showActionSnackbar("Recurring deleted: ${match['title']}");
            }
          }
          break;

        case 'set_wallet_balance':
          // Update a wallet balance by name
          // Block if Wallet Integrity Mode is enabled
          final integrityLock =
              await DBService.getSetting('wallet_integrity_lock');
          if (integrityLock == 'true') {
            _showActionSnackbar(
                '🔒 Wallet Integrity Mode is on — balances can only change through expense transactions.');
            break;
          }
          final walletName = action.params['wallet_name'] as String?;
          final walletBalance = (action.params['balance'] as num?)?.toDouble();
          if (walletName != null &&
              walletBalance != null &&
              walletBalance >= 0) {
            final wallet = await DBService.findWalletByName(walletName);
            if (wallet != null) {
              await DBService.setWalletBalance(
                  wallet['id'] as int, walletBalance,
                  reason: 'Set via AI chat', source: 'ai');
              _showActionSnackbar(
                  "${wallet['icon'] ?? '💵'} ${wallet['name']} updated: ${CurrencyService.format(walletBalance)}");
            } else {
              // Wallet not found — create it with appropriate icon
              final nameLower = walletName.toLowerCase();
              final icon = nameLower.contains('gcash')
                  ? '📱'
                  : nameLower.contains('maya') || nameLower.contains('paymaya')
                      ? '💜'
                      : nameLower.contains('grabpay') ||
                              nameLower.contains('grab pay')
                          ? '🟢'
                          : nameLower.contains('shopeepay') ||
                                  nameLower.contains('shopee pay')
                              ? '🟠'
                              : nameLower.contains('coins')
                                  ? '🪙'
                                  : nameLower.contains('cebuana') ||
                                          nameLower.contains('lhuillier') ||
                                          nameLower.contains('palawan') ||
                                          nameLower.contains('western union') ||
                                          nameLower.contains('lbc') ||
                                          nameLower.contains('tambunting') ||
                                          nameLower.contains('ussc') ||
                                          nameLower.contains('pawnshop')
                                      ? '🏪'
                                      : nameLower.contains('seabank')
                                          ? '🌊'
                                          : nameLower.contains('bank') ||
                                                  nameLower.contains('bdo') ||
                                                  nameLower.contains('bpi') ||
                                                  nameLower
                                                      .contains('metrobank') ||
                                                  nameLower
                                                      .contains('landbank') ||
                                                  nameLower.contains('pnb') ||
                                                  nameLower.contains('rcbc') ||
                                                  nameLower
                                                      .contains('security') ||
                                                  nameLower
                                                      .contains('chinabank') ||
                                                  nameLower
                                                      .contains('unionbank') ||
                                                  nameLower
                                                      .contains('eastwest') ||
                                                  nameLower
                                                      .contains('gotyme') ||
                                                  nameLower.contains('tonik') ||
                                                  nameLower
                                                      .contains('unobank') ||
                                                  nameLower
                                                      .contains('psbank') ||
                                                  nameLower.contains('maybank')
                                              ? '🏦'
                                              : '💵';
              final type = nameLower.contains('cash')
                  ? 'cash'
                  : nameLower.contains('gcash') ||
                          nameLower.contains('maya') ||
                          nameLower.contains('grab') ||
                          nameLower.contains('shopee') ||
                          nameLower.contains('coins') ||
                          nameLower.contains('lazada') ||
                          nameLower.contains('tiktok') ||
                          nameLower.contains('paypal') ||
                          nameLower.contains('wise')
                      ? 'ewallet'
                      : nameLower.contains('cebuana') ||
                              nameLower.contains('lhuillier') ||
                              nameLower.contains('palawan') ||
                              nameLower.contains('western') ||
                              nameLower.contains('lbc') ||
                              nameLower.contains('tambunting') ||
                              nameLower.contains('ussc')
                          ? 'remittance'
                          : 'bank';
              await DBService.insertWallet({
                'name': walletName,
                'type': type,
                'balance': walletBalance,
                'icon': icon,
              });
              _showActionSnackbar(
                  "$icon $walletName added: ${CurrencyService.format(walletBalance)}");
            }
          }
          break;
        case 'transfer_wallet':
          // Transfer money between wallets
          final fromName = action.params['from_wallet'] as String?;
          final toName = action.params['to_wallet'] as String?;
          final transferAmt = (action.params['amount'] as num?)?.toDouble();
          if (fromName != null &&
              toName != null &&
              transferAmt != null &&
              transferAmt > 0) {
            // Biometric gate for large transfers (≥ ₱500)
            if (transferAmt >= 500) {
              bool authPassed = false;
              try {
                final auth = LocalAuthentication();
                authPassed = await auth.authenticate(
                  localizedReason:
                      'Confirm wallet transfer of ${CurrencyService.format(transferAmt)}',
                  options: const AuthenticationOptions(biometricOnly: false),
                );
              } catch (_) {
                authPassed = true; // local_auth not available — allow
              }
              if (!authPassed) {
                _showActionSnackbar(
                    'Authentication required for transfers of ${CurrencyService.format(transferAmt)} or more.');
                break;
              }
            }
            final fromWallet = await DBService.findWalletByName(fromName);
            final toWallet = await DBService.findWalletByName(toName);
            if (fromWallet != null && toWallet != null) {
              final success = await DBService.transferBetweenWallets(
                  fromWallet['id'] as int, toWallet['id'] as int, transferAmt);
              if (success) {
                _showActionSnackbar(
                    "Transferred ${CurrencyService.format(transferAmt)}: $fromName → $toName");
              } else {
                _showActionSnackbar(
                    "Transfer failed — insufficient balance in $fromName");
              }
            } else {
              _showActionSnackbar(
                  "Wallet not found: ${fromWallet == null ? fromName : toName}");
            }
          }
          break;

        case 'plan_salary_split':
          // Create budgets based on 50/30/20 (or custom) split
          final splitIncome = (action.params['income'] as num?)?.toDouble();
          final needsPct =
              (action.params['needs_pct'] as num?)?.toDouble() ?? 50;
          final wantsPct =
              (action.params['wants_pct'] as num?)?.toDouble() ?? 30;
          final savingsPct =
              (action.params['savings_pct'] as num?)?.toDouble() ?? 20;
          if (splitIncome != null && splitIncome > 0) {
            final needsBudget = splitIncome * needsPct / 100;
            final wantsBudget = splitIncome * wantsPct / 100;
            final savingsBudget = splitIncome * savingsPct / 100;
            // Set budgets for major need categories
            const needCats = [
              'Food',
              'Transportation',
              'Bills',
              'Health',
              'Education'
            ];
            const wantCats = [
              'Shopping',
              'Entertainment',
              'Gaming',
              'Personal Care',
              'Clothing',
              'Gifts',
              'Travel'
            ];
            final needPerCat = needsBudget / needCats.length;
            final wantPerCat = wantsBudget / wantCats.length;
            for (final cat in needCats) {
              await DBService.setBudget(cat, needPerCat.roundToDouble(),
                  source: 'salary_split');
            }
            for (final cat in wantCats) {
              await DBService.setBudget(cat, wantPerCat.roundToDouble(),
                  source: 'salary_split');
            }
            // Also update monthly income
            await DBService.setMonthlyIncome(splitIncome,
                source: 'salary_split');
            fireEvent(AppEvent.incomeChanged);
            // Create savings goal if none exists
            final goals = await DBService.getGoals();
            final hasSavingsGoal = goals.any((g) =>
                (g['name'] as String).toLowerCase().contains('savings') ||
                (g['name'] as String).toLowerCase().contains('emergency'));
            if (!hasSavingsGoal) {
              await DBService.insertGoal({
                'name': 'Monthly Savings',
                'target_amount': savingsBudget * 6,
                'current_amount': 0.0,
                'start_date': DateTime.now().toIso8601String().substring(0, 10),
                'created_at': DateTime.now().toIso8601String(),
              });
            }
            _showActionSnackbar(
                "Salary split applied: ${needsPct.toInt()}/${wantsPct.toInt()}/${savingsPct.toInt()} — ${needCats.length + wantCats.length} budgets set");
          }
          break;

        case 'analyze_goal_feasibility':
          // Informational — AI provides the analysis in its reply text
          final goalName = action.params['goal_name'] as String? ?? 'Goal';
          _showActionSnackbar("📊 Feasibility analysis: $goalName");
          break;

        case 'suggest_debt_payoff':
          // Informational — AI provides the strategy in its reply
          final strategy = action.params['strategy'] as String? ?? 'avalanche';
          _showActionSnackbar(
              "📋 Debt payoff: ${strategy == 'avalanche' ? 'Avalanche (highest interest first)' : 'Snowball (smallest balance first)'}");
          break;

        case 'generate_monthly_plan':
          // AI generates the plan in its reply text — confirm
          _showActionSnackbar("📅 Monthly spending plan generated");
          break;

        case 'compare_periods':
          // AI provides the comparison in its reply text
          final p1 = action.params['period1'] as String? ?? '';
          final p2 = action.params['period2'] as String? ?? '';
          _showActionSnackbar("📊 Comparing $p1 vs $p2");
          break;

        case 'explain_fhs_breakdown':
          // AI provides the explanation in its reply text
          _showActionSnackbar("📋 FHS breakdown explained");
          break;

        case 'project_savings_timeline':
          // AI provides the projection in its reply text
          final projGoal = action.params['goal_name'] as String? ?? 'Goal';
          _showActionSnackbar("📈 Savings projection: $projGoal");
          break;

        case 'detect_subscriptions':
          // Scan expenses for repeating patterns and show findings
          try {
            final subExp = await DBService.getExpenses();
            // Group by item_name and count occurrences
            final nameCounts = <String, int>{};
            final nameAmounts = <String, double>{};
            for (final e in subExp) {
              final key = e.itemName.toLowerCase().trim();
              nameCounts[key] = (nameCounts[key] ?? 0) + 1;
              nameAmounts[key] = e.amount;
            }
            // Find items that appear 3+ times (likely subscriptions)
            final subs = nameCounts.entries
                .where((e) => e.value >= 3)
                .map((e) =>
                    '${e.key} (${e.value}x, ₱${nameAmounts[e.key]?.toStringAsFixed(0)})')
                .take(5)
                .toList();
            if (subs.isNotEmpty) {
              _showActionSnackbar(
                  "🔍 Found ${subs.length} potential subscription${subs.length > 1 ? 's' : ''}");
            } else {
              _showActionSnackbar("🔍 No recurring patterns detected yet");
            }
          } catch (_) {
            _showActionSnackbar("🔍 Subscription scan complete");
          }
          break;

        case 'compute_contribution':
          // AI provides the calculation in its reply text
          final contribType = action.params['type_name'] as String? ?? 'SSS';
          _showActionSnackbar("🧮 $contribType contribution computed");
          break;

        case 'suggest_idle_money':
          // AI provides investment suggestions in its reply text
          final idleAmt = (action.params['amount'] as num?)?.toDouble() ?? 0;
          _showActionSnackbar(
              "💡 Idle money suggestions for ${CurrencyService.format(idleAmt)}");
          break;

        case 'suggest_expense_cuts':
          // AI analyzes categories and suggests reductions
          _showActionSnackbar("✂️ Expense cut suggestions ready");
          break;

        case 'simulate_what_if':
          // AI projects impact of a change
          final whatIfChange = action.params['change'] as String? ?? 'change';
          _showActionSnackbar(
              "🔮 What-if: $whatIfChange — projection calculated");
          break;

        case 'create_debt_payment_plan':
          // AI creates a debt payoff schedule
          _showActionSnackbar("📋 Debt payment plan created");
          break;

        case 'split_expense':
          // Split an expense with someone — logs your share + creates debt for theirs
          final splitItem = action.params['item_name'] as String? ?? 'Expense';
          final splitTotal =
              (action.params['total_amount'] as num?)?.toDouble();
          final splitPerson = action.params['split_with'] as String?;
          final yourShare = (action.params['your_share'] as num?)?.toDouble();
          final splitCat = action.params['category'] as String? ?? 'Others';
          if (splitTotal != null &&
              splitPerson != null &&
              yourShare != null &&
              yourShare > 0) {
            final now = DateTime.now();
            await DBService.insertExpense({
              'item_name': '$splitItem (your share)',
              'category': splitCat,
              'amount': yourShare,
              'date': now.toIso8601String().substring(0, 10),
              'time': now.toIso8601String().substring(11, 19),
              'payment_method':
                  action.params['payment_method'] as String? ?? 'Cash',
              'notes':
                  'Split with $splitPerson (total: ${CurrencyService.format(splitTotal)})',
              'split_with': splitPerson,
              'ai_generated': 1,
              'confidence_score': 0.9,
              'is_want': 0,
            });
            final theirShare = splitTotal - yourShare;
            if (theirShare > 0) {
              await DBService.insertDebt({
                'title': '$splitItem split',
                'person': splitPerson,
                'amount': theirShare,
                'paid_amount': 0.0,
                'type': 'lent',
                'notes': 'Owes their share of $splitItem',
                'created_at': now.toIso8601String(),
              });
            }
            fireEvent(AppEvent.expenseChanged);
            _showActionSnackbar(
                "💸 Split logged: ${CurrencyService.format(yourShare)} your share — ${CurrencyService.format(theirShare)} owed by $splitPerson");
          }
          break;

        case 'set_spending_limit':
          // Set a daily / weekly / monthly / yearly spending cap
          // AI can trigger this via "set daily limit to 500" or Taglish equivalents
          final limitPeriod = action.params['period'] as String? ?? 'monthly';
          final limitAmount =
              (action.params['amount'] as num?)?.toDouble() ?? 0;
          if (['daily', 'weekly', 'monthly', 'yearly'].contains(limitPeriod)) {
            await DBService.setLimitForPeriod(limitPeriod, limitAmount);
            fireEvent(AppEvent.incomeChanged); // refresh home limit card
            if (limitAmount > 0) {
              _showActionSnackbar(
                  "Spending limit set: ₱${limitAmount.toStringAsFixed(0)} / $limitPeriod");
            } else {
              _showActionSnackbar("Spending limit cleared for $limitPeriod");
            }
          }
          break;

        case 'add_insurance_policy':
          // Add an insurance policy or PH government contribution entry
          final insName =
              action.params['name'] as String? ?? 'Insurance Policy';
          final insPremium =
              (action.params['premium_amount'] as num?)?.toDouble();
          final insFreq = action.params['frequency'] as String? ?? 'monthly';
          final insType = action.params['type_name'] as String? ?? 'other';
          final insDueDay = action.params['due_day'] as int?;
          if (insPremium != null && insPremium > 0) {
            final now = DateTime.now();
            String nextDue;
            switch (insFreq) {
              case 'quarterly':
                final qMonth = (now.month + 3 - 1) % 12 + 1;
                final qYear = now.month + 3 > 12 ? now.year + 1 : now.year;
                nextDue = DateTime(qYear, qMonth, insDueDay ?? now.day)
                    .toIso8601String()
                    .substring(0, 10);
                break;
              case 'yearly':
                nextDue =
                    DateTime(now.year + 1, now.month, insDueDay ?? now.day)
                        .toIso8601String()
                        .substring(0, 10);
                break;
              default: // monthly
                final nm = now.month == 12
                    ? DateTime(now.year + 1, 1, insDueDay ?? now.day)
                    : DateTime(now.year, now.month + 1, insDueDay ?? now.day);
                nextDue = nm.toIso8601String().substring(0, 10);
            }
            await DBService.insertInsurancePolicy({
              'name': insName,
              'type': insType,
              'premium_amount': insPremium,
              'frequency': insFreq,
              'next_due_date': nextDue,
              'notes': 'Added via AI chat',
              'created_at': now.toIso8601String(),
            });
            fireEvent(AppEvent.expenseChanged);
            _showActionSnackbar(
                "✅ $insName added: ₱${insPremium.toStringAsFixed(0)}/$insFreq (next due: $nextDue)");
          }
          break;
        case 'convert_currency':
          // Currency conversion using live cached mid-market rates.
          // Falls back to reference rates (RemittanceService._fallbackRates)
          // when no cached rate is available, so cold-start users get an
          // approximate answer instead of a dead-end error.
          final fromCode =
              (action.params['from_currency'] as String? ?? '').toUpperCase();
          final toCode =
              (action.params['to_currency'] as String? ?? '').toUpperCase();
          final convertAmt = (action.params['amount'] as num?)?.toDouble() ?? 0;
          if (fromCode.isNotEmpty && toCode.isNotEmpty && convertAmt > 0) {
            final prefs = await SharedPreferences.getInstance();
            final updatedTs = prefs.getString('exchange_rate_updated');
            String updatedLabel = '';
            if (updatedTs != null) {
              final dt = DateTime.tryParse(updatedTs);
              if (dt != null) {
                updatedLabel = DateFormat('MMM d, yyyy').format(dt);
              }
            }
            // All cached rates are foreign per 1 PHP.
            // RemittanceService.getPhpPerUnit returns PHP per 1 foreign unit,
            // applying fallback rates when the cache is empty.
            double result;
            String resultText;
            bool usedFallback = false;

            // Helper: check if the rate came from cache or fallback
            Future<(double, bool)> getRateInfo(String code) async {
              final raw = prefs.getString('exchange_rate_$code');
              if (raw != null) {
                final r = double.tryParse(raw);
                if (r != null && r > 0) return (1.0 / r, false);
              }
              // No cache: use fallback
              final fb = await RemittanceService.getPhpPerUnit(code);
              return (fb, true);
            }

            if (fromCode == 'PHP' && toCode == 'PHP') {
              result = convertAmt;
              resultText = '₱${convertAmt.toStringAsFixed(2)}';
            } else if (fromCode == 'PHP') {
              final (phpPerTo, isFallback) = await getRateInfo(toCode);
              usedFallback = isFallback;
              // PHP → foreign: foreignAmount = phpAmount * (1/phpPerTo) but
              // phpPerTo = PHP per 1 foreign, so foreign = phpAmount / phpPerTo
              result = convertAmt / phpPerTo;
              final sym = CurrencyService.currencySymbols[toCode] ?? toCode;
              resultText =
                  '$sym${result.toStringAsFixed(toCode == 'JPY' || toCode == 'KRW' ? 0 : 2)} ($toCode)';
            } else if (toCode == 'PHP') {
              final (phpPerFrom, isFallback) = await getRateInfo(fromCode);
              usedFallback = isFallback;
              result = convertAmt * phpPerFrom;
              resultText = '₱${result.toStringAsFixed(2)}';
            } else {
              final (phpPerFrom, isFallbackFrom) = await getRateInfo(fromCode);
              final (phpPerTo, isFallbackTo) = await getRateInfo(toCode);
              usedFallback = isFallbackFrom || isFallbackTo;
              final phpAmount = convertAmt * phpPerFrom;
              result = phpAmount / phpPerTo;
              final sym = CurrencyService.currencySymbols[toCode] ?? toCode;
              resultText =
                  '$sym${result.toStringAsFixed(toCode == 'JPY' || toCode == 'KRW' ? 0 : 2)} ($toCode)';
            }
            final rateNote = usedFallback
                ? 'approximate reference rate — open Currency screen for live rates'
                : updatedLabel.isNotEmpty
                    ? 'mid-market rate as of $updatedLabel'
                    : 'mid-market rate';
            _showActionSnackbar(
                '💱 ${convertAmt.toStringAsFixed(fromCode == 'JPY' || fromCode == 'KRW' ? 0 : 2)} $fromCode = $resultText ($rateNote — actual bank/remittance center rates vary)');
          }
          break;

        case 'add_installment_rebate':
          // Record a rebate on an installment plan
          final rebatePlanTitle = action.params['plan_title'] as String? ?? '';
          final rebateAmt = (action.params['amount'] as num?)?.toDouble() ?? 0;
          final rebateType = action.params['rebate_type'] as String? ?? 'Other';
          if (rebateAmt > 0 && rebatePlanTitle.isNotEmpty) {
            final db = await DBService.getDB();
            final plans = await db.query('installment_plans');
            final match = plans
                .where((pl) => (pl['title'] as String)
                    .toLowerCase()
                    .contains(rebatePlanTitle.toLowerCase()))
                .firstOrNull;
            if (match != null) {
              final planId = match['id'] as int;
              final newCredit =
                  ((match['credit_balance'] as num?) ?? 0).toDouble() +
                      rebateAmt;
              final prevRebate =
                  ((match['rebate_amount'] as num?) ?? 0).toDouble();
              await db.update(
                  'installment_plans',
                  {
                    'credit_balance': newCredit,
                    'rebate_amount': prevRebate + rebateAmt,
                    'rebate_note': rebateType,
                  },
                  where: 'id = ?',
                  whereArgs: [planId]);
              await db.insert('installment_payments', {
                'plan_id': planId,
                'schedule_id': 0,
                'amount': rebateAmt,
                'payment_date':
                    DateTime.now().toIso8601String().substring(0, 10),
                'notes': 'Rebate: $rebateType',
                'created_at': DateTime.now().toIso8601String(),
              });
              fireEvent(AppEvent.expenseChanged);
              _showActionSnackbar(
                  "✅ Rebate of ₱${rebateAmt.toStringAsFixed(2)} recorded on \"${match['title']}\"");
            } else {
              _showActionSnackbar(
                  "⚠️ Plan \"$rebatePlanTitle\" not found — check spelling.");
            }
          }
          break;
      }
    } catch (e) {
      // Show error so we know if something failed
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.warning_amber_rounded,
                color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  "Couldn't complete: ${action.type.replaceAll('_', ' ')} — ${e.toString().replaceAll('Exception: ', '')}"),
            ),
          ]),
          backgroundColor: Colors.orange[800],
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ));
      }
    }
  }

  /// Compact action button used inside AI error bubbles
  Widget _errorActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  // ── SESSION SUMMARY CARD ──────────────────────────────────────────────────
  /// Card shown after each AI response that contained log_expense actions.
  /// Summarises what was recorded, skipped, and failed so the user can take
  /// action on anything that didn't make it into the DB.
  Widget _buildSessionSummaryCard() {
    if (_sessionSummaryDismissed || _sessionSummaryItems.isEmpty) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final recorded = _sessionSummaryItems
        .where((i) => i.status == AiItemStatus.recorded)
        .toList();
    final skipped = _sessionSummaryItems
        .where((i) => i.status == AiItemStatus.skipped)
        .toList();
    final failed = _sessionSummaryItems
        .where((i) => i.status == AiItemStatus.failed)
        .toList();
    final problematic = [...skipped, ...failed];

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row
          Row(
            children: [
              Icon(Icons.receipt_long_outlined, size: 14, color: cs.primary),
              const SizedBox(width: 6),
              if (recorded.isNotEmpty)
                _summaryPill('✅ ${recorded.length} recorded', Colors.green),
              if (skipped.isNotEmpty) ...[
                const SizedBox(width: 6),
                _summaryPill('⚠️ ${skipped.length} skipped', Colors.orange),
              ],
              if (failed.isNotEmpty) ...[
                const SizedBox(width: 6),
                _summaryPill('❌ ${failed.length} failed', Colors.red),
              ],
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => _sessionSummaryDismissed = true),
                child: Icon(Icons.close,
                    size: 16, color: cs.onSurface.withValues(alpha: 0.4)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Item rows
          for (final item in _sessionSummaryItems) ...[
            _sessionSummaryRow(item),
            const SizedBox(height: 4),
          ],
          // Review button — only if there are skipped/failed items
          if (problematic.isNotEmpty) ...[
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _showRelogHelper(problematic),
                icon: const Icon(Icons.edit_note, size: 14),
                label: const Text('Review & re-log missing items',
                    style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _summaryPill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 11, color: color, fontWeight: FontWeight.w600)),
    );
  }

  Widget _sessionSummaryRow(AiSessionResultItem item) {
    Color statusColor;
    String statusIcon;
    switch (item.status) {
      case AiItemStatus.recorded:
        statusColor = Colors.green;
        statusIcon = '✅';
        break;
      case AiItemStatus.skipped:
        statusColor = Colors.orange;
        statusIcon = '⚠️';
        break;
      case AiItemStatus.failed:
        statusColor = Colors.red;
        statusIcon = '❌';
        break;
    }
    final amountStr =
        item.amount > 0 ? ' · ${CurrencyService.format(item.amount)}' : '';
    final dateStr =
        item.date.length >= 10 ? ' · ${item.date.substring(5, 10)}' : '';
    return Row(
      children: [
        Text(statusIcon, style: const TextStyle(fontSize: 12)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${item.itemName}$amountStr$dateStr',
            style: const TextStyle(fontSize: 12),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (item.reason != null)
          Text(
            item.reason!,
            style: TextStyle(
                fontSize: 10, color: statusColor.withValues(alpha: 0.8)),
          ),
      ],
    );
  }

  /// Bottom sheet for reviewing and manually re-logging skipped/failed items.
  void _showRelogHelper(List<AiSessionResultItem> items) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _RelogHelperSheet(
        items: items,
        onLogged: () {
          setState(() => _sessionSummaryDismissed = true);
          _loadContext(silent: true);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Items logged successfully'),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Colors.green,
            ));
          }
        },
      ),
    );
  }

  void _showActionSnackbar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.check_circle, color: Colors.white, size: 16),
        const SizedBox(width: 8),
        Expanded(child: Text(message)),
      ]),
      backgroundColor: Colors.green,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _startVoiceInput() async {
    setState(() => _isListening = true);
    try {
      final text = await _voiceService.startListening(
        onPartialResult: (p) {
          if (mounted) setState(() => _controller.text = p);
        },
      );
      if (mounted) {
        setState(() {
          _isListening = false;
          _controller.text = text;
        });
        // Brief pause so user can see and review what was recognized
        // before it sends — they can still edit if needed
        if (text.trim().isNotEmpty) {
          await Future.delayed(const Duration(milliseconds: 600));
          if (mounted && _controller.text.trim() == text.trim()) {
            // Use the preferred fast model for voice input, then restore.
            final savedModel = AppConfig.activeModelId;
            final voiceModel = PesoVoiceService.preferredModelForVoice();
            if (voiceModel != savedModel) AppConfig.setModel(voiceModel);
            AnalyticsService.logVoiceCommand(voiceModel);
            try {
              await _send();
            } finally {
              if (voiceModel != savedModel) AppConfig.setModel(savedModel);
            }
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isListening = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e.toString().replaceAll('Exception: ', '')),
              behavior: SnackBarBehavior.floating),
        );
      }
    }
  }

  void _copyMessage(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Copied to clipboard"),
        duration: Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showModelSelector() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, scrollController) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            child: ListView(
              controller: scrollController,
              children: [
                Center(
                  child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(2))),
                ),
                const SizedBox(height: 16),
                const Text("AI Model",
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text(
                    "Choose your AI engine. Auto-fallback switches models when daily limit is reached.",
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 16),
                ...AppConfig.availableModels.map((m) {
                  final isActive = AppConfig.activeModelId == m.$1;
                  final isGroqLimited =
                      m.$1.startsWith('groq_') && AppConfig.groqLimitReached;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: isActive
                          ? Theme.of(ctx)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.15)
                          : Colors.grey.withValues(alpha: 0.1),
                      child: Icon(
                        isActive ? Icons.check : Icons.radio_button_unchecked,
                        size: 18,
                        color: isActive
                            ? Theme.of(ctx).colorScheme.primary
                            : Colors.grey,
                      ),
                    ),
                    title: Text(m.$2,
                        style: const TextStyle(
                            fontWeight: FontWeight.w500, fontSize: 14)),
                    subtitle: Text(
                        isGroqLimited ? '🟡 Daily limit reached' : m.$3,
                        style: TextStyle(
                            fontSize: 11,
                            color:
                                isGroqLimited ? Colors.orange : Colors.grey)),
                    onTap: () {
                      final from = AppConfig.activeModelId;
                      AppConfig.setModel(m.$1);
                      AnalyticsService.logModelSwitched(from, m.$1);
                      AIChatService.clearHistory();
                      Navigator.pop(ctx);
                      setState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text("Switched to ${m.$2}"),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                      ));
                    },
                  );
                }),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                      "💡 Keys managed in Firebase Remote Config: gemini_api_key / groq_api_key / cerebras_api_key. Auto mode tries Gemini first, falls back to Groq → Cerebras.",
                      style: TextStyle(fontSize: 11, height: 1.4)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showMessageMenu(BuildContext ctx, String text, bool isUser) {
    showModalBottomSheet(
      context: ctx,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text("Copy message"),
                onTap: () {
                  Navigator.pop(ctx);
                  _copyMessage(text);
                },
              ),
              ListTile(
                leading: const Icon(Icons.reply_outlined),
                title: const Text("Use as new message"),
                subtitle: const Text("Fill in chat box with this text",
                    style: TextStyle(fontSize: 11)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _controller.text = text);
                  _controller.selection = TextSelection.fromPosition(
                      TextPosition(offset: _controller.text.length));
                },
              ),
              if (!isUser)
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: const Text("Share message"),
                  onTap: () {
                    Navigator.pop(ctx);
                    // Share plain text via share sheet
                    final stripped = text
                        .replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1')
                        .replaceAll('**', '');
                    Share.share(stripped, subject: "SmartSpend AI Insight");
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── UNIFIED SMART IMPORT ─────────────────────────────────────────────────

  /// Shows the unified Smart Import bottom sheet — one entry point for all
  /// image/text import modes: Live Camera, Single Photo, Batch Screenshots,
  /// and Paste Text.
  void _showSmartImportSheet() {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Handle bar
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Icon(Icons.camera_enhance, color: cs.primary, size: 20),
                const SizedBox(width: 8),
                const Text("Smart Import",
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 4),
              Text("Import expenses from any source",
                  style: TextStyle(fontSize: 12, color: Colors.grey[500])),
              const SizedBox(height: 14),
              // 2×2 grid of import options
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.6,
                children: [
                  _importTile(
                    ctx,
                    icon: Icons.camera_alt_outlined,
                    label: "Live Camera",
                    sublabel: "Scan barcode / receipt",
                    color: cs.primary,
                    onTap: () {
                      Navigator.pop(ctx);
                      _handleSmartCamera();
                    },
                  ),
                  _importTile(
                    ctx,
                    icon: Icons.image_outlined,
                    label: "Single Photo",
                    sublabel: "One receipt or screenshot",
                    color: Colors.teal,
                    onTap: () {
                      Navigator.pop(ctx);
                      _handleSinglePhoto();
                    },
                  ),
                  _importTile(
                    ctx,
                    icon: Icons.photo_library_outlined,
                    label: "Batch Screenshots",
                    sublabel: "Shopee, Steam, GCash…",
                    color: Colors.indigo,
                    onTap: () {
                      Navigator.pop(ctx);
                      _handleBatchImport();
                    },
                  ),
                  _importTile(
                    ctx,
                    icon: Icons.content_paste_outlined,
                    label: "Paste Text",
                    sublabel: "GCash / BPI / Maya export",
                    color: Colors.orange,
                    onTap: () {
                      Navigator.pop(ctx);
                      _handlePasteImport();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _importTile(
    BuildContext ctx, {
    required IconData icon,
    required String label,
    required String sublabel,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.12),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: color)),
                  Text(sublabel,
                      style: TextStyle(
                          fontSize: 10, color: color.withValues(alpha: 0.7)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Single photo from gallery — auto-routes to BatchImageImportScreen for
  /// screenshots (Steam, Shopee, GCash, etc.) or BankImportScreen for
  /// receipts/transaction history.
  Future<void> _handleSinglePhoto() async {
    try {
      final paths = await OCRService.pickMultipleImages(maxImages: 1);
      if (paths.isEmpty || !mounted) return;
      final path = paths.first;

      // Show brief processing snackbar
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Row(children: [
          SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white)),
          SizedBox(width: 12),
          Text("Analyzing image..."),
        ]),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 8),
      ));

      // ── STEP 1: Try barcode detection first ─────────────────────────────
      // Gallery images of product barcodes / QR codes get decoded here,
      // exactly like the live camera flow does for real-time scans.
      String? barcodeValue;
      String? barcodeFormat;
      try {
        final inputImage = InputImage.fromFilePath(path);
        final scanner = BarcodeScanner();
        final barcodes = await scanner.processImage(inputImage);
        await scanner.close();
        if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
          barcodeValue = barcodes.first.rawValue;
          barcodeFormat = barcodes.first.format.name;
        }
      } catch (_) {}

      if (barcodeValue != null && mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        await DBService.insertScan(barcodeValue);
        // Look up product info
        ProductInfo? productInfo;
        try {
          productInfo = await BarcodeLookupService.lookup(barcodeValue);
        } catch (_) {}
        final prefill = productInfo != null
            ? 'I bought ${productInfo.displayName}${productInfo.estimatedPrice != null ? ' for ${productInfo.estimatedPrice!.toStringAsFixed(0)}' : ''}'
            : 'Barcode: $barcodeValue\n\nI bought: ';
        final reviewed = await Navigator.push<String>(
          context,
          MaterialPageRoute(
            builder: (_) => ScanReviewScreen(
              initialText: prefill,
              title:
                  productInfo != null ? 'Confirm Product' : 'Describe Product',
              isBarcode: true,
              barcodeFormat: barcodeFormat,
            ),
          ),
        );
        if (reviewed != null && reviewed.isNotEmpty && mounted) {
          _controller.text = reviewed;
          await _send();
        }
        return;
      }

      // ── STEP 2: OCR + smart routing ─────────────────────────────────────
      final ocrText = await OCRService.scanImageRaw(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).clearSnackBars();

      // Government receipt detection
      final govType = OCRService.detectGovReceiptType(ocrText);
      if (govType != null && mounted) {
        ScaffoldMessenger.of(context).showMaterialBanner(
          MaterialBanner(
            content: Text('🏛 Government Receipt Detected: $govType'),
            actions: [
              TextButton(
                  onPressed: () =>
                      ScaffoldMessenger.of(context).hideCurrentMaterialBanner(),
                  child: const Text('OK'))
            ],
          ),
        );
      }

      final screenshotType = LLMService.detectScreenshotType(ocrText);
      final docType = OCRService.detectDocumentType(ocrText);

      // Receipts and transaction history → BankImportScreen (structured text parser)
      // Screenshots of apps → BatchImageImportScreen (screenshot-aware AI parser)
      final isReceiptOrDoc =
          docType == 'receipt' || docType == 'transaction_history';
      final isScreenshot = !isReceiptOrDoc && screenshotType != 'unknown';

      if (isScreenshot) {
        // Route to batch screen pre-loaded with this one image
        final imported = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) => BatchImageImportScreen(preloadedPaths: [path])),
        );
        if (imported == true && mounted) _loadContext(silent: true);
      } else if (isReceiptOrDoc || ocrText.isNotEmpty) {
        // Receipt / transaction history / fallback → text-based import
        final source = docType == 'transaction_history' ? 'GCash' : 'Receipt';
        final imported = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) =>
                  BankImportScreen(prefillText: ocrText, sourceLabel: source)),
        );
        if (imported == true && mounted) _loadContext(silent: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "Could not read image: ${e.toString().replaceAll('Exception: ', '')}"),
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  /// Batch screenshot import — open BatchImageImportScreen.
  Future<void> _handleBatchImport() async {
    final imported = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const BatchImageImportScreen()),
    );
    if (imported == true && mounted) _loadContext(silent: true);
  }

  /// Paste text import — open BankImportScreen with no prefill (user pastes).
  Future<void> _handlePasteImport() async {
    final imported = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const BankImportScreen()),
    );
    if (imported == true && mounted) _loadContext(silent: true);
  }

  Future<void> _handleSmartCamera() async {
    // Open unified Smart Camera Screen — Auto/Receipt/Barcode + Gallery
    final result = await Navigator.push<ScanResult>(
      context,
      MaterialPageRoute(builder: (_) => const SmartCameraScreen()),
    );
    if (result == null || result.text.isEmpty || !mounted) return;

    // Check if user chose "Import Items" from the review screen
    final isReceiptImport = result.barcodeFormat == 'receipt_import';

    if (result.isBarcode && !isReceiptImport) {
      // Barcode/QR — send description to AI chat as usual
      _controller.text = result.text;
      await _send();
    } else {
      // Receipt/document OCR — check if it looks like a multi-item receipt
      final text = result.text;
      final docType = _detectScanType(text);

      if (docType == 'receipt_multi' || isReceiptImport) {
        // Multi-item receipt → route to Import screen for structured review
        final imported = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) =>
                BankImportScreen(prefillText: text, sourceLabel: 'Receipt'),
          ),
        );
        if (imported == true && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("✓ Receipt items imported"),
            backgroundColor: Colors.green,
            behavior: SnackBarBehavior.floating,
          ));
          await _loadContext(silent: true);
        }
      } else {
        // Single item or simple text — send to AI chat
        _controller.text = text;
        await _send();
      }
    }
  }

  /// Detect if scanned text looks like a multi-item receipt or a single expense
  String _detectScanType(String text) {
    final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
    // Count lines with amounts (₱ or decimal numbers)
    final amountLines = lines
        .where((l) =>
            RegExp(r'[₱\d]\d*\.\d{2}').hasMatch(l) ||
            RegExp(r'₱\s*\d+').hasMatch(l))
        .length;
    // If 2+ amount lines → likely a multi-item receipt (lowered from 3)
    if (amountLines >= 2) return 'receipt_multi';
    // If it has "total" or "subtotal" → receipt
    if (text.toLowerCase().contains('total') ||
        text.toLowerCase().contains('subtotal')) return 'receipt_multi';
    return 'single';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            // ignore: prefer_const_constructors
            PesoMascot(
                size: 36,
                mood: _pesoChatMood,
                tapMood: PesoMood.excited,
                tapSpeech: 'Ask me anything about your finances! 🤖',
                contextKey: 'ai'),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Peso',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                Text('Your money buddy 💚',
                    style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.6))),
              ],
            ),
          ],
        ),
        actions: [
          const InfoButton(
            title: "Peso — Your Money Buddy",
            body:
                "I'm Peso, SmartSpend's AI — powered by Gemini 3.5 Flash-Lite (primary) with 9-provider auto-failover (including Local LLM).\n\n"
                "The AI knows your expenses, budgets, goals, income, debts, and mood.\n\n"
                "💡 Try asking:\n"
                "• \"Spent 30 for jeepney\" — logs instantly\n"
                "• \"My daily allowance is ₱300\" — sets income\n"
                "• \"Split my salary 50/30/20\" — creates budgets\n"
                "• \"Move ₱500 from Cash to GCash\" — wallet transfer\n"
                "• \"Add ShopeePayLater ₱373/month for 3 months\" — payment plan\n"
                "• \"Fix capitalization of my expenses this week\"\n"
                "• \"How much did I spend on food this month?\"\n"
                "• \"Why is my FHS score low?\" — detailed breakdown\n"
                "• \"Compare this month to last month\"\n"
                "• \"Plan my monthly budget\" — generates spending plan\n"
                "• \"How do I apply for SSS loan?\"\n"
                "• \"Is ₱12,000 a good price for a ref?\"\n\n"
                "34 action types: log/update/delete expenses, set budgets, set spending limits, manage goals, debts, recurring, payment plans, insurance/contributions, wallet balances, transfers, salary splits, subscription detection, idle money suggestions, expense cuts, what-if simulation, debt payment plan, split bills, and more.\n\n"
                "Daily message limit: 150/day across 9 providers — when one model's limit is reached, the app automatically switches to the next available model.",
          ),
          // Model selector — shows current model + remaining messages, compact
          FutureBuilder<int>(
            key: ValueKey(_sending),
            future: AIChatService.getRemainingMessages(),
            builder: (_, snap) {
              final remaining = snap.data ?? 150;
              // Build a clean short model name
              final fullLabel = AppConfig.activeModelLabel;
              String shortLabel;
              if (AppConfig.activeModelId == 'custom_local') {
                shortLabel = '🏠 Local AI';
              } else if (fullLabel.startsWith('Auto')) {
                shortLabel = 'Auto';
              } else if (fullLabel.contains('Gemini')) {
                shortLabel =
                    fullLabel.contains('Flash-Lite') ? 'Gemini Lite' : 'Gemini';
              } else if (fullLabel.contains('GPT-OSS')) {
                shortLabel =
                    fullLabel.contains('120B') ? 'GPT-OSS 120B' : 'GPT-OSS 20B';
              } else if (fullLabel.contains('Qwen')) {
                shortLabel =
                    fullLabel.contains('3.6') ? 'Qwen 3.6' : 'Qwen 3.8';
              } else if (fullLabel.contains('Compound')) {
                shortLabel =
                    fullLabel.contains('Mini') ? 'Compound Mini' : 'Compound';
              } else if (fullLabel.contains('Cerebras')) {
                shortLabel = 'Cerebras';
              } else {
                shortLabel = fullLabel.split(' ').first;
              }

              return GestureDetector(
                onTap: _showModelSelector,
                child: Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Chip(
                    avatar: Text(
                        AppConfig.groqLimitReached
                            ? '🟡'
                            : remaining <= 10
                                ? '🔴'
                                : '🟢',
                        style: const TextStyle(fontSize: 10)),
                    label: Text(
                      '$shortLabel · $remaining left',
                      style: const TextStyle(fontSize: 10),
                    ),
                    padding: EdgeInsets.zero,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              );
            },
          ),
          // New Chat button — saves current session, starts fresh
          IconButton(
            icon: const Icon(Icons.add_comment_outlined),
            tooltip: "New chat",
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text("Start a new chat?"),
                  content: const Text(
                      "Your current conversation will be saved. You can come back to it anytime via Chat History."),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text("Cancel")),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text("New Chat"),
                    ),
                  ],
                ),
              );
              if (confirm != true || !mounted) return;
              // Auto-title the current session from its first message
              try {
                final sessionId = await DBService.getCurrentSessionId();
                await DBService.autoTitleSession(sessionId);
              } catch (_) {}
              // Create a new session
              await DBService.createNewChatSession();
              AIChatService.clearHistory();
              try {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setInt('peso_session_msg_count', 0);
              } catch (_) {}
              setState(() {
                _messages.clear();
                _historyRestored = false;
                _sessionSummaryDismissed = true;
                _sessionSummaryItems = [];
              });
              _loadContext();
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: "Clear chat",
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text("Clear chat history?"),
                  content: const Text(
                      "This clears Peso's memory of your conversation. Your logged expenses and data are kept."),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text("Cancel")),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      style:
                          FilledButton.styleFrom(backgroundColor: Colors.red),
                      child: const Text("Clear"),
                    ),
                  ],
                ),
              );
              if (confirm != true || !mounted) return;
              // Clear only the current session's messages, then create a fresh session
              try {
                final sessionId = await DBService.getCurrentSessionId();
                await DBService.deleteChatSession(sessionId);
              } catch (_) {}
              await DBService.createNewChatSession();
              AIChatService.clearHistory();
              try {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setInt('peso_session_msg_count', 0);
              } catch (_) {}
              setState(() {
                _messages.clear();
                _historyRestored = false;
                _sessionSummaryDismissed = true;
                _sessionSummaryItems = [];
              });
              _loadContext();
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            tooltip: "More options",
            onSelected: (val) async {
              if (val == 'chat_history') {
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const ChatHistoryScreen()));
              } else if (val == 'export_debug') {
                try {
                  await DebugService.exportDebugLog();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "Export failed: ${e.toString().replaceAll('Exception: ', '')}"),
                      behavior: SnackBarBehavior.floating,
                    ));
                  }
                }
              } else if (val == 'reset_ai') {
                // Full AI reset — demo recovery: resets model to Auto,
                // clears daily limit counter, resets consecutive failure count
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('ai_chat_count');
                await prefs.remove('ai_chat_date');
                AppConfig
                    .resetLimits(); // resets to Auto + clears failure counter
                AIChatService.clearHistory(); // clear in-memory history
                try {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('peso_session_msg_count', 0);
                } catch (_) {}
                if (mounted) {
                  setState(() {
                    _messages.clear();
                    _adviceDisclaimerShown = false;
                    _clipboardNudgeDismissed = false;
                    _clipboardNudgeText = null;
                  });
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text(
                        "✅ AI fully reset — model set to Auto, limit cleared"),
                    backgroundColor: Colors.green,
                    behavior: SnackBarBehavior.floating,
                    duration: Duration(seconds: 3),
                  ));
                }
              } else if (val == 'reset_limit') {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('ai_chat_count');
                await prefs.remove('ai_chat_date');
                if (mounted) {
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text("Daily AI limit reset ✓"),
                    backgroundColor: Colors.green,
                    behavior: SnackBarBehavior.floating,
                  ));
                }
              } else if (val == 'export_chat') {
                try {
                  final history = await DBService.getChatHistory(limit: 500);
                  if (history.isEmpty) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("No chat history to export."),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                    return;
                  }
                  final buf = StringBuffer();
                  buf.writeln('SmartSpend AI Chat Export');
                  buf.writeln(
                      'Exported: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}');
                  buf.writeln('Messages: ${history.length}');
                  buf.writeln('=' * 48);
                  buf.writeln();
                  for (final m in history) {
                    final role = m['role'] == 'user' ? 'You' : 'Peso (AI)';
                    final ts = m['timestamp'] as String? ?? '';
                    final fmtTs = ts.isNotEmpty
                        ? DateFormat('MMM d, yyyy h:mm a')
                            .format(DateTime.parse(ts).toLocal())
                        : '';
                    if (fmtTs.isNotEmpty) buf.writeln('[$fmtTs]');
                    buf.writeln('$role: ${m['message']}');
                    buf.writeln();
                  }
                  final dir = await getTemporaryDirectory();
                  final fname =
                      'SmartSpend_Chat_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.txt';
                  final file = File('${dir.path}/$fname');
                  await file.writeAsString(buf.toString());
                  await Share.shareXFiles(
                    [XFile(file.path, mimeType: 'text/plain')],
                    subject: 'SmartSpend Chat History',
                  );
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          "Export failed: ${e.toString().replaceAll('Exception: ', '')}"),
                      behavior: SnackBarBehavior.floating,
                    ));
                  }
                }
              } else if (val == 'feedback') {
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const FeedbackScreen()));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'chat_history',
                child: Row(
                  children: [
                    Icon(Icons.history, size: 18),
                    SizedBox(width: 10),
                    Text("Chat History"),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'reset_ai',
                child: Row(
                  children: [
                    Icon(Icons.restart_alt, size: 18, color: Colors.green),
                    SizedBox(width: 10),
                    Text("Reset AI State",
                        style: TextStyle(
                            color: Colors.green, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'export_debug',
                child: Row(
                  children: [
                    Icon(Icons.bug_report_outlined, size: 18),
                    SizedBox(width: 10),
                    Text("Export Debug Log"),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'reset_limit',
                child: Row(
                  children: [
                    Icon(Icons.refresh, size: 18),
                    SizedBox(width: 10),
                    Text("Reset Daily Limit"),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'export_chat',
                child: Row(
                  children: [
                    Icon(Icons.download_outlined, size: 18),
                    SizedBox(width: 10),
                    Text("Export Chat History"),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'feedback',
                child: Row(children: [
                  Icon(Icons.feedback_outlined, size: 18),
                  SizedBox(width: 10),
                  Text('Send Feedback'),
                ]),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_contextLoaded) const LinearProgressIndicator(),
          // ── OPENROUTER RATE LIMIT BANNER ───────────────────────────────────
          ValueListenableBuilder<int?>(
            valueListenable: RateLimitService.openRouterRemaining,
            builder: (_, remaining, __) {
              if (remaining == null || remaining >= 100) {
                return const SizedBox.shrink();
              }
              return Material(
                color: Colors.amber.shade100,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(children: [
                    const Text('⚠️', style: TextStyle(fontSize: 14)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '~$remaining OpenRouter requests left today — will auto-fallback to Groq/Gemini if exhausted.',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.black87),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () =>
                          RateLimitService.openRouterRemaining.value = null,
                    ),
                  ]),
                ),
              );
            },
          ),
          // ── AI UNAVAILABLE BANNER ─────────────────────────────────────────
          // Shows when the last few messages all failed (auth + limit errors).
          // Gives the user a clear path to manual entry without digging around.
          FutureBuilder<int>(
            future: AIChatService.getRemainingMessages(),
            builder: (_, snap) {
              final remaining = snap.data ?? 999;
              final allFailed = _messages.isNotEmpty &&
                  _messages.last['is_error'] == 'true' &&
                  _messages.length >= 2 &&
                  _messages[_messages.length - 2]['is_error'] == 'true';
              final limitHit = remaining <= 0;
              if (!allFailed && !limitHit) return const SizedBox.shrink();
              final isLimit = limitHit;
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isLimit
                      ? Colors.orange.withValues(alpha: 0.12)
                      : Colors.red.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: (isLimit ? Colors.orange : Colors.red)
                          .withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(isLimit ? Icons.hourglass_empty : Icons.wifi_off,
                        size: 18, color: isLimit ? Colors.orange : Colors.red),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isLimit
                            ? "AI daily limit reached — resets at midnight UTC."
                            : "Peso can't connect right now. Check your internet or try a different model via ⋮ menu.",
                        style: TextStyle(
                            fontSize: 12,
                            color:
                                isLimit ? Colors.orange[800] : Colors.red[700]),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const BatchManualEntryScreen())),
                      style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          backgroundColor:
                              Colors.green.withValues(alpha: 0.12)),
                      child: const Text("Batch Add",
                          style: TextStyle(
                              color: Colors.green,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const AddExpenseScreen())),
                      style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          backgroundColor: Colors.blue.withValues(alpha: 0.10)),
                      child: const Text("1 Expense",
                          style: TextStyle(
                              color: Colors.blue,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              );
            },
          ),
          // ── LOCAL AI PRIVACY BANNER ──────────────────────────────────────
          if (AppConfig.activeModelId == 'custom_local')
            Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.withValues(alpha: 0.22)),
              ),
              child: Row(children: [
                const Icon(Icons.home, size: 14, color: Colors.green),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '🏠 Private Mode — responses from your local AI (${AppConfig.customLocalModel.isNotEmpty ? AppConfig.customLocalModel : 'local model'}). Data stays on your network.',
                    style: const TextStyle(
                        fontSize: 11,
                        color: Colors.green,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ]),
            ),
          // ── CLIPBOARD NUDGE BANNER ────────────────────────────────────────
          if (_clipboardNudgeText != null && !_clipboardNudgeDismissed)
            Builder(builder: (ctx) {
              final cs = Theme.of(ctx).colorScheme;
              return Container(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: cs.primary.withValues(alpha: 0.08),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Icon(Icons.sms_outlined, size: 16, color: cs.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "📋 GCash/bank text detected — paste to log?",
                        style: TextStyle(
                            fontSize: 12, color: cs.onPrimaryContainer),
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: () {
                        final text = _clipboardNudgeText ?? '';
                        setState(() => _clipboardNudgeDismissed = true);
                        if (text.isNotEmpty) {
                          _controller.clear();
                          _send(retryText: text);
                        }
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        backgroundColor: cs.primary.withValues(alpha: 0.12),
                        foregroundColor: cs.primary,
                      ),
                      child: const Text("Paste",
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, size: 16, color: cs.primary),
                      onPressed: () =>
                          setState(() => _clipboardNudgeDismissed = true),
                      padding: const EdgeInsets.all(4),
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: 'Dismiss',
                    ),
                  ],
                ),
              );
            }),
          Expanded(
            child: _messages.isEmpty && !_contextLoaded
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Peso mascot with personalized greeting
                            Builder(builder: (ctx) {
                              final hour = DateTime.now().hour;
                              PesoContext greetingCtx;
                              if (hour < 5) {
                                greetingCtx = PesoContext.midnightGreeting;
                              } else if (hour < 12) {
                                greetingCtx = PesoContext.morningGreeting;
                              } else if (hour < 18) {
                                greetingCtx = PesoContext.afternoonGreeting;
                              } else {
                                greetingCtx = PesoContext.eveningGreeting;
                              }
                              final greeting =
                                  PesoVoiceService.get(greetingCtx);
                              return GestureDetector(
                                onTap: () {
                                  if (_messages.isEmpty) {
                                    setState(() {
                                      _messages.add({
                                        'role': 'assistant',
                                        'content': PesoVoiceService.get(
                                            PesoContext.firstLogin),
                                      });
                                    });
                                  }
                                },
                                child: PesoMascot.withSpeech(
                                  size: 80,
                                  mood: PesoMood.happy,
                                  text:
                                      "$greeting\nAko si Peso — your money buddy!\nAsk me anything or just say what you spent.",
                                ),
                              );
                            }),
                            const SizedBox(height: 20),
                            // Contextual quick-action chips (time-based)
                            Builder(builder: (ctx) {
                              final hour = DateTime.now().hour;
                              final isMorning = hour >= 5 && hour < 12;
                              final isEvening = hour >= 17;
                              final chips = isMorning
                                  ? [
                                      "Log breakfast",
                                      "What's due this week?",
                                      "How am I doing this month?",
                                      "Check today's budget",
                                      "What if I cut $_topSpendingCategory by ₱500/month?",
                                    ]
                                  : isEvening
                                      ? [
                                          "Log dinner",
                                          "How did I do today?",
                                          "Where am I overspending?",
                                          "Update my savings",
                                          "What if I save 20% of my income?",
                                        ]
                                      : [
                                          "How am I doing this month?",
                                          "Where am I overspending?",
                                          "How can I save more?",
                                          "Am I on track with my budget?",
                                          "What if I cut $_topSpendingCategory by ₱500/month?",
                                        ];
                              return Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: chips
                                    .map((prompt) => ActionChip(
                                          label: Text(prompt,
                                              style: const TextStyle(
                                                  fontSize: 12)),
                                          onPressed: () {
                                            // Fill the input so the user can
                                            // review/edit before sending
                                            setState(() {
                                              _controller.text = prompt;
                                              _controller.selection =
                                                  TextSelection.fromPosition(
                                                TextPosition(
                                                    offset: _controller
                                                        .text.length),
                                              );
                                            });
                                            // Auto-focus the text field
                                            FocusScope.of(ctx)
                                                .requestFocus(FocusNode());
                                          },
                                        ))
                                    .toList(),
                              );
                            }),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.all(12),
                        itemCount: _messages.length + (_sending ? 1 : 0),
                        itemBuilder: (_, i) {
                          // Typing indicator as last item
                          if (_sending && i == _messages.length) {
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(14),
                                    topRight: Radius.circular(14),
                                    bottomRight: Radius.circular(14),
                                    bottomLeft: Radius.circular(2),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // ignore: prefer_const_constructors
                                    PesoMascot(
                                        size: 24, mood: PesoMood.thinking),
                                    const SizedBox(width: 8),
                                    const Text('Peso is thinking...',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontStyle: FontStyle.italic)),
                                    const SizedBox(width: 4),
                                    _TypingDots(),
                                  ],
                                ),
                              ),
                            );
                          }
                          final msg = _messages[i];

                          // Date divider — show when date changes between messages
                          final msgDate = msg['ts'] ?? '';
                          final prevDate =
                              i > 0 ? (_messages[i - 1]['ts'] ?? '') : '';
                          final showDateDivider =
                              msgDate.isNotEmpty && msgDate != prevDate;
                          Widget? dateDivider;
                          if (showDateDivider) {
                            final today = DateTime.now()
                                .toIso8601String()
                                .substring(0, 10);
                            final yesterday = DateTime.now()
                                .subtract(const Duration(days: 1))
                                .toIso8601String()
                                .substring(0, 10);
                            final label = msgDate == today
                                ? 'Today'
                                : msgDate == yesterday
                                    ? 'Yesterday'
                                    : msgDate;
                            dateDivider = Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(children: [
                                Expanded(
                                    child: Divider(
                                        color: Colors.grey
                                            .withValues(alpha: 0.3))),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey[500],
                                        fontWeight: FontWeight.w500),
                                  ),
                                ),
                                Expanded(
                                    child: Divider(
                                        color: Colors.grey
                                            .withValues(alpha: 0.3))),
                              ]),
                            );
                          }
                          final isUser = msg["role"] == "user";
                          final text = msg["text"]!;
                          final isError = msg["is_error"] == "true";

                          final bubble = Align(
                            alignment: isUser
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: GestureDetector(
                              onLongPress: () =>
                                  _showMessageMenu(context, text, isUser),
                              child: Container(
                                margin: EdgeInsets.symmetric(
                                    vertical: themeService.compactMode ? 2 : 4),
                                padding: EdgeInsets.symmetric(
                                    horizontal:
                                        themeService.compactMode ? 10 : 14,
                                    vertical:
                                        themeService.compactMode ? 7 : 10),
                                constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.of(context).size.width *
                                            0.78),
                                decoration: BoxDecoration(
                                  color: isUser
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerHighest,
                                  borderRadius: BorderRadius.only(
                                    topLeft: const Radius.circular(14),
                                    topRight: const Radius.circular(14),
                                    bottomLeft:
                                        Radius.circular(isUser ? 14 : 2),
                                    bottomRight:
                                        Radius.circular(isUser ? 2 : 14),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    isUser
                                        ? Text(text,
                                            style: TextStyle(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onPrimary,
                                                height: 1.4))
                                        : MarkdownBody(
                                            data: text,
                                            styleSheet: MarkdownStyleSheet(
                                              p: const TextStyle(height: 1.4),
                                              strong: const TextStyle(
                                                  fontWeight: FontWeight.bold),
                                              em: const TextStyle(
                                                  fontStyle: FontStyle.italic),
                                              listBullet:
                                                  const TextStyle(height: 1.4),
                                            ),
                                          ),
                                    // Action buttons on error messages
                                    if (isError && !_sending) ...[
                                      const SizedBox(height: 10),
                                      // Determine which buttons to show based on error type
                                      Builder(builder: (context) {
                                        final errorType =
                                            msg["error_type"] ?? 'other';
                                        final originalMsg =
                                            msg["original_user_msg"]
                                                ?.toString();
                                        final canRetry =
                                            _lastUserMessage != null;
                                        final canSwitchModel =
                                            errorType == 'auth' ||
                                                errorType == 'timeout' ||
                                                errorType == 'other';
                                        final canLogManually =
                                            originalMsg != null &&
                                                originalMsg.isNotEmpty;

                                        return Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            // Retry with next available model
                                            if (canRetry)
                                              _errorActionButton(
                                                icon: Icons.refresh,
                                                label: "Retry",
                                                color: Colors.blue,
                                                onTap: () {
                                                  setState(() =>
                                                      _messages.removeLast());
                                                  _send(
                                                      retryText:
                                                          _lastUserMessage);
                                                },
                                              ),
                                            // Try different model — only show if there's
                                            // still a provider to switch to
                                            if (canSwitchModel)
                                              _errorActionButton(
                                                icon: Icons.swap_horiz,
                                                label: "Switch Model",
                                                color: Colors.orange,
                                                onTap: () {
                                                  final switched =
                                                      AppConfig.autoFallback();
                                                  if (switched) {
                                                    setState(() =>
                                                        _messages.removeLast());
                                                    _send(
                                                        retryText:
                                                            _lastUserMessage);
                                                    ScaffoldMessenger.of(
                                                            context)
                                                        .showSnackBar(SnackBar(
                                                      content: Text(
                                                          "Trying ${AppConfig.activeModelLabel}..."),
                                                      behavior: SnackBarBehavior
                                                          .floating,
                                                      duration: const Duration(
                                                          seconds: 2),
                                                    ));
                                                  } else {
                                                    ScaffoldMessenger.of(
                                                            context)
                                                        .showSnackBar(
                                                            const SnackBar(
                                                      content: Text(
                                                          "All 8 models tried — log manually or check your connection."),
                                                      behavior: SnackBarBehavior
                                                          .floating,
                                                    ));
                                                  }
                                                },
                                              ),
                                            // Log manually — pre-fills AddExpenseScreen
                                            if (canLogManually)
                                              _errorActionButton(
                                                icon: Icons.edit_note,
                                                label: "Log Manually",
                                                color: Colors.green,
                                                onTap: () async {
                                                  final result =
                                                      await Navigator.push(
                                                          context,
                                                          MaterialPageRoute(
                                                              builder: (_) =>
                                                                  AddExpenseScreen(
                                                                    initialText:
                                                                        originalMsg,
                                                                    // AI just failed — skip auto-analysis
                                                                    skipAiAnalysis:
                                                                        true,
                                                                  )));
                                                  if (result == true &&
                                                      mounted) {
                                                    await _loadContext(
                                                        silent: true);
                                                    // Clear the error bubble and the user message above it
                                                    setState(() {
                                                      _lastUserMessage = null;
                                                    });
                                                  }
                                                },
                                              ),
                                          ],
                                        );
                                      }),
                                    ],
                                    const SizedBox(height: 2),
                                  ],
                                ),
                              ),
                            ),
                          );
                          // Wrap bubble with optional date divider above it
                          // For AI messages, add Peso avatar to the left
                          Widget displayBubble = bubble;
                          if (!isUser) {
                            displayBubble = Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                      bottom: 4, right: 4),
                                  // ignore: prefer_const_constructors
                                  child:
                                      PesoMascot(size: 22, mood: _pesoChatMood),
                                ),
                                Expanded(child: bubble),
                              ],
                            );
                          }
                          if (dateDivider != null) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [dateDivider, displayBubble],
                            );
                          }
                          return displayBubble;
                        },
                      ),
          ),
          // Session summary card — shown after AI responses with log_expense actions
          if (!_sessionSummaryDismissed &&
              _sessionSummaryItems.isNotEmpty &&
              !_sending)
            _buildSessionSummaryCard(),
          if (_sending)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: LinearProgressIndicator(),
            ),
          SafeArea(
            // top:false — only care about bottom inset here (keyboard + nav bar)
            top: false,
            child: Padding(
              padding: EdgeInsets.only(
                left: 12,
                right: 12,
                top: 8,
                // When keyboard is open: ride on top of it.
                // When keyboard is closed: still need to clear the system
                // navigation bar (3-button or gesture handle) by adding
                // MediaQuery.viewPadding.bottom on top of the base 8px.
                // Use viewPadding (not padding) — padding.bottom can be 0
                // when the keyboard is open in edgeToEdge mode.
                bottom: MediaQuery.of(context).viewInsets.bottom > 0
                    ? MediaQuery.of(context).viewInsets.bottom + 8
                    : MediaQuery.of(context).viewPadding.bottom + 8,
              ),
              child: Row(
                children: [
                  // Unified Smart Import button — camera + gallery + batch + paste
                  IconButton(
                    icon: Icon(Icons.camera_enhance,
                        size: 22, color: Theme.of(context).colorScheme.primary),
                    onPressed: _sending ? null : _showSmartImportSheet,
                    tooltip: "Smart Import",
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 2),
                  IconButton(
                    icon: Icon(
                      _isListening ? Icons.stop_circle : Icons.mic,
                      size: 22,
                      color: _isListening
                          ? Colors.red
                          : Theme.of(context).colorScheme.primary,
                    ),
                    onPressed: _sending || !_contextLoaded
                        ? null
                        : (_isListening
                            ? _voiceService.stop
                            : _startVoiceInput),
                    tooltip: "Voice input",
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 2),
                  // Manual entry — no AI needed
                  IconButton(
                    icon: Icon(Icons.edit_note,
                        size: 22, color: Theme.of(context).colorScheme.primary),
                    onPressed: _sending
                        ? null
                        : () async {
                            final result = await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const AddExpenseScreen()));
                            if (result == true && mounted) {
                              await _loadContext(silent: true);
                            }
                          },
                    tooltip: "Manual entry (no AI needed)",
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 140),
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                        child: TextField(
                          controller: _controller,
                          maxLines: 4,
                          minLines: 1,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) {
                            if (!_sending && _contextLoaded) _send();
                          },
                          decoration: InputDecoration(
                            hintText: _isListening
                                ? "Listening..."
                                : _sending
                                    ? "Peso is thinking…"
                                    : !_contextLoaded
                                        ? "Loading context…"
                                        : "Type or say what you spent…",
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24)),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Send button — disabled while sending to prevent duplicates
                  IconButton.filled(
                    onPressed: (_sending || !_contextLoaded) ? null : _send,
                    icon: const Icon(Icons.send_rounded, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      disabledBackgroundColor: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.4),
                      padding: const EdgeInsets.all(12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated 3-dot typing indicator
class _TypingDots extends StatefulWidget {
  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();
    _anim = Tween<double>(begin: 0, end: 1).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, __) {
        final phase = (_anim.value * 3).floor();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            return Container(
              width: 5,
              height: 5,
              margin: const EdgeInsets.only(right: 3),
              decoration: BoxDecoration(
                color: Colors.grey.withValues(alpha: phase == i ? 0.9 : 0.35),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}

// ── RE-LOG HELPER SHEET ────────────────────────────────────────────────────
/// Bottom sheet that lets the user manually log items that the AI skipped or
/// failed to record. Each item is pre-filled with the AI's parsed values and
/// the user can edit name, amount, and date before logging.
class _RelogHelperSheet extends StatefulWidget {
  final List<AiSessionResultItem> items;
  final VoidCallback onLogged;

  const _RelogHelperSheet({required this.items, required this.onLogged});

  @override
  State<_RelogHelperSheet> createState() => _RelogHelperSheetState();
}

class _RelogHelperSheetState extends State<_RelogHelperSheet> {
  late final List<_RelogItem> _items;

  @override
  void initState() {
    super.initState();
    _items = widget.items
        .map((i) => _RelogItem(
              nameCtrl: TextEditingController(text: i.itemName),
              amountCtrl: TextEditingController(
                  text: i.amount > 0 ? i.amount.toStringAsFixed(0) : ''),
              date: i.date.length >= 10
                  ? i.date.substring(0, 10)
                  : DateTime.now().toIso8601String().substring(0, 10),
              category: i.category.isNotEmpty ? i.category : 'Others',
              logged: false,
            ))
        .toList();
  }

  @override
  void dispose() {
    for (final item in _items) {
      item.nameCtrl.dispose();
      item.amountCtrl.dispose();
    }
    super.dispose();
  }

  Future<void> _logItem(int index) async {
    final item = _items[index];
    final name = item.nameCtrl.text.trim();
    final amount = double.tryParse(item.amountCtrl.text) ?? 0;
    if (name.isEmpty || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a valid name and amount'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await DBService.insertExpense({
      'item_name': name,
      'category': item.category,
      'amount': amount,
      'date': item.date,
      'time': '00:00',
      'payment_method': 'Cash',
      'notes': 'Manually re-logged',
      'ai_generated': 0,
      'confidence_score': 1.0,
      'is_want': 0,
    });
    // Notify all screens that an expense was added
    fireEvent(AppEvent.expenseChanged);
    setState(() => item.logged = true);
    // If all items logged, auto-close and notify
    if (_items.every((i) => i.logged)) {
      Navigator.pop(context);
      widget.onLogged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (ctx, scrollCtrl) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: Column(
          children: [
            // Handle
            Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: cs.onSurface.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text('Re-log missing items',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close')),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(16),
                itemCount: _items.length,
                itemBuilder: (_, i) {
                  final item = _items[i];
                  if (item.logged) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle,
                              color: Colors.green, size: 18),
                          const SizedBox(width: 8),
                          Text(item.nameCtrl.text,
                              style: const TextStyle(
                                  color: Colors.green,
                                  fontWeight: FontWeight.w500)),
                          const Text(' — logged',
                              style:
                                  TextStyle(color: Colors.green, fontSize: 12)),
                        ],
                      ),
                    );
                  }
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.category,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurface.withValues(alpha: 0.5))),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: item.nameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Item name',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: item.amountCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Amount',
                                    prefixText: '${CurrencyService.symbol} ',
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(Icons.calendar_today_outlined,
                                  size: 12,
                                  color: cs.onSurface.withValues(alpha: 0.5)),
                              const SizedBox(width: 4),
                              Text(item.date,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          cs.onSurface.withValues(alpha: 0.6))),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: DateTime.tryParse(item.date) ??
                                        DateTime.now(),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime.now(),
                                  );
                                  if (picked != null) {
                                    setState(() => item.date = picked
                                        .toIso8601String()
                                        .substring(0, 10));
                                  }
                                },
                                child: Text('(change)',
                                    style: TextStyle(
                                        fontSize: 11, color: cs.primary)),
                              ),
                              const Spacer(),
                              FilledButton(
                                onPressed: () => _logItem(i),
                                style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 6),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact),
                                child: const Text('Log this',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        ],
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
}

class _RelogItem {
  TextEditingController nameCtrl;
  TextEditingController amountCtrl;
  String date;
  String category;
  bool logged;

  _RelogItem({
    required this.nameCtrl,
    required this.amountCtrl,
    required this.date,
    required this.category,
    required this.logged,
  });
}
