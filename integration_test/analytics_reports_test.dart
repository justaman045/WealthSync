import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Config/app_strings.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgetsWithScreenshots('Analytics and Reports full flow', (
    WidgetTester tester,
  ) async {
    await launchAndSignIn(tester);

    // Seed one expense + one income so the trend chart and pie chart render
    // (both are data-dependent and hidden when the period has no transactions).
    final expenseName = uniqueName('Ana');
    final incomeName = uniqueName('Ana');
    await createTransaction(
      tester,
      receive: false,
      name: expenseName,
      amount: '500',
    );
    await createTransaction(
      tester,
      receive: true,
      name: incomeName,
      amount: '1200',
    );

    // The write is not instant: the CI link once delivered two consecutive
    // writes 105 seconds apart. Navigating to Analytics before both rows have
    // arrived means the screen renders from a partial snapshot — the pie chart
    // stays hidden because the expense is missing. Wait for the data first.
    await waitForTransactionsVisible(tester, [expenseName, incomeName]);

    // ── 1. Analytics & Reports tab ──────────────────────────────────────────
    await tapNavTab(
      tester,
      Icons.pie_chart_outline_rounded,
      'Financial Summary',
    );
    expect(find.text('Analytics & Reports'), findsWidgets);

    // Financial summary card (Income / Expenses / Net Balance).
    expect(find.text('Income'), findsWidgets);
    expect(find.text('Expenses'), findsWidgets);
    expect(find.text('Net Balance'), findsWidgets);

    // 'This Month' is the default period selector.
    expect(find.text('This Month'), findsWidgets);

    // Scroll through the deeper report sections. The trend card is titled
    // 'Monthly Trend' once two months of data exist, 'Current Period' when only
    // the current month has transactions — accept either.
    final trendTitle = find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data == AppStrings.monthlyTrend ||
              w.data == AppStrings.currentPeriod),
    );
    await waitFor(tester, trendTitle);
    expect(trendTitle, findsWidgets);
    await scrollUntilVisible(tester, trendTitle);

    await waitFor(tester, find.text(AppStrings.expenseBreakdown));
    expect(find.text(AppStrings.expenseBreakdown), findsWidgets);
    await scrollUntilVisible(tester, find.text(AppStrings.expenseBreakdown));

    // ── 2. Back to the home tab ─────────────────────────────────────────────
    await tapNavTab(tester, Icons.grid_view_rounded, AppStrings.totalBalance);
    expect(find.text(AppStrings.totalBalance), findsWidgets);
  });
}
