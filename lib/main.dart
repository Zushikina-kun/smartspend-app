import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/app_localizations.dart';
import 'screens/splash_screen.dart';
import 'services/theme_service.dart';
import 'services/currency_service.dart';
import 'services/notification_service.dart';
import 'services/proactive_nudge_service.dart';
import 'services/app_config.dart';
import 'services/db_service.dart';
import 'services/pro_service.dart';
import 'services/analytics_service.dart';
import 'services/doe_service.dart';
import 'services/psa_service.dart';
import 'services/debug_service.dart';

final themeService = ThemeService();

/// Global locale notifier — settings screen writes to this to change language.
final localeNotifier = ValueNotifier<Locale>(const Locale('en'));

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await initAppVersion();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
  ));

  await Firebase.initializeApp();
  await AnalyticsService.init();

  // App Check — Play Integrity for Play Store builds, debug provider otherwise
  // Play Integrity only works for apps installed via Play Store with valid signing
  // For sideloaded APKs (QA testing), use debug provider
  try {
    if (kIsWeb) {
      await FirebaseAppCheck.instance.activate(
        webProvider: ReCaptchaV3Provider('placeholder-site-key'),
      );
    } else {
      await FirebaseAppCheck.instance.activate(
        // Use debug provider for all non-Play-Store builds
        // Switch to playIntegrity only when publishing to Play Store
        androidProvider: AndroidProvider.debug,
      );
    }
  } catch (_) {
    // App Check activation failed — auth still works without it
  }

  // Fetch API key from Remote Config (fails silently — uses local fallback)
  try {
    await AppConfig.init();
  } catch (e) {
    // Remote Config unavailable — local fallback key will be used.
    // Store the error so it appears in the debug log.
    try {
      await DBService.setSetting(
          'rc_last_fetch_status', 'ERROR: ${e.toString().substring(0, 120)}');
    } catch (_) {}
  }

  // Initialize Pro entitlement (v3.x: always Pro; v4.0: RevenueCat check)
  await ProService.init();

  // Restore saved locale before the app renders
  final savedLang = await DBService.getSetting('app_language');
  if (savedLang == 'tl') localeNotifier.value = const Locale('tl');
  if (savedLang == 'ceb') localeNotifier.value = const Locale('ceb');

  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;

  await runZonedGuarded(() async {
    await CurrencyService.init();
    await NotificationService.init();
    NotificationService.checkAndNotify();
    NotificationService.checkRecurringDue();
    NotificationService.checkDebtsDue();
    NotificationService.checkGoalDeadlines();
    NotificationService.checkDailyBriefing();
    // Anomaly detection — only if not disabled in settings
    DBService.getSetting('anomaly_detection_enabled').then((val) {
      if (val != 'false') NotificationService.checkAnomalyDetection();
    }).catchError((_) {
      NotificationService.checkAnomalyDetection();
    });
    NotificationService.checkCategoryVelocity();
    NotificationService.checkWantSpendingAlert();
    // Auto-purge soft-deleted expenses older than 30 days (E-1)
    DBService.purgeExpiredDeletedExpenses().catchError((_) {});
    // Proactive nudges — forward-looking alerts (subscription due, pace high, goal close, etc.)
    ProactiveNudgeService.check();
    // Background refresh of government data feeds (fire-and-forget)
    // Force a refresh if DOE data has never been successfully fetched
    DoeService.isLiveFeedUnavailable().then((unavailable) {
      DoeService.refreshInBackground(forceIfNeverFetched: unavailable);
    }).catchError((_) {
      DoeService.refreshInBackground();
    });
    PsaService.refreshInBackground();
    runApp(const SmartSpendApp());
  }, (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
  });
}

class SmartSpendApp extends StatefulWidget {
  const SmartSpendApp({super.key});

  @override
  State<SmartSpendApp> createState() => _SmartSpendAppState();
}

class _SmartSpendAppState extends State<SmartSpendApp> {
  // App lock is now handled only at login/splash — not on resume.
  // Users should not need to re-authenticate every time they switch apps.
  // The AppLockScreen is still used by SplashScreen for the initial
  // PIN/biometric check when the app is opened fresh after a logout.

  @override
  void initState() {
    super.initState();
    themeService.addListener(() => setState(() {}));
    localeNotifier.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Spend',
      locale: localeNotifier.value,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      themeMode: themeService.themeMode,
      theme: themeService.lightTheme,
      darkTheme: themeService.darkTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(themeService.textScale),
        ),
        child: child!,
      ),
      home: const SplashScreen(),
    );
  }
}
