import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:money_control/Platform/iap_platform.dart';
import 'package:money_control/Services/iap_service.dart';
import 'package:money_control/main.dart';
import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Services/app_analytics.dart';

enum SubscriptionStatus { free, pending, pro }

class SubscriptionController extends GetxController {
  static SubscriptionController get to => Get.find();

  /// The auth instance the controller reads.
  ///
  /// A getter, not a field: `FirebaseAuth.instance` throws "No Firebase App
  /// '[DEFAULT]' has been created" in any environment without one, and the
  /// eager field initializer made the controller impossible to construct
  /// outside a live app (which also made its error paths untestable).
  FirebaseAuth get _auth => FirebaseAuth.instance;

  /// The Firestore instance the controller reads. A getter for the same
  /// reason as [_auth].
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  /// Test seam: reads the pending upgrade request of an account.
  ///
  /// `null` = read it from Firestore. Set it to drive [approveUpgrade]
  /// without a live backend.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String email)?
      readUpgradeRequestOverride;

  /// Test seam: writes the entitlement fields of an account.
  ///
  /// `null` = write them to Firestore. Set it to observe what [approveUpgrade]
  /// would have written.
  @visibleForTesting
  static Future<void> Function(String email, Map<String, dynamic> fields)?
      writeUpgradeOverride;

  /// Clears every test seam. Called by the tests' tear-down.
  @visibleForTesting
  static void resetForTest() {
    readUpgradeRequestOverride = null;
    writeUpgradeOverride = null;
  }

  String? get _userEmail => _auth.currentUser?.email;

  StreamSubscription? _statusSub;
  StreamSubscription? _authSub;

  Rx<SubscriptionStatus> subscriptionStatus = SubscriptionStatus.free.obs;
  RxBool isAdmin = false.obs;
  Rx<DateTime?> expiryDate = Rx<DateTime?>(null);
  Rx<DateTime?> trialEndDate = Rx<DateTime?>(null);
  RxBool trialUsed = false.obs;
  RxString planType = ''.obs;

  bool get isTrial {
    final end = trialEndDate.value;
    if (end == null) return false;
    return subscriptionStatus.value == SubscriptionStatus.free &&
        DateTime.now().isBefore(end);
  }

  bool get trialActive {
    final end = trialEndDate.value;
    return end != null && DateTime.now().isBefore(end);
  }

  int get daysLeftInTrial {
    final end = trialEndDate.value;
    if (end == null) return 0;
    return end.difference(DateTime.now()).inDays.clamp(0, 30);
  }

  bool get isPro =>
      subscriptionStatus.value == SubscriptionStatus.pro || isTrial;
  bool get isPending => subscriptionStatus.value == SubscriptionStatus.pending;

  @override
  void onInit() {
    super.onInit();
    // Re-bind to the currently signed-in user on every auth change (sign-out +
    // sign-in as a different account on the same device). checkSubscriptionStatus
    // cancels the old doc subscription before opening the new one, so a stale
    // session can never keep streaming another account's subscription doc.
    _authSub = _auth.authStateChanges().listen((user) {
      checkSubscriptionStatus();
    });
    if (_auth.currentUser != null) {
      checkSubscriptionStatus();
    }
  }

  @override
  void onClose() {
    _statusSub?.cancel();
    _authSub?.cancel();
    _webPollTimer?.cancel();
    super.onClose();
  }

  Future<void> _fetchSubscriptionOnce(String email) async {
    try {
      final currentEmail = _auth.currentUser?.email;
      if (currentEmail == null || currentEmail != email) {
        resetForSignOut();
        return;
      }
      final snapshot = await _firestore.collection('users').doc(email).get();
      _onSubscriptionSnapshot(snapshot, email);
    } catch (e) {
      debugPrint('SubscriptionController get error: $e');
    }
  }

  Timer? _webPollTimer;

  void checkSubscriptionStatus() {
    try {
      _statusSub?.cancel();
    } catch (_) {}
    _statusSub = null;
    _webPollTimer?.cancel();
    _webPollTimer = null;
    final user = _auth.currentUser;
    final email = _userEmail;
    if (user != null && email != null) {
      if (kIsWeb) {
        _fetchSubscriptionOnce(email);
        _webPollTimer = Timer.periodic(const Duration(seconds: 60), (_) {
          _fetchSubscriptionOnce(email);
        });
      } else {
        _statusSub = _firestore
            .collection('users')
            .doc(email)
            .snapshots()
            .listen(
              (snapshot) {
                _onSubscriptionSnapshot(snapshot, email);
              },
              onError: (e, stackTrace) {
                handleSubscriptionStreamError(e, stackTrace);
              },
            );
      }
    } else {
      resetForSignOut();
    }
  }

