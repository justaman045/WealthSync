import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Components/home_month_summary.dart';
import 'package:money_control/Config/app_strings.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgetsWithScreenshots(
    'E2E: login -> home -> tab tour (analytics, wealth, settings)',
    (WidgetTester tester) async {
      await launchAndSignIn(tester);

      // ── 1. Home ─────────────────────────────────────────────────────────────
      expect(find.text(AppStrings.totalBalance), findsWidgets);
      expect(find.text('Recent Transactions'), findsWidgets);
      expect(find.textContaining('Welcome'), findsWidgets);

      // The monthly summary strip (money in / out / left over) is behind the
      // `home_month_summary` kill-switch, which an admin has hidden in the live
      // app_config. Enable it so the strip is actually exercised.
      await enableFeatureForTest(tester, 'home_month_summary');
      expect(
        find.byType(HomeMonthSummaryCard),
        findsOneWidget,
        reason: 'the home month summary strip must render when enabled',
      );

      // ── 2. Analytics tab ────────────────────────────────────────────────────
      await tapNavTab(
        tester,
        Icons.pie_chart_outline_rounded,
        'Financial Summary',
      );
      expect(find.text('Net Balance'), findsWidgets);

      // ── 3. Wealth tab ───────────────────────────────────────────────────────
      await tapNavTab(tester, Icons.monetization_on_outlined, 'Wealth Builder');
      expect(find.text('Wealth Builder'), findsWidgets);

      // ── 4. Settings tab ─────────────────────────────────────────────────────
      await tapNavTab(tester, Icons.tune_rounded, 'Settings');
      expect(find.text('General'), findsWidgets);
      expect(find.text(AppStrings.signOut), findsWidgets);

      // ── 5. Back to the home tab ─────────────────────────────────────────────
      await tapNavTab(tester, Icons.grid_view_rounded, AppStrings.totalBalance);
      expect(find.text(AppStrings.totalBalance), findsWidgets);
    },
  );
}
