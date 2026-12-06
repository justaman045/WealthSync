import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Utils/wealth_math.dart';

/// Guards the Smart Daily Limit classification fix.
///
/// The card splits spending into fixed vs. discretionary to compute the amount
/// left to spend. That split must be the SAME rule for the current-month
/// variable total, today's variable total, and the fixed forecast — otherwise a
/// bill recorded under a name the exact keyword set missed was counted as
/// discretionary while its forecast was still reserved, silently zeroing the
/// daily limit (the "₹0 over 17 days" report).
///
/// `analysis.dart` used to carry a local `fixedCategories` set with exact
/// `contains(cat.toLowerCase())` matching. This test pins the screen to the
/// shared, tested `isFixedExpenseCategory` helper so the two decision points
/// can never drift apart again.
void main() {
  test('analysis.dart uses the shared classifier, not a local exact-match set',
      () {
    final source = File('lib/Screens/analysis.dart').readAsStringSync();

    expect(
      source.contains('fixedCategories'),
      isFalse,
      reason: 'analysis.dart must not reintroduce the local fixedCategories set; '
          'use the shared daily-limit resolver from wealth_math.dart',
    );

    final usages = RegExp(r'resolveDailyLimitRole\(').allMatches(source).length;
    // The per-category bill plan classifies in `bills_math.dart` (the screen
    // hands it the resolution map), and `insights_math.dart` is the single
    // source of truth for all classification. Count all three.
    final billsSource = File('lib/Utils/bills_math.dart').readAsStringSync();
    final insightsSource =
        File('lib/Utils/insights_math.dart').readAsStringSync();
    final billsUsages =
        RegExp(r'resolveDailyLimitRole\(').allMatches(billsSource).length;
    final insightsUsages =
        RegExp(r'resolveDailyLimitRole\(').allMatches(insightsSource).length;
    expect(
      usages + billsUsages + insightsUsages,
      greaterThanOrEqualTo(3),
      reason: 'the current-month variable total, today\'s fixed total, and the '
          'fixed forecast must all classify via resolveDailyLimitRole()',
    );
    expect(
      billsUsages + insightsUsages,
      greaterThanOrEqualTo(1),
      reason: 'per-category bills must classify with the shared resolver',
    );
  });

  test('the shared classifier is exported and behaves', () {
    // Compile-time existence check plus a spot check.
    expect(isFixedExpenseCategory('Bills'), isTrue);
    expect(isFixedExpenseCategory('Coffee'), isFalse);
  });

  test('the "other items" breakdown reuses the same classifier end-to-end', () {
    // The card links to a screen that must classify via the shared helper, so
    // the list it shows always reconciles with the card's "other items" figure.
    final screen = File('lib/Screens/analysis.dart').readAsStringSync();
    expect(screen.contains('AiOtherItemsCard('), isTrue,
        reason: 'the analysis screen must render the "other items" card');

    // The card itself is its own widget (extracted so the `ai_other_items`
    // kill-switch can be tested) — the link to the breakdown screen lives
    // there.
    final card =
        File('lib/Components/analytics/ai_other_items_card.dart').readAsStringSync();
    expect(card.contains('OtherItemsScreen('), isTrue,
        reason: 'the "other items" card must open the breakdown screen');

    final breakdown =
        File('lib/Screens/other_items_screen.dart').readAsStringSync();
    expect(breakdown.contains('splitMonthlyExpenses('), isTrue,
        reason: 'the breakdown screen must use the shared month-split helper');

    final filter = File('lib/Utils/spending_filter.dart').readAsStringSync();
    expect(filter.contains('resolveDailyLimitRole('), isTrue,
        reason: 'the filter helper must classify with resolveDailyLimitRole');
  });
}
