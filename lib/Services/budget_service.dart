import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:developer';
import 'package:money_control/Services/notification_service.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Utils/num_parse.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The alert a category's spend triggers.
enum BudgetAlertLevel {
  /// Under the warning threshold — nothing to say.
  none,

  /// At least 90% of the budget used.
  warning,

  /// Over the budget.
  exceeded,
}

class BudgetService {
  /// The fraction of the budget at which the warning fires.
  static const double warningThreshold = 0.9;

  /// The alert level for [spent] against [limit].
  ///
  /// Pure on purpose: the thresholds are the whole point of the alert, and
  /// they used to be two inline comparisons buried in the middle of a method
  /// that also read Firestore, read preferences and posted a notification —
  /// so nothing could pin them.
  ///
  /// A limit of zero or less means "no budget", which is never an alert.
  static BudgetAlertLevel alertLevelFor({
    required double spent,
    required double limit,
  }) {
    if (limit <= 0) return BudgetAlertLevel.none;
    if (spent > limit) return BudgetAlertLevel.exceeded;
    if (spent >= limit * warningThreshold) return BudgetAlertLevel.warning;
    return BudgetAlertLevel.none;
  }

  /// The preference key that keeps one alert per user per category per hour.
  static String dedupeKey(String userId, String category) =>
      'budget_notified_${userId}_$category';

  /// How long one alert is suppressed after it fires.
  static const Duration dedupeWindow = Duration(hours: 1);

  /// Check if the new amount added to a category exceeds the user's set budget
  /// Triggers a notification if 100% is exceeded (Critical) or 90% is reached (Warning)
  /// Deduplicates: only notifies once per category per hour to avoid spam.
  static Future<void> checkBudgetExceeded({
    required String userId,
    required String category,
  }) async {
    try {
      // Deduplication: skip if notified within the last hour
      final prefs = await SharedPreferences.getInstance();
      final dedupePrefKey = dedupeKey(userId, category);
      final lastNotified = prefs.getInt(dedupePrefKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - lastNotified < dedupeWindow.inMilliseconds) return;

      // 1. Fetch the user's Budget for this specific category. The budget
      // document id is the category's display name, so it is matched
      // case-insensitively: a category that reached this call with a
      // different casing (an imported bank export writes "food" for the
      // "Food" budget) used to find no budget at all and the overspend was
      // never reported.
      final budgets = FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .collection('budgets');
      final budgetDoc = await _findBudgetDoc(budgets, category);

      if (budgetDoc == null || !budgetDoc.exists) {
        return; // No budget set for this category
      }

      final double budgetLimit = safeToDouble(budgetDoc.data()?['amount']);
      if (budgetLimit <= 0) return; // Budget is 0, ignore
      // The canonical category name is the budget document's id — the same
      // name the transactions were stored under.
      final canonicalCategory = budgetDoc.id;

      // 2. Fetch Total Spend for this category for current month
      final nowDt = DateTime.now();
      final startOfMonth = DateTime(nowDt.year, nowDt.month, 1);
      final endOfMonth = DateTime(
        nowDt.year,
        nowDt.month + 1,
        1,
      ).subtract(const Duration(seconds: 1));

      final txSnap = await FirebaseFirestore.instance
          .collection('users')
          .doc(userId)
          .collection('transactions')
          .where(
            'date',
            isGreaterThanOrEqualTo: Timestamp.fromDate(startOfMonth),
          )
          .where('date', isLessThanOrEqualTo: Timestamp.fromDate(endOfMonth))
          .where('category', isEqualTo: canonicalCategory)
          .get();

      double totalSpent = 0.0;
      for (var doc in txSnap.docs) {
        final amount = safeToDouble(doc.data()['amount']);
        // Only negative amounts are expenses (sign convention: expense = negative, income = positive)
        if (amount < 0) totalSpent += amount.abs();
      }

      final symbol = CurrencyController.to.currencySymbol.value;
      final masked = prefs.getBool('privacy_mode_enabled') ?? false;
      // Privacy mode: never leak amounts into notification bodies.
      final spentStr =
          masked ? '••••' : '$symbol${totalSpent.toStringAsFixed(0)}';
      final limitStr =
          masked ? '••••' : '$symbol${budgetLimit.toStringAsFixed(0)}';

      // The thresholds live in one place ([alertLevelFor]) so the rule the
      // test pins is the rule the app runs — not a second copy of it.
      final level = alertLevelFor(spent: totalSpent, limit: budgetLimit);

      if (level == BudgetAlertLevel.exceeded) {
        const title = "🚨 Budget Exceeded!";
        final body =
            "You've spent $spentStr of your $limitStr $category budget.";

        await NotificationService.showNotification(
          title: title,
          body: body,
          channelId: 'budget_alerts',
          channelName: 'Budget Alerts',
          payload: 'budget',
        );
        await prefs.setInt(dedupePrefKey, now);
      } else if (level == BudgetAlertLevel.warning) {
        const title = "⚠️ Approaching Limit";
        final body =
            "You've used ${(totalSpent / budgetLimit * 100).toStringAsFixed(0)}% of your $category budget.";

        await NotificationService.showNotification(
          title: title,
          body: body,
          channelId: 'budget_alerts',
          channelName: 'Budget Alerts',
          payload: 'budget',
        );
        await prefs.setInt(dedupePrefKey, now);
      }
    } catch (e) {
      log("Error checking budget: $e");
    }
  }

  /// Finds the budget document for [category], matching the document id
  /// case-insensitively.
  ///
  /// The exact id is tried first (the common case: the caller passes the
  /// category's display name). Only when that misses is the (small) budgets
  /// collection listed, so the common path costs a single document read.
  static Future<DocumentSnapshot<Map<String, dynamic>>?> _findBudgetDoc(
    CollectionReference<Map<String, dynamic>> budgets,
    String category,
  ) async {
    final target = category.trim().toLowerCase();
    if (target.isEmpty) return null;
    final exact = await budgets.doc(category).get();
    if (exact.exists) return exact;
    final all = await budgets.get();
    for (final doc in all.docs) {
      if (doc.id.trim().toLowerCase() == target) return doc;
    }
    return null;
  }
}
