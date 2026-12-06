import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:money_control/main.dart';
import 'package:money_control/Screens/main_shell.dart';
import 'package:money_control/Screens/onboarding_screen.dart';
import 'package:money_control/Screens/splashscreen.dart';

import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Services/google_auth_service.dart';
import 'package:money_control/Services/onboarding_status.dart';
import 'package:money_control/Utils/auth_error_messages.dart';
import 'package:money_control/Services/referral_service.dart';
import 'package:money_control/Services/sms_service.dart';
import 'package:money_control/Services/recurring_service.dart';
import 'package:money_control/Services/cache_service.dart';
import 'package:money_control/Services/offline_queue.dart';
import 'package:money_control/Services/income_settings.dart';
import 'package:money_control/Services/savings_settings.dart';
import 'package:money_control/Services/emergency_fund_settings.dart';
import 'package:money_control/Services/emergency_fund_service.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Controllers/profile_controller.dart';
import 'package:money_control/Controllers/analytics_controller.dart';
import 'package:money_control/Controllers/budget_controller.dart';
import 'package:money_control/Controllers/goals_controller.dart';
import 'package:money_control/Controllers/loan_controller.dart';
import 'package:money_control/Controllers/challenges_controller.dart';
import 'package:money_control/Controllers/lent_money_controller.dart';
import 'package:money_control/Controllers/recurring_payment_controller.dart';
import 'package:money_control/Controllers/audit_controller.dart';
import 'package:money_control/Controllers/subscription_controller.dart';
import 'package:money_control/Services/app_analytics.dart';
import 'package:money_control/Services/full_backup_service.dart';
import 'package:money_control/Services/local_backup_service.dart';
import 'package:money_control/Services/user_service.dart';
import 'package:money_control/Services/widget_action_queue.dart';

class AuthController extends GetxController {
  static AuthController get to => Get.find();

  /// True while an email signup is completing its authenticated setup work.
  ///
  /// `createUserWithEmailAndPassword` signs the new account in immediately,
  /// which fires the auth-state stream. `main.dart`'s `_handleAuthChange` sees
  /// an unverified account and signs it straight back out — while the signup
  /// screen is still calling `updateDisplayName`, `sendEmailVerification` and
  /// the `users/{email}` Firestore write on that now-dead session. The signup
  /// flow sets this flag so the app's teardown does not race it, then clears
  /// it and performs its own `signOut()` once the setup work is done.
  static bool signupInProgress = false;

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  var isLoading = false.obs;
  var errorMessage = ''.obs;

  Future<void> loginWithEmail(String email, String password) async {
    if (isLoading.value) return;
    final trimmedEmail = email.trim();
    final trimmedPassword = password.trim();
    // The native Firebase Auth bridge throws a raw `IllegalArgumentException:
    // Given String is empty or null` for a blank email/password — NOT a
    // `FirebaseAuthException`. Without this guard that exception falls through
    // to the generic catch below, which assumes the credentials were accepted,
    // signs the (never-authenticated) user back out, and reports the misleading
    // "Could not finish setting up your account". Validate up front instead.
    if (trimmedEmail.isEmpty || trimmedPassword.isEmpty) {
      errorMessage.value = 'Please enter your email and password.';
      ErrorHandler.showError(errorMessage.value);
      return;
    }
    isLoading.value = true;
    errorMessage.value = '';

    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: trimmedEmail,
        password: trimmedPassword,
      );

      final user = credential.user;
      if (user == null) throw Exception('User not found');

      if (!user.emailVerified) {
        await user.sendEmailVerification();
        await _auth.signOut();
        errorMessage.value =
            'Please verify your email. A verification link has been sent.';
        isLoading.value = false;
        return;
      }

      await _updateUserData(user, 'email');
      AppAnalytics.log(AnalyticsEvent.loginCompleted, {'method': 'email'});

