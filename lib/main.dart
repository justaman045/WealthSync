// lib/main.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:money_control/l10n/app_localizations.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:get/get.dart';
import 'dart:math';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:money_control/Components/methods.dart';
import 'package:money_control/Utils/web_reload_stub.dart'
    if (dart.library.html) 'package:money_control/Utils/web_reload_web.dart';

import 'package:money_control/firebase_options.dart';
import 'package:money_control/Screens/main_shell.dart';
import 'package:money_control/Screens/budget.dart';
import 'package:money_control/Screens/subscription_screen.dart';
import 'package:money_control/Screens/splashscreen.dart';
import 'package:money_control/Screens/onboarding_screen.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Services/background_worker.dart';
import 'package:money_control/Services/app_analytics.dart';
import 'package:money_control/Services/local_backup_service.dart';
import 'package:money_control/Services/update_checker.dart';
import 'package:money_control/Services/biometric_service.dart';
import 'package:money_control/Services/notification_service.dart';
import 'package:money_control/Services/onboarding_status.dart';
import 'package:money_control/Services/performance_controller.dart';
import 'package:money_control/Services/connectivity_controller.dart';
import 'package:money_control/Controllers/privacy_controller.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Controllers/tutorial_controller.dart';
import 'package:money_control/Controllers/subscription_controller.dart';
import 'package:money_control/Controllers/auth_controller.dart';
import 'package:money_control/Controllers/goals_controller.dart';
import 'package:money_control/Controllers/loan_controller.dart';
import 'package:money_control/Controllers/challenges_controller.dart';
import 'package:money_control/Controllers/analytics_controller.dart';
import 'package:money_control/Controllers/budget_controller.dart';
import 'package:money_control/Controllers/lent_money_controller.dart';
import 'package:money_control/Controllers/recurring_payment_controller.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Controllers/profile_controller.dart';
import 'package:money_control/Services/widget_service.dart';
import 'package:money_control/Services/widget_action_queue.dart';
import 'package:money_control/Services/emergency_fund_service.dart';
import 'package:money_control/Utils/widget_action.dart';
import 'package:money_control/Services/iap_service.dart';
import 'package:money_control/Services/payment_config_service.dart';
import 'package:money_control/Services/feature_flag_service.dart';
import 'package:money_control/Services/category_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:money_control/Platform/widget_platform.dart';
import 'package:money_control/Screens/add_transaction.dart';
import 'package:money_control/Services/cache_service.dart';

// ---- THEME CONTROLLER ----
class ThemeController extends GetxController {
  // Dark-first default until a stored preference loads from Firestore.
  Rx<ThemeMode> currentTheme = ThemeMode.dark.obs;

  ThemeMode get themeMode => currentTheme.value;
  StreamSubscription<DocumentSnapshot>? _themeSubscription;
  StreamSubscription<User?>? _authSub;

  @override
  void onInit() {
    super.onInit();
    // On web, bind the theme only via the explicit post-registration
    // resubscribe() calls (mainCommon + _handleAuthChange). Binding to the auth
    // stream here would run _fetchThemeOnce()'s transient .get() on every auth
    // emission — including before TransactionController's .snapshots() exists —
    // which re-triggers the Firebase JS SDK ca9/b815 corruption the whole web
    // flow is shaped around avoiding. Native keeps the live auth listener.
    if (!kIsWeb) {
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        _listenToThemeChanges();
      });
    }
  }

  @override
  void onClose() {
    _themeSubscription?.cancel();
    _authSub?.cancel();
    super.onClose();
  }

  void setTheme(bool dark) {
    final mode = dark ? ThemeMode.dark : ThemeMode.light;
    if (currentTheme.value != mode) {
      currentTheme.value = mode;
      Get.changeThemeMode(mode);
      _saveThemeToFirestore(dark);
    }
  }

  // Called locally when setting updates, but avoid loop if update comes from stream
  Future<void> _saveThemeToFirestore(bool isDark) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && user.email != null) {
      await FirebaseFirestore.instance.collection("users").doc(user.email).set({
        "darkMode": isDark,
      }, SetOptions(merge: true));
    }
  }

  void resubscribe() {
    _themeSubscription?.cancel();
    _themeSubscription = null;
    _listenToThemeChanges();
  }

  void _listenToThemeChanges() {
    _themeSubscription?.cancel();
    _themeSubscription = null;
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && user.email != null) {
      if (kIsWeb) {
        _fetchThemeOnce(user.email!);
      } else {
        _themeSubscription = FirebaseFirestore.instance
            .collection("users")
            .doc(user.email)
            .snapshots()
            .listen((snapshot) {
              _applyThemeSnapshot(snapshot);
            }, onError: (e) => debugPrint('ThemeController stream error: $e'));
      }
    }
  }

  void _applyThemeSnapshot(DocumentSnapshot snapshot) {
    if (snapshot.exists) {
      final data = snapshot.data();
      if (data != null &&
          data is Map<String, dynamic> &&
          data.containsKey("darkMode")) {
        final isDark = data["darkMode"] == true;
        final newMode = isDark ? ThemeMode.dark : ThemeMode.light;
        if (currentTheme.value != newMode) {
          currentTheme.value = newMode;
          Get.changeThemeMode(newMode);
        }
      }
    }
  }

  Future<void> _fetchThemeOnce(String email) async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection("users")
          .doc(email)
          .get();
      _applyThemeSnapshot(snapshot);
    } catch (e) {
      debugPrint('ThemeController get error: $e');
    }
  }
}