  /// Handles a failure of the subscription stream.
  ///
  /// On a transient failure the controller drops the subscription state
  /// rather than keeping a stale Pro grant: the stream is the only thing that
  /// keeps `isPro` true, and a user whose account was downgraded (or whose
  /// session expired) must not keep the Pro features while the stream is
  /// broken.
  ///
  /// Separate from the listener so the behaviour can be pinned by a test.
  void handleSubscriptionStreamError(Object error, [StackTrace? stackTrace]) {
    debugPrint('SubscriptionController stream error: $error');
    try {
      resetForSignOut();
      AppAnalytics.recordError(error, stackTrace,
          reason: 'subscription_stream_error');
    } catch (_) {}
  }

  /// Clears every subscription field the UI gates on.
  ///
  /// Resetting only `subscriptionStatus`/`expiryDate` left `trialEndDate` from
  /// the previous account in place — and since `isPro` is
  /// `status == pro || isTrial`, and `isTrial` only asks whether
  /// `trialEndDate` is in the future, the *next* person to sign in on a shared
  /// device would inherit that account's live trial and see Pro features.
  void resetForSignOut() {
    subscriptionStatus.value = SubscriptionStatus.free;
    isAdmin.value = false;
    expiryDate.value = null;
    trialEndDate.value = null;
    trialUsed.value = false;
    planType.value = '';
  }

  void _onSubscriptionSnapshot(DocumentSnapshot snapshot, String email) {
    try {
      final currentEmail = _auth.currentUser?.email;
      if (currentEmail == null || currentEmail != email) {
        debugPrint('SubscriptionController: ignoring snapshot for different account ($email vs $currentEmail)');
        return;
      }
      if (snapshot.exists) {
        final data = snapshot.data() as Map<String, dynamic>?;
        if (data != null) {
          SubscriptionStatus newStatus = SubscriptionStatus.free;

          final adminFlag = data['isAdmin'] == true;
          isAdmin.value = adminFlag;

          if (adminFlag) {
            newStatus = SubscriptionStatus.pro;
          } else if (data.containsKey('subscriptionStatus')) {
            newStatus = _parseStatus(
              (data['subscriptionStatus'] as String?) ?? '',
            );
          }
          // NOTE: a bare `isPro: true` is deliberately NOT honored here. The
          // field is cosmetic/legacy (written alongside subscriptionStatus by
          // approveUpgrade / Google Play activation); trusting it alone would
          // let any user self-grant Pro by writing the flag directly (rules
          // gate subscriptionStatus, but not isPro).

          if (data.containsKey('planType')) {
            planType.value = data['planType'] as String? ?? '';
          }

          var referralProActive = false;
          if (!adminFlag && newStatus == SubscriptionStatus.pro) {
            final purchaseToken = data['purchaseToken'];
            if (purchaseToken != null && purchaseToken.toString().isNotEmpty) {
              try {
                AppAnalytics.recordError(
                  Exception('suspicious_pro_grant'),
                  StackTrace.current,
                  reason: 'suspicious_pro_grant',
                  context: {'hasPurchaseToken': true},
                );
              } catch (_) {}
            }
            if (data.containsKey('expiryDate')) {
              final expiry = (data['expiryDate'] as Timestamp?)?.toDate();
              if (expiry != null) {
                expiryDate.value = expiry;
                if (DateTime.now().isAfter(expiry)) {
                  newStatus = SubscriptionStatus.free;
                  expiryDate.value = null;
                  _expireSubscription(email);
                }
              }
            } else {
              // A 'pro' status with no expiryDate is a time-boxed grant: honor
              // the trialEndDate window instead of granting permanent Pro.
              // Referral rewards are delivered as a trialEndDate grant on the
              // referrer's own doc (see ReferralService._drainClaims), which
              // lands in the `isTrial` path below rather than here; this branch
              // stays as defensive handling for legacy/admin docs.
              expiryDate.value = null;
              final trialEnd = (data['trialEndDate'] as Timestamp?)?.toDate();
              if (trialEnd == null || DateTime.now().isAfter(trialEnd)) {
                newStatus = SubscriptionStatus.free;
              } else {
                trialEndDate.value = trialEnd;
                trialUsed.value = true;
                referralProActive = true;
              }
            }
          } else if (!adminFlag) {
            expiryDate.value = null;
          }

          if (!adminFlag && newStatus == SubscriptionStatus.free) {
            _handleTrialLogic(data, email);
          } else if (!referralProActive) {
            trialEndDate.value = null;
          }

          _persistStatus(newStatus, email);
          subscriptionStatus.value = newStatus;
        }
      } else {
        subscriptionStatus.value = SubscriptionStatus.free;
        isAdmin.value = false;
        expiryDate.value = null;
        trialEndDate.value = null;
        trialUsed.value = false;
        planType.value = '';
      }
    } catch (e) {
      debugPrint('SubscriptionController listener error: $e');
    }
  }

