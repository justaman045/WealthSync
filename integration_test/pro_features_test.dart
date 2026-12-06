import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Config/app_strings.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Runs on the PRO account (PRO_TEST_EMAIL, configured with
  // subscriptionStatus:'pro' in the Firebase console). Verifies that the
  // home AppBar Pro shortcuts open their real screens — NOT the paywall —
  // i.e. the subscription state genuinely unlocks the features. No data is
  // mutated here (the adaptive tests on this account exercise the add/edit/
  // delete flows).
  testWidgetsWithScreenshots('Pro unlocks real screens (recurring, lent, goals, forecast)', (
    WidgetTester tester,
  ) async {
    await launchAndSignIn(tester, account: TestAccount.pro);

    // These four shortcuts live in the home AppBar's ⋮ menu and each is behind
    // an admin kill-switch. `forecast` is hidden in the live app_config today,
    // which would make the assertions below hang on a missing menu entry —
    // enable them all so the Pro unlock is genuinely verified, whatever the
    // current rollout state is.
    for (final flag in const ['recurring', 'lent_money', 'goals', 'forecast']) {
      await enableFeatureForTest(tester, flag);
    }

    expect(
      await tapHomeOverflowItem(tester, Icons.event_repeat),
      isTrue,
      reason: 'the Recurring Payments shortcut must be present',
    );
    await waitFor(tester, find.text(AppStrings.subscriptions));
    expect(find.text(AppStrings.subscriptions), findsWidgets);
    await popScreen(tester);
    await waitForHome(tester);

    expect(
      await tapHomeOverflowItem(tester, Icons.handshake_outlined),
      isTrue,
      reason: 'the Lent Money shortcut must be present',
    );
    await waitFor(tester, find.text(AppStrings.lentMoneyTracker));
    expect(find.text(AppStrings.lentMoneyTracker), findsWidgets);
    await popScreen(tester);
    await waitForHome(tester);

    expect(
      await tapHomeOverflowItem(tester, Icons.flag_outlined),
      isTrue,
      reason: 'the Goals shortcut must be present',
    );
    await waitFor(tester, find.text(AppStrings.goals));
    expect(find.text(AppStrings.goals), findsWidgets);
    await popScreen(tester);
    await waitForHome(tester);

    expect(
      await tapHomeOverflowItem(tester, Icons.trending_up),
      isTrue,
      reason: 'the Forecast shortcut must be present',
    );
    await waitFor(tester, find.text('Monthly Forecast'));
    expect(find.text('Monthly Forecast'), findsWidgets);
    await popScreen(tester);
    await waitForHome(tester);
  });
}