// Accessed via Get.find<ThemeController>() after mainCommon() registers it.
late final ThemeController themeController;
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();
bool _b815ReloadScheduled = false;

// ---- MAIN ----
void main() {
  mainCommon();
}

Future<void> mainCommon({bool isTest = false}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The bundled Inter typeface is redistributed under the SIL Open Font
  // License, which requires its license text to travel with it. Registering it
  // here also lists Inter on the app's licenses page.
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Inter'], license);
  });
  await LocalCacheService.init();
  // Firebase must be initialized BEFORE any controller touches
  // FirebaseAuth.instance — ThemeController.onInit subscribes to
  // authStateChanges() immediately on native (previously the app crashed on
  // cold start with `[core/no-app] No Firebase App '[DEFAULT]' has been
  // created`).
  // Android may already create the default Firebase app through the native
  // Firebase initialization provider. Avoid attempting to create it twice,
  // which throws [core/duplicate-app] before runApp() and leaves the native
  // splash screen visible indefinitely.
  if (Firebase.apps.isEmpty) {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    } on FirebaseException catch (e) {
      // FirebaseInitProvider may create the Android default app before the
      // Dart Firebase plugin can see it. In that case initializeApp reports
      // duplicate-app even though the existing default app is usable.
      if (e.code != 'duplicate-app') rethrow;
      debugPrint('Firebase default app already initialized natively.');
    }
  }
  // Must be registered after ensureInitialized so GetX platform channels work.
  themeController = Get.put(ThemeController());
  TutorialController.isTestMode = isTest;
  Get.testMode = isTest;
  // Native binds the theme stream now. Web defers to _handleAuthChange's
  // post-registration resubscribe() so the first theme .get() never precedes
  // TransactionController's persistent .snapshots() (JS SDK ca9/b815).
  if (!kIsWeb) {
    themeController.resubscribe();
  }

  if (!isTest) {
    // Debug builds are excluded from Crashlytics so a developer's hot-reload
    // crash never lands in the production dashboard. Analytics events are
    // still logged in debug (they only appear in the DebugView stream).
    AppAnalytics.configureCollection();
    AppAnalytics.init(enabled: true);

    // Pass all uncaught "fatal" errors from the framework to Crashlytics
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;

    // Pass all uncaught asynchronous errors that aren't handled by the Flutter framework to Crashlytics
    PlatformDispatcher.instance.onError = (error, stack) {
      final errorStr = error.toString();
      debugPrint("🔴 Async Error: $error");
      debugPrint(stack.toString());

      // Firebase JS SDK b815: AsyncQueue is in a failed state after ca9 assertion.
      // No recovery possible without page reload. Detect and auto-reload once.
      if (kIsWeb && errorStr.contains('b815') && !_b815ReloadScheduled) {
        _b815ReloadScheduled = true;
        debugPrint(
          '⚠️ Firestore SDK corrupted (b815). Reloading page in 2s...',
        );
        Future.delayed(const Duration(seconds: 2), () {
          reloadPage();
        });
      }

      try {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      } catch (e) {
        debugPrint("⚠️ Failed to report to Crashlytics: $e");
      }
      return true;
    };
  }

  // Firestore offline persistence (no-op on web, IndexedDB is always-on)
  if (!kIsWeb) {
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
    );
  }

  // Initialize Controllers (synchronous registrations only — the first frame
  // depends on these being resolvable).
  Get.put(PrivacyController());
  Get.put(CurrencyController());
  Get.put(AuthController());
  Get.put(SubscriptionController());
  Get.put(PaymentConfigService());
  Get.put(FeatureFlagService());

  // Force privacy blur off the instant an admin hides the feature — "as if
  // never there". Reads local Rx state only (no Firestore), so it is safe on
  // every platform including the web b815 constraints; every masking widget
  // already listens to isPrivacyMode, so one flip un-blurs them reactively.
  ever(FeatureFlagService.to.statusMap, (_) {
    // Mirror the live status map into SharedPreferences so the background
    // isolate (WorkManager) can honor `hidden` kill-switches even when its own
    // auth/network read fails (the isolate is fail-closed on this mirror).
    unawaited(BackgroundWorker.mirrorFeatureFlags(FeatureFlagService.to.statusMap));
    if (FeatureFlagService.to.isHidden('privacy_mode')) {
      Get.find<PrivacyController>().isPrivacyMode.value = false;
    }
    // Mirror for biometric lock: hiding the flag must force-flip the lock
    // state off (isAuthenticated → true + pref down) so `lockActive` is false
    // everywhere the instant the admin hides it.
    if (Get.isRegistered<BiometricService>() &&
        FeatureFlagService.to.isHidden('biometric_app_lock')) {
      final bio = Get.find<BiometricService>();
      bio.isAuthenticated.value = true;
      bio.isBiometricEnabled.value = false;
      unawaited(
        SharedPreferences.getInstance().then((prefs) {
          if (prefs.getBool('biometric_enabled') ?? false) {
            return prefs.setBool('biometric_enabled', false);
          }
          return Future.value();
        }).catchError((_) {}),
      );
    }
  });
  Get.put(PerformanceController());
  Get.put(ConnectivityController());
  Get.put(IapService());
  final bioService = Get.put(BiometricService());

  // Heavy async startup (IAP product query over the network, home-widget
  // registration, WorkManager, notification permission) is deferred until
  // after the first frame so the splash paints immediately on low-end devices
  // and slow networks. Order inside the callback mirrors the original.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _deferredStartup(isTest);
  });

  // Check biometrics on launch
  await bioService.checkBiometricOnLaunch();

  // Init Notifications with callback.
  //
  // Guarded: the notification plugin is an optional feature, and a failure
  // here would abort `mainCommon` BEFORE `runApp` — the app would never
  // paint a screen. (This is not hypothetical: the plugin throws on iOS when
  // the Darwin settings are missing, which they were.)
  try {
    await NotificationService.init(
      onDidReceiveNotificationResponse: (response) {
        // Biometric lock: a locked app must never let a notification deep-link
        // push content over the lock screen.
        if (bioService.lockActive && !bioService.isAuthenticated.value) {
          return;
        }
        // A signed-out app must not push the main shell (or any app screen)
        // over the login screen: the shell reads the signed-in user's data, so
        // it renders an empty home — and the user is left staring at a screen
        // they never asked for, on top of the login form. A notification tap
        // while signed out is a no-op; signing in lands on home anyway.
        if (FirebaseAuth.instance.currentUser == null) {
          debugPrint(
            'Notification tap ignored: the app is signed out.',
          );
          return;
        }
        switch (response.payload) {
          case 'budget':
            // Route budget alerts to the budget screen (respect the kill-switch;
            // a hidden budget flag must not open the UI).
            if (FeatureFlagService.to.isHidden('budget')) {
              Get.to(() => const MainShell());
            } else {
              Get.to(() => const CategoryBudgetScreen());
            }
          case 'subscription':
            Get.to(() => const SubscriptionScreen());
          default:
            Get.to(() => const MainShell());
        }
      },
    );
  } catch (e) {
    debugPrint('NotificationService.init failed at startup: $e');
  }

  runApp(RootApp(isTest: isTest));
}