  void _handleTrialLogic(Map<String, dynamic> data, String email) {
    // Trial is opt-in only — see startTrial(). Never auto-granted on login:
    // the free trial must be explicitly started from the subscription screen,
    // so a brand-new account stays Free until the user taps "Start Free Trial".
    trialUsed.value = data.containsKey('trialEndDate');
    final end = (data['trialEndDate'] as Timestamp?)?.toDate();
    trialEndDate.value = (end != null && DateTime.now().isBefore(end))
        ? end
        : null;
  }

  /// Starts the opt-in free trial (7 days). Only callable from the trial CTA on
  /// the subscription screen; login never grants Pro on its own. The owner-write
  /// of `trialEndDate` is rule-compliant (validTrialCap caps it at 45 days).
  Future<void> startTrial() async {
    final email = _userEmail;
    if (email == null || isPro) return;
    try {
      final trialEnd = DateTime.now().add(const Duration(days: 7));
      await _firestore
          .collection('users')
          .doc(email)
          .set({
            'trialEndDate': Timestamp.fromDate(trialEnd),
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 30));
      trialEndDate.value = trialEnd;
      trialUsed.value = true;
    } catch (e) {
      debugPrint('startTrial error: $e');
      ErrorHandler.showError("Failed to start trial. Please try again.");
    }
  }

  Future<void> _persistStatus(
    SubscriptionStatus newStatus,
    String email,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final prefKey = 'last_sub_status_$email';
    final lastStatusStr = prefs.getString(prefKey);
    final lastStatus = lastStatusStr != null
        ? _parseStatus(lastStatusStr)
        : SubscriptionStatus.free;

    if (newStatus != lastStatus) {
      if (lastStatusStr != null || newStatus != SubscriptionStatus.free) {
        _handleStatusChange(lastStatus, newStatus);
      }
      await prefs.setString(prefKey, newStatus.name);
    }
  }