      await routeAfterSignIn(user);
    } on FirebaseAuthException catch (e) {
      errorMessage.value = _getFriendlyErrorMessage(e);
    } catch (e) {
      // Credentials were accepted, so the user IS signed in — but the profile
      // write or referral-code bootstrap failed. Leaving them here is the worst
      // outcome: the auth stream has already moved the app forward while this
      // screen shows "unexpected error", and the user is stuck signed in with no
      // way to retry. Sign them back out so the state is consistent and they
      // can just try again.
      debugPrint('Post-login setup failed, signing out: $e');
      try {
        await _auth.signOut();
      } catch (signOutError) {
        debugPrint('Sign out after failed login: $signOutError');
      }
      errorMessage.value =
          'Could not finish setting up your account. Please try again.';
      ErrorHandler.showError(errorMessage.value);
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loginWithGoogle() async {
    if (isLoading.value) return;
    isLoading.value = true;
    errorMessage.value = '';

    try {
      // Always asks which account to use — see GoogleAuthService for why the
      // explicit signOut() first is required on both platforms.
      final AuthCredential? credential =
          await GoogleAuthService.instance.obtainCredential();
      if (credential == null) {
        // User cancelled the picker
        isLoading.value = false;
        return;
      }

      final UserCredential userCredential =
          await _auth.signInWithCredential(credential);
      final user = userCredential.user;

      if (user != null) {
        await _updateUserData(user, 'google');
        AppAnalytics.log(AnalyticsEvent.loginCompleted, {'method': 'google'});
        await routeAfterSignIn(user);
      }
    } on FirebaseAuthException catch (e) {
      errorMessage.value = _getFriendlyErrorMessage(e);
      ErrorHandler.showError(errorMessage.value);
    } catch (e) {
      debugPrint("Google Sign In Error: $e");
      errorMessage.value = 'Google Sign-In failed. Please try again.';
      ErrorHandler.showError(errorMessage.value);
    } finally {
      isLoading.value = false;
    }
  }

  /// The one post-sign-in destination, shared by email login, Google login and
  /// Google sign-up.
  ///
  /// Both login paths used to hardcode `MainShell`, so a brand-new account
  /// skipped setup and then met it on the next cold start — the root widget
  /// decides from this same check. Sign-up hardcoded `OnboardingScreen`, which
  /// pushed existing users through setup again; onboarding merge-writes
  /// `monthly_budget` (defaulting it to 0) and `currency`, so that was data
  /// damage, not just a detour.
  Future<void> routeAfterSignIn(User user) async {
    final email = user.email;
    final needsOnboarding =
        email == null || !await OnboardingStatus.isOnboardedFor(email);
    Get.offAll(
      () => postAuthDestination(needsOnboarding: needsOnboarding) ==
              PostAuthDestination.onboarding
          ? const OnboardingScreen()
          : const MainShell(),
    );
  }

  Future<void> _updateUserData(User user, String provider) async {
    await _firestore.collection('users').doc(user.email).set({
      'email': user.email,
      'provider': provider,
      'lastLogin': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await ReferralService.ensureReferralCode();
  }

  Future<void> logout() async {
    try {
      await _auth.signOut();
    } catch (e) {
      // Tearing down user-scoped state while the session is still live would
      // delete the controllers the *current* session is still using and leave
      // the app on an authenticated screen with nothing behind it. Abort
      // instead and report it.
      debugPrint('Firebase signOut error: $e');
      final message = 'Sign out failed. Please try again.';
      errorMessage.value = message;
      ErrorHandler.showError(message);
      isLoading.value = false;
      return;
    }
    // Best-effort: the Firebase session is already gone and
    // GoogleAuthService.signOut() logs instead of throwing, so a device
    // without Play Services can never block logout.
    await GoogleAuthService.instance.signOut();
    // Awaited: disposeUserScopedState() ends in `LocalCacheService.clearAll()`,
    // and an unawaited clear can land AFTER a fast re-login had already written
    // the new account's cache, silently wiping it. main.dart's auth-stream
    // teardown awaits it for the same reason — both paths must agree.
    await disposeUserScopedState();
    // Reset to the dark-first default so the next user does not inherit the
    // previous user's preference; resubscribe() also cancels their listener.
    if (Get.isRegistered<ThemeController>()) {
      final theme = Get.find<ThemeController>();
      theme.resubscribe();
      theme.currentTheme.value = ThemeMode.dark;
      Get.changeThemeMode(ThemeMode.dark);
    }
    // Re-arm the auth listener so the next login triggers a fresh
    // subscription status check (cancels the old user's Firestore listener).
    if (Get.isRegistered<SubscriptionController>()) {
      SubscriptionController.to.checkSubscriptionStatus();
    }
    Get.offAll(() => const AnimatedSplashScreen());
  }

  /// Finishes a deletion that was interrupted after every data collection was
  /// gone but before the profile/auth user were removed (see
  /// `UserService.deleteAccount`). Returns true when the account was deleted.
  ///
  /// Every failure is swallowed: this runs on the sign-in path, and a marker
  /// that cannot be read (an older rules deploy, an offline device) must never
  /// block a normal login. The marker keeps the retry alive for the next launch.
  Future<bool> resumeInterruptedDeletion() async {
    final email = _auth.currentUser?.email;
    if (email == null) return false;
    final bool resumed;
    try {
      resumed = await UserService().resumeInterruptedDeletion();
    } catch (e, s) {
      AppAnalytics.recordError(e, s, reason: 'resume_interrupted_deletion');
      debugPrint('resumeInterruptedDeletion failed: $e');
      return false;
    }
    if (!resumed) return false;
    AppAnalytics.log(AnalyticsEvent.accountDeletionResumed);
    // The account is gone, so the device copies of its data must go with it —
    // otherwise "delete my account" leaves a full backup in the app sandbox.
    await LocalBackupService.clearUserBackup(email);
    await FullBackupService.clearLocalSnapshot(email);
    // `user.delete()` already cleared currentUser; this only clears a residual
    // session. The auth stream then runs the single teardown list.
    try {
      await _auth.signOut();
    } catch (e) {
      debugPrint('Sign-out after resuming deletion failed: $e');
    }
    return true;
  }

  /// Deletes all user-scoped controllers and clears user-scoped caches so a
  /// later login can never reuse the previous account's in-memory state.
  ///
  /// Shared by the explicit sign-out path here AND by `main.dart`'s
  /// `_handleAuthChange` teardown. The two lists used to be maintained by
  /// hand and had already drifted: only this one included `AuditController`,
  /// so a sign-out triggered by the auth stream leaked the previous account's
  /// audit state into the next session. One list, one owner.
  static Future<void> disposeUserScopedState() async {
    // The emergency-fund service is user-scoped too: it watches the
    // TransactionController, migrates the legacy bank-seeded goal and reads
    // the account's income settings. It was registered `permanent: true` and
    // never deleted, so after the first sign-out its workers stayed bound to
    // the DELETED TransactionController (the eligibility prompt never fired
    // again), its legacy-seed migration never ran for the next account (the
    // seed was counted twice in Net worth) and it kept the previous
    // account's emergency-fund setting.
    //
    // Deleted FIRST: it depends on the controllers deleted below.
    if (Get.isRegistered<EmergencyFundService>()) {
      Get.delete<EmergencyFundService>(force: true);
    }
    if (Get.isRegistered<TransactionController>()) {
      Get.delete<TransactionController>(force: true);
    }
    if (Get.isRegistered<ProfileController>()) {
      Get.delete<ProfileController>(force: true);
    }
    if (Get.isRegistered<AnalyticsController>()) {
      Get.delete<AnalyticsController>(force: true);
    }
    if (Get.isRegistered<BudgetController>()) {
      Get.delete<BudgetController>(force: true);
    }
    if (Get.isRegistered<GoalsController>()) {
      Get.delete<GoalsController>(force: true);
    }
    if (Get.isRegistered<LoanController>()) {
      Get.delete<LoanController>(force: true);
    }
    if (Get.isRegistered<ChallengesController>()) {
      Get.delete<ChallengesController>(force: true);
    }
    if (Get.isRegistered<LentMoneyController>()) {
      Get.delete<LentMoneyController>(force: true);
    }
    if (Get.isRegistered<RecurringPaymentController>()) {
      Get.delete<RecurringPaymentController>(force: true);
    }
    if (Get.isRegistered<AuditController>()) {
      Get.delete<AuditController>(force: true);
    }
    await SmsService.resetCache();
    RecurringService.resetCache();
    // Clear LocalBackupService scheduling state for the signing-out account so
    // a trailing timer or in-flight backup cannot fire against the previous
    // account's data.
    final email = FirebaseAuth.instance.currentUser?.email;
    if (email != null) {
      LocalBackupService.resetScheduling(email);
    }
    // Device-global financial preferences (static Rx + prefs) that a shared
    // device must not carry into the next account.
    await IncomeSettings.reset();
    await SavingsSettings.reset();
    // The emergency-fund opt-out is device-global too (the key holds no
    // email), so the next account inherited the previous one's "off" and the
    // feature was silently disabled for them.
    await EmergencyFundSettings.reset();
    // The offline queue is device-global (not user-scoped). Left intact, the
    // next account's `syncPendingTransactions()` would replay the previous
    // account's queued writes into the new account (wrong `senderId`/owner).
    // Clear it on every teardown; a write that never reached the server
    // (device offline) is implicitly abandoned when the user signs out.
    await OfflineQueueService.clearPending();
    // A widget tap queued while the previous account was still signed in must
    // not fire for the next one (it would open the add-transaction screen for
    // a user who never tapped it).
    WidgetActionQueue.reset();
    // Awaited: an unawaited clear could land AFTER a fast re-login had already
    // written the new account's cache, silently wiping it.
    await LocalCacheService.clearAll();
    // Crashlytics user id is device-persistent: left set, the next account's
    // crashes are attributed to the previous user. Cleared here (the single
    // teardown list) rather than in a second hand-maintained path.
    AppAnalytics.setUserId(null);
  }

  String _getFriendlyErrorMessage(FirebaseAuthException e) =>
      friendlyAuthError(e);
}