/// Runs after the first frame so expensive one-time platform init does not
/// delay the initial render.
Future<void> _deferredStartup(bool isTest) async {
  // Each step is guarded individually. These run BEFORE runApp and are awaited
  // in sequence, so a single throw (a plugin that fails to register, a
  // notification permission query that errors) used to skip everything after
  // it — most importantly `enableNetwork()`, leaving the app permanently
  // offline and blank. One broken optional feature must not take the app down.
  Future<void> step(String label, Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      debugPrint('$label failed at startup: $e');
    }
  }

  await step('WidgetService.init', WidgetService.init);
  await step('IapService.init', () => Get.find<IapService>().init());
  await step('BackgroundWorker.init', BackgroundWorker.init);

  await step('Notification permission request', () async {
    if (!isTest && !kIsWeb) {
      // Android 13+ needs POST_NOTIFICATIONS; iOS needs the alert/badge/sound
      // grant and silently drops every notification until it is given.
      await NotificationService.requestPermission();
    }
  });

  // On web, enableNetwork() stays deferred to after login (see b815 note in
  // _handleAuthChange). Native platforms keep the existing behavior.
  if (!kIsWeb) {
    await step('Firestore enableNetwork', () async {
      await FirebaseFirestore.instance.enableNetwork();
      syncPendingTransactions();
    });
  }
}