  Future<void> _expireSubscription(String email) async {
    await _firestore.collection('users').doc(email).set({
      'subscriptionStatus': 'free',
      'isPro': false,
      'expiredAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    NotificationService.showNotification(
      title: "Subscription Expired",
      body: "Your Pro plan has expired. Renew now to restore access.",
      payload: 'subscription',
    );
  }

  void _handleStatusChange(
    SubscriptionStatus oldStatus,
    SubscriptionStatus newStatus,
  ) {
    if (oldStatus == SubscriptionStatus.pending &&
        newStatus == SubscriptionStatus.pro) {
      NotificationService.showNotification(
        title: "Upgrade Approved! 🎉",
        body: "Congratulations! You are now a Pro member.",
        payload: 'subscription',
      );
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text(
            "Upgrade Approved! 🎉\nCongratulations! You are now a Pro member.",
          ),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5),
        ),
      );
    } else if (oldStatus == SubscriptionStatus.pending &&
        newStatus == SubscriptionStatus.free) {
      NotificationService.showNotification(
        title: "Request Rejected",
        body: "Your upgrade request was rejected. Contact support for help.",
        payload: 'subscription',
      );
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text("Your upgrade request was rejected."),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5),
        ),
      );
    } else if (newStatus == SubscriptionStatus.pro) {
      NotificationService.showNotification(
        title: "You are now Pro! 💎",
        body: "Your subscription status has been updated to Pro.",
        payload: 'subscription',
      );
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text("You are now Pro! 💎"),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 4),
        ),
      );
    } else if (oldStatus == SubscriptionStatus.pro &&
        newStatus == SubscriptionStatus.free) {
      NotificationService.showNotification(
        title: "Subscription Ended ⚠️",
        body: "Your Pro subscription has ended. You are now on the Free plan.",
        payload: 'subscription',
      );
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        const SnackBar(
          content: Text("Subscription Ended ⚠️\nYou are now on the Free plan."),
          backgroundColor: AppColors.warning,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 5),
        ),
      );
    }
  }

  SubscriptionStatus _parseStatus(String status) {
    switch (status) {
      case 'pro':
        return SubscriptionStatus.pro;
      case 'pending':
        return SubscriptionStatus.pending;
      default:
        return SubscriptionStatus.free;
    }
  }

  /// User requests an upgrade (sets status to pending)
  Future<void> requestUpgrade(String transactionId, String plan) async {
    final email = _userEmail;
    if (email == null) return;
    try {
      // Client-side rate limit: block requests within 60 seconds of previous
      final doc = await _firestore
          .collection('users')
          .doc(email)
          .get()
          .timeout(const Duration(seconds: 30));
      if (doc.exists) {
        final lastReq = doc.data()?['lastUpgradeRequest'] as Timestamp?;
        if (lastReq != null) {
          final secondsSince = DateTime.now()
              .difference(lastReq.toDate())
              .inSeconds;
          if (secondsSince < 60) {
            ErrorHandler.showInfo(
              'Please wait a moment before trying again.',
              title: 'Too Many Requests',
            );
            return;
          }
        }
      }

      await _firestore
          .collection('users')
          .doc(email)
          .set({
            'subscriptionStatus': 'pending',
            'lastUpgradeRequest': FieldValue.serverTimestamp(),
            'transactionId': transactionId,
            'requestedPlan': plan,
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      debugPrint('requestUpgrade error: $e');
      ErrorHandler.showError("Failed to request upgrade. Please try again.");
    }
  }

  /// The expiry date of an approved upgrade.
  ///
  /// Calendar arithmetic with clamping: a monthly upgrade approved on the
  /// 31st expires on the LAST day of the following month (Jan 31 → Feb 29),
  /// not on March 2 — which is what a naive `now.month + 1` overflows to.
  /// A yearly upgrade adds twelve months the same way.
  ///
  /// Pure on purpose: it is the part that is easy to get subtly wrong, and it
  /// can be pinned by a test instead of by reading the timestamp that
  /// [approveUpgrade] happened to write.
  static DateTime upgradeExpiry(DateTime now, String plan) {
    final int targetMonth = now.month + (plan == 'Yearly' ? 12 : 1);
    final int targetYear = now.year + (targetMonth - 1) ~/ 12;
    final int clampedMonth = ((targetMonth - 1) % 12) + 1;
    final lastDayOfMonth = DateTime(targetYear, clampedMonth + 1, 0).day;
    final int clampedDay = now.day.clamp(1, lastDayOfMonth);
    return DateTime(targetYear, clampedMonth, clampedDay);
  }

  /// Admin approves an upgrade
  Future<void> approveUpgrade(String email) async {
    try {
      final data = await _readUpgradeRequest(email);
      final plan = (data?['requestedPlan'] as String?) ?? 'Monthly';

      final DateTime now = DateTime.now();
      final DateTime expiry = upgradeExpiry(now, plan);

      await _writeUpgrade(email, {
        'subscriptionStatus': 'pro',
        'isPro': true,
        'proSince': FieldValue.serverTimestamp(),
        'planType': plan,
        'expiryDate': Timestamp.fromDate(expiry),
      });
    } catch (e) {
      debugPrint('approveUpgrade error: $e');
      ErrorHandler.showError("Failed to approve upgrade. Please try again.");
    }
  }

  /// The pending upgrade request of [email], or null when there is none.
  Future<Map<String, dynamic>?> _readUpgradeRequest(String email) async {
    final override = readUpgradeRequestOverride;
    if (override != null) return override(email);
    final doc = await _firestore.collection('users').doc(email).get();
    return doc.data();
  }

  /// Writes the entitlement fields of [email].
  Future<void> _writeUpgrade(
    String email,
    Map<String, dynamic> fields,
  ) async {
    final override = writeUpgradeOverride;
    if (override != null) {
      await override(email, fields);
      return;
    }
    await _firestore
        .collection('users')
        .doc(email)
        .set(fields, SetOptions(merge: true));
  }

  /// Admin rejects an upgrade
  Future<void> rejectUpgrade(String email) async {
    try {
      await _firestore.collection('users').doc(email).set({
        'subscriptionStatus': 'free',
        'isPro': false,
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('rejectUpgrade error: $e');
      ErrorHandler.showError("Failed to reject upgrade. Please try again.");
    }
  }

  /// User cancels their own subscription (or ends their free trial).
  ///
  /// Returns `true` when the server accepted the write. The caller must not
  /// show a "cancelled" confirmation on `false` — the failure path already
  /// reports the error, and a success snackbar over a denied write is a lie.
  Future<bool> cancelSubscription() async {
    final email = _userEmail;
    if (email == null) return false;
    try {
      // An ALREADY-EXPIRED trial marker, so the local and server views agree
      // that no trial is running.
      //
      // The marker must move EARLIER (the rules' `isTrialShrink` allows only
      // that, or an already-past stamp on a profile that never had a trial).
      // "now - 10 min" is the right value for a live trial, but a trial that
      // expired while the app was closed is OLDER than that — stamping
      // "now - 10 min" over it looks like a trial EXTENSION and the whole
      // cancel write was denied, so cancelling an expired trial (or a
      // subscription on a profile with a stale trial marker) silently failed.
      // Read the stored marker and write the earlier of the two.
      final stored = await _storedTrialEndDate(email);
      final candidate = DateTime.now().subtract(const Duration(minutes: 10));
      final stamp = (stored != null && stored.isBefore(candidate))
          ? stored
          : candidate;

      await _firestore.collection('users').doc(email).set({
        'subscriptionStatus': 'free',
        'isPro': false,
        'cancelledAt': FieldValue.serverTimestamp(),
        'expiryDate': FieldValue.delete(),
        'planType': FieldValue.delete(),
        'trialEndDate': Timestamp.fromDate(stamp),
      }, SetOptions(merge: true));

      // Only clear the local view once the server has accepted the write.
      trialEndDate.value = null;
      return true;
    } catch (e) {
      debugPrint('cancelSubscription error: $e');
      ErrorHandler.showError(
        "Failed to cancel subscription. Please try again.",
      );
      return false;
    }
  }

  /// The trial marker as the server currently stores it — including an
  /// already-expired one, which [trialEndDate] deliberately hides (it only
  /// holds a trial that is still running).
  Future<DateTime?> _storedTrialEndDate(String email) async {
    try {
      final snapshot = await _firestore.collection('users').doc(email).get();
      final data = snapshot.data();
      if (data == null) return null;
      final stored = data['trialEndDate'];
      return stored is Timestamp ? stored.toDate() : null;
    } catch (e) {
      debugPrint('cancelSubscription: could not read the stored trialEndDate: $e');
      // Fall back to the local value; if that is also unusable the cancel
      // still writes "now - 10 min", which the rules accept for a profile
      // without a trial marker.
      return trialEndDate.value;
    }
  }

  /// Activates Pro after a successful Google Play Billing purchase
  Future<void> activateGooglePlaySubscription(PurchaseDetails purchase) async {
    final email = _userEmail;
    if (email == null) return;

    // Refuse anything that isn't one of our two plans. Previously the only
    // check was `productID == kMonthlyId`, so ANY other id (including an
    // unknown/renamed product or null) silently granted a full Year.
    if (!IapService.isKnownProduct(purchase.productID)) {
      debugPrint(
        'activateGooglePlaySubscription: refusing unknown product '
        '${purchase.productID}',
      );
      return;
    }

    try {
      final isMonthly = purchase.productID == IapService.kMonthlyId;
      final now = DateTime.now();
      final int targetMonth = now.month + (isMonthly ? 1 : 12);
      final int targetYear = now.year + (targetMonth - 1) ~/ 12;
      final int clampedMonth = ((targetMonth - 1) % 12) + 1;
      final lastDayOfMonth = DateTime(targetYear, clampedMonth + 1, 0).day;
      final int clampedDay = now.day.clamp(1, lastDayOfMonth);
      final expiry = DateTime(targetYear, clampedMonth, clampedDay);

      await _firestore.collection('users').doc(email).set({
        'subscriptionStatus': 'pro',
        'isPro': true,
        'planType': isMonthly ? 'Monthly' : 'Yearly',
        'expiryDate': Timestamp.fromDate(expiry),
        'proSince': FieldValue.serverTimestamp(),
        'purchaseToken': purchase.verificationData.serverVerificationData,
        'orderId': purchase.purchaseID,
        'purchaseSource': 'google_play',
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('activateGooglePlaySubscription error: $e');
      ErrorHandler.showError(
        "Failed to activate subscription. Please contact support.",
      );
    }
  }

}