// Load theme BEFORE app builds

// ---- ROOT APP ----

/// Whether [email] still needs onboarding.
///
/// Delegates to [OnboardingStatus] so this check and
/// `AuthController.routeAfterSignIn` cannot disagree about a session. The
/// per-email stamping rule lives with the extracted implementation.
Future<bool> _checkOnboardingStatus(String email) =>
    OnboardingStatus.isOnboardedFor(email);

class RootApp extends StatefulWidget {
  final bool isTest;
  const RootApp({super.key, this.isTest = false});

  @override
  State<RootApp> createState() => _RootAppState();
}

class _RootAppState extends State<RootApp> with WidgetsBindingObserver {
  late final BiometricService _bioService;
  StreamSubscription<Uri?>? _widgetClickSub;
  Worker? _widgetPendingWorker;
  Worker? _widgetReadyWorker;
  Worker? _widgetUnlockWorker;
  Worker? _reconnectWorker;

  // ---- SESSION LIFECYCLE ----
  //
  // The auth listener lives HERE, not in the route-level AuthChecker. The
  // checker is the Navigator's `home:` route, and the first successful
  // sign-in replaces it with `Get.offAll` — which removes every route below
  // the new one and takes the checker (and its listener) with it. The app was
  // then left with no owner for the auth stream at all: the sign-out teardown
  // never ran, the second sign-in in the same process skipped the whole
  // session lifecycle (phase-2 controllers, interrupted-deletion resume,
  // analytics attribution), and the home-widget queue stayed pinned to "not
  // ready" forever.
  //
  // This State is the app root: it lives as long as the process does.
  StreamSubscription<User?>? _authSub;

  /// The uid whose session has already been handled. Guards against
  /// re-processing the same session (the initState call vs the first stream
  /// emission).
  String? _handledUid;

  /// Whether the SIGNED-OUT state has already been handled.
  ///
  /// The signed-out state needs a marker of its own: a null uid cannot
  /// double as both "already handled" and "not handled yet". With a single
  /// null marker, the retry reset in the catch block (`_handledUid = null`)
  /// made the NEXT sign-out look like a duplicate of an already-handled
  /// signed-out state — so the teardown was skipped and the previous
  /// account's controllers, caches and analytics id survived into the next
  /// session.
  bool _handledSignedOut = false;

  /// Whether a SIGNED-IN session has already been handled in this process.
  ///
  /// This is what separates a real sign-out from the "signed out" the app
  /// reports at COLD START. On web the JS SDK restores the persisted session
  /// asynchronously, so `FirebaseAuth.instance.currentUser` is null when
  /// `initState` reads it even for a signed-in user; on native the same
  /// window exists before the persisted session is restored.
  ///
  /// Running the teardown on that cold-start null was destructive: the
  /// teardown is async (file I/O for the caches, the offline queue and the
  /// local backup), so it could land AFTER the restored session had already
  /// started and wipe ITS state — the analytics user id (`setUserId(null)`
  /// after the restored session's `setUserId(uid)`), the queued home-widget
  /// tap that launched the app, the offline queue and the local cache.
  ///
  /// A teardown is only meaningful once a session existed in this process:
  /// at cold start there is no user-scoped state to tear down. The offline
  /// queue does not need it either — `syncPendingTransactions` already drops
  /// queued writes whose `ownerEmail`/`ownerUid` is not the signed-in user,
  /// so a stale queue can never land in another account.
  bool _handledAnyUser = false;

  /// Whether the one-time on-device backup has run for the current session.
  bool _didInitialBackup = false;

  @override
  void initState() {
    super.initState();
    _bioService = Get.find<BiometricService>();
    WidgetsBinding.instance.addObserver(this);
    _initWidgetClickHandling();
    _initReconnectHandling();
    _initAuthSession();
  }

  void _initAuthSession() {
    _handleAuthChange(FirebaseAuth.instance.currentUser);
    _authSub = FirebaseAuth.instance
        .authStateChanges()
        .listen(_handleAuthChange);
  }

  void _handleAuthChange(User? user) async {
    // A fresh email signup is mid-flight and owns the session. Let it finish
    // its authenticated setup (display name, verification mail, Firestore user
    // doc) before the app tears that session down — it signs out on its own
    // afterwards. Checked BEFORE the dedupe below so this emission is not
    // recorded as handled, otherwise the account would be left signed in with
    // no Phase-2 controllers registered.
    if (AuthController.signupInProgress) return;
    // Skip re-processing the same session (initState call vs first stream
    // emission), but never drop a null→user transition — a null first
    // emission is also a no-op, so deduping it is harmless.
    final uid = user?.uid;
    if (uid == null) {
      // A cold start that reports "signed out" is NOT a sign-out: the
      // persisted session may still be restoring (web restores it
      // asynchronously, so `currentUser` is null at startup). Tearing the
      // session down here destroyed the state of the session that was about
      // to start — see [_handledAnyUser]. Nothing is user-scoped yet at this
      // point, so there is nothing to tear down.
      if (!_handledAnyUser) return;
      if (_handledSignedOut) return;
      _handledSignedOut = true;
      _handledUid = null;
    } else {
      if (uid == _handledUid) return;
      _handledUid = uid;
      _handledSignedOut = false;
      _handledAnyUser = true;
    }
    // Attribute crashes/events to this account. Set here (once per uid, on every
    // sign-in path incl. a restored cold-start session) and cleared in
    // AuthController.disposeUserScopedState — the single teardown list.
    if (uid != null) AppAnalytics.setUserId(uid);
    // Anchor to the user this invocation was triggered for. The web branch
    // awaits several 500 ms delays; if the user signs out or switches accounts
    // mid-flight, a stale invocation must not register controllers afterwards.
    final anchorUid = user?.uid;
    bool authStale() {
      final current = FirebaseAuth.instance.currentUser;
      return current?.uid != anchorUid;
    }

    try {
      final isOAuthUser =
          user?.providerData.any(
            (p) => p.providerId == 'google.com' || p.providerId == 'apple.com',
          ) ??
          false;
      if (user != null && (user.emailVerified || isOAuthUser)) {
        // Finish a deletion that was interrupted after the account's data was
        // already gone (UserService.deleteAccount writes its marker last, just
        // before removing the profile/auth user). Native only: the web listener
        // ordering here is fragile, and a browser session is the least likely
        // place to be killed mid-delete. Costs one marker read per sign-in.
        if (!kIsWeb) {
          final resumed = await Get.find<AuthController>()
              .resumeInterruptedDeletion();
          if (resumed || authStale()) return;
        }
        // On web, initialize Firestore network here (after auth, before Phase 2)
        // so the first JS SDK operation is a persistent .snapshots() listener
        // from TransactionController, not a transient .get() — this avoids the
        // WatchChangeAggregator ca9/b815 assertion bug in Firebase JS SDK.
        if (kIsWeb) {
          try {
            await FirebaseFirestore.instance.enableNetwork();
          } catch (e) {
            debugPrint('enableNetwork error: $e');
          }
          if (authStale()) return;
        }
        if (!Get.isRegistered<TransactionController>()) {
          Get.put(TransactionController(), permanent: true);
        }
        // On web, resubscribe theme AFTER TransactionController so that
        // _fetchThemeOnce()'s transient .get() runs AFTER persistent .snapshots()
        // listeners are established — avoids the ca9/b815 watch aggregator bug.
        if (!kIsWeb) {
          Get.find<ThemeController>().resubscribe();
        } else {
          if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
          if (authStale()) return;
          Get.find<ThemeController>().resubscribe();
          syncPendingTransactions();
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<ProfileController>()) {
          Get.put(ProfileController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<AnalyticsController>()) {
          Get.put(AnalyticsController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<BudgetController>()) {
          Get.put(BudgetController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<GoalsController>()) {
          Get.put(GoalsController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<EmergencyFundService>()) {
          Get.put(EmergencyFundService(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<LoanController>()) {
          Get.put(LoanController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<ChallengesController>()) {
          Get.put(ChallengesController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<LentMoneyController>()) {
          Get.put(LentMoneyController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<RecurringPaymentController>()) {
          Get.put(RecurringPaymentController(), permanent: true);
        }
        // Start PaymentConfigService polling AFTER all persistent .snapshots()
        // listeners are established. A transient .get() before persistent targets
        // can trigger the Firestore JS SDK WatchChangeAggregator ca9/b815 bug.
        if (kIsWeb && Get.isRegistered<PaymentConfigService>()) {
          PaymentConfigService.to.startPolling();
        }
        if (kIsWeb && Get.isRegistered<FeatureFlagService>()) {
          FeatureFlagService.to.startPolling();
        }
        final email = user.email;
        // One-time migration: deduplicate categories that differ only in casing
        // (emi/EMI/Emi → Emi) and title-case the canonical name. Runs once per
        // app version via a SharedPreferences flag inside the service.
        if (email != null) {
          await CategoryService().migrateDuplicateCategories(
            txCtrl: Get.isRegistered<TransactionController>()
                ? Get.find<TransactionController>()
                : null,
          );
        }
        if (!_didInitialBackup && email != null) {
          _didInitialBackup = true;
          unawaited(
            LocalBackupService.backupUserTransactions(email, reportErrors: false),
          );
        }
        // Offer the emergency fund goal when balance < 6× income. The
        // confirmation dialog is shown by the Goals screen, which observes
        // EmergencyFundService.to.offered.
        if (Get.isRegistered<EmergencyFundService>()) {
          unawaited(
            EmergencyFundService.to.checkEligibility(),
          );
        }
      } else {
        // Bail if a new user signed in while a stale logout/verification
        // invocation was in flight — never tear down the fresh session.
        if (authStale()) return;
        // The app-lifetime owner of the home-widget readiness flag. The main
        // shell publishes "ready" when it owns the frame, but it cannot
        // publish "not ready": its State is disposed on any route swap, and a
        // dispose that clears the flag can land after the replacement shell
        // has already published "ready" (the shortcut then stays dead for the
        // rest of the process). A sign-out is the one moment the flag must
        // drop, and this is the app-lifetime place that knows about it — and
        // it must happen BEFORE the async teardown, so a widget tap that
        // arrives in between is not routed over the login screen.
        WidgetActionQueue.markReady(false);
        // One shared teardown list (AuthController owns it) so a stream-driven
        // sign-out cannot leak state that the explicit sign-out path clears —
        // that drift had already cost us AuditController. Awaited for the same
        // reason: an unawaited cache clear can land after a fast re-login.
        await AuthController.disposeUserScopedState();
        _didInitialBackup = false;
        // Reset biometric lock state on logout so the next sign-in on a shared
        // device starts unlocked and can set its own preference — a stale
        // device-wide pref must not lock the new session.
        if (Get.isRegistered<BiometricService>()) {
          final bio = Get.find<BiometricService>();
          bio.isAuthenticated.value = true;
          bio.isBiometricEnabled.value = false;
          unawaited(
            SharedPreferences.getInstance().then(
              (prefs) => prefs.setBool('biometric_enabled', false),
            ).catchError((_) => false),
          );
        }
        if (user != null && !user.emailVerified && !isOAuthUser) {
          FirebaseAuth.instance.signOut();
        }
      }
    } catch (e) {
      // A throw mid-registration can leave a half-registered controller set
      // while the app carries on. Clearing the dedupe marker means the next
      // auth emission retries from the top instead of silently keeping the
      // broken half-session alive.
      debugPrint('Auth change handler error: $e');
      _handledUid = null;
      _handledSignedOut = false;
    }
  }

  /// Reconnect handling: the offline banner promises "changes will sync when
  /// you reconnect", but the queued writes were only replayed at startup and
  /// sign-in. A stream that exhausted its retries also stayed dead for the
  /// rest of the session. Both are recoverable the moment the device is back
  /// online, so that is when we do it.
  void _initReconnectHandling() {
    if (!Get.isRegistered<ConnectivityController>()) return;
    _reconnectWorker = ever<bool>(ConnectivityController.to.isOnline, (online) {
      if (!online) return;
      unawaited(syncPendingTransactions().catchError((Object e) {
        debugPrint('Reconnect: offline queue flush failed: $e');
      }));
      if (Get.isRegistered<TransactionController>()) {
        Get.find<TransactionController>().refreshStreamsIfDead();
      }
    });
  }

  void _initWidgetClickHandling() {
    if (kIsWeb) return;
    // Kill-switch: a `hidden` home_widget flag makes widget taps dead — the
    // feature reads as if it never existed (no cold/warm-start navigation).
    if (FeatureFlagService.to.isHidden('home_widget')) return;

    // A tap can arrive at any moment — during the splash, on the login screen,
    // mid-onboarding, or behind the biometric lock. Nothing is routed from the
    // listener itself: the action is queued and drained once the main shell is
    // on screen and the lock is open (see [_flushWidgetActions]).
    _widgetPendingWorker = ever<WidgetAction?>(
      WidgetActionQueue.pending,
      (_) => _flushWidgetActions(),
    );
    _widgetReadyWorker = ever<bool>(
      WidgetActionQueue.ready,
      (_) => _flushWidgetActions(),
    );
    _widgetUnlockWorker = ever<bool>(_bioService.isAuthenticated, (value) {
      if (value) _flushWidgetActions();
    });

    // Cold start: app opened via widget tap
    HomeWidget.initiallyLaunchedFromHomeWidget()
        .then((uri) {
          final action = parseWidgetAction(uri);
          if (action != null) WidgetActionQueue.push(action);
        })
        .catchError((e) {
          debugPrint('HomeWidget error: $e');
        });
    // Warm start: app already running when widget tapped
    _widgetClickSub = HomeWidget.widgetClicked.listen((uri) {
      final action = parseWidgetAction(uri);
      if (action != null) WidgetActionQueue.push(action);
    });
  }

  /// Routes a queued widget action only when it cannot land on top of the
  /// splash, the login screen, onboarding, or the biometric lock.
  void _flushWidgetActions() {
    if (!WidgetActionQueue.ready.value) return;
    // Biometric lock: a locked device must never let a widget tap push content
    // over the lock screen. The action stays queued until the unlock.
    if (_bioService.lockActive && !_bioService.isAuthenticated.value) return;
    final action = WidgetActionQueue.take();
    if (action == null) return;
    switch (action) {
      case WidgetAction.addTransaction:
        Get.to(() => const PaymentScreen(type: PaymentType.send));
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _widgetClickSub?.cancel();
    _widgetPendingWorker?.dispose();
    _widgetReadyWorker?.dispose();
    _widgetUnlockWorker?.dispose();
    _reconnectWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Lock app when backgrounded
      if (_bioService.lockActive) {
        _bioService.isAuthenticated.value = false;
      }
    } else if (state == AppLifecycleState.resumed) {
      // Trigger auth on resume
      if (_bioService.lockActive &&
          !_bioService.isAuthenticated.value) {
        _bioService.authenticate();
      }
      // Check subscription on resume (skip on web — Firestore 12.7.0 SDK bug
      // corrupts internal state when listeners re-open into a broken session)
      if (!kIsWeb) SubscriptionController.to.checkSubscriptionStatus();
      // A stream that gave up retrying while the app was backgrounded can be
      // re-opened now; nothing else recovers it until the app restarts.
      if (Get.isRegistered<TransactionController>()) {
        Get.find<TransactionController>().refreshStreamsIfDead();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(390, 844),
      builder: (_, __) {
        return GetMaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          debugShowCheckedModeBanner: false,
          title: "WealthSync",
          defaultTransition: Transition.fadeIn,
          transitionDuration: const Duration(milliseconds: 300),
          themeMode: themeController.themeMode,
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (appContext, child) {
            final width = MediaQuery.of(appContext).size.width;
            if (width > 600) {
              final designWidth = max(390.0, width / 1.3);
              ScreenUtil.init(appContext, designSize: Size(designWidth, 844));
            }
            return child ?? const SizedBox.shrink();
          },
          home: Obx(() {
            if (_bioService.lockActive &&
                !_bioService.isAuthenticated.value) {
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_outline, size: 64.sp,
                          color: Colors.grey),
                      SizedBox(height: 16.h),
                      Text(
                        "App Locked",
                        style: TextStyle(
                          fontSize: 20.sp,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 8.h),
                      Text(
                        "Authenticate to continue",
                        style: TextStyle(fontSize: 14.sp,
                            color: Colors.grey),
                      ),
                      SizedBox(height: 24.h),
                      FilledButton.icon(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final ok = await _bioService.authenticate();
                          if (!ok) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text(
                                    "Authentication failed. Try again."),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.fingerprint),
                        label: const Text("Unlock"),
                      ),
                    ],
                  ),
                ),
              );
            }
            return AuthChecker(isTest: widget.isTest);
          }),
        );
      },
    );
  }
}

// ---- AUTH CHECK ----
class AuthChecker extends StatefulWidget {
  final bool isTest;
  const AuthChecker({super.key, this.isTest = false});

  @override
  State<AuthChecker> createState() => _AuthCheckerState();
}

class _AuthCheckerState extends State<AuthChecker> {
  /// Hoisted out of build(): a stream built inline re-registers its
  /// listener on every rebuild.
  Stream<User?>? _authStream;

  /// Cache for the onboarding check's future, keyed by email. Building the
  /// future inline in build() re-ran the Firestore read on every rebuild; the
  /// cache is recomputed only when the signed-in email changes.
  String? _onboardingFutureEmail;
  Future<bool>? _onboardingFuture;

  @override
  void initState() {
    super.initState();
    if (!widget.isTest) {
      unawaited(UpdateChecker.checkForUpdate());
    }
  }


  @override
  void dispose() {
    // The shell is going away (sign-out, or the biometric lock replacing this
    // subtree), so a widget tap must be queued again instead of routed.
    WidgetActionQueue.markReady(false);
    super.dispose();
  }

  /// Publishes "the shell owns the frame" on the next frame.
  ///
  /// Routing a queued widget tap must never happen during build, and readiness
  /// must be false again as soon as this subtree shows the splash, the login
  /// screen or onboarding.
  void _markShellReady(bool ready) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetActionQueue.markReady(ready);
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _authStream ??= FirebaseAuth.instance.authStateChanges(),
      builder: (_, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          _markShellReady(false);
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final user = snapshot.data;
        final isOAuth =
            user?.providerData.any(
              (p) =>
                  p.providerId == 'google.com' || p.providerId == 'apple.com',
            ) ??
            false;

        final onboardingEmail = user?.email;
        if (user != null &&
            onboardingEmail != null &&
            (user.emailVerified || isOAuth)) {
          if (_onboardingFutureEmail != onboardingEmail) {
            _onboardingFutureEmail = onboardingEmail;
            _onboardingFuture = _checkOnboardingStatus(onboardingEmail);
          }
          return FutureBuilder<bool>(
            future: _onboardingFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                _markShellReady(false);
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              final isOnboarded = snapshot.data ?? false;

              if (isOnboarded) {
                _markShellReady(true);
                return const MainShell();
              } else {
                _markShellReady(false);
                return const OnboardingScreen();
              }
            },
          );
        }

        _markShellReady(false);
        return const AnimatedSplashScreen();
      },
    );
  }
}
