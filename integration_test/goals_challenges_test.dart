import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Config/app_strings.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgetsWithScreenshots(
    'Goals (adaptive Pro) and Savings Challenges full flow',
    (WidgetTester tester) async {
      await launchAndSignIn(tester, account: TestAccount.pro);
      final isPro = await probePro(tester);

      // `goals` and `challenges` are hidden in the live app_config (an admin
      // rollout choice). Enable them for this file so both flows are actually
      // exercised instead of silently skipped when an admin hides a feature.
      await enableFeatureForTest(tester, 'goals');
      await enableFeatureForTest(tester, 'challenges');

      // ── 1. Goals (pro-gated, in the home AppBar's ⋮ menu) ───────────────────
      expect(
        await tapHomeOverflowItem(tester, Icons.flag_outlined),
        isTrue,
        reason: 'the Goals shortcut must be reachable in the home overflow menu',
      );
      await waitFor(
        tester,
        isPro ? find.text(AppStrings.goals) : find.text(AppStrings.monthly),
      );

      if (isPro) {
        await waitFor(tester, find.text(AppStrings.goals));
        expect(find.text(AppStrings.goals), findsWidgets);

        final goalName = uniqueName('Goal');
        await tapUntilMarker(
          tester,
          find.text(AppStrings.newGoal),
          find.widgetWithText(TextField, 'e.g. Emergency Fund, New iPhone'),
        );

        await enterTextInField(
          tester,
          find.widgetWithText(TextField, 'e.g. Emergency Fund, New iPhone'),
          goalName,
        );
        await pumpReal(tester);
        await enterTextInField(tester, find.widgetWithText(TextField, '0.00'), '10000');
        await pumpReal(tester);

        FocusManager.instance.primaryFocus?.unfocus();
        await pumpAndSettleSafe(tester);
        await tapUntilMarker(
          tester,
          find.text(AppStrings.createGoal),
          find.text(goalName),
        );

        // Back on the goals list; the new goal card shows 0% progress and the
        // aggregate "Total Progress" summary card is rendered above the list.
        await waitFor(tester, find.text(goalName));
        expect(find.text('0%'), findsWidgets);
        expect(find.text(AppStrings.totalProgress), findsWidgets);

        // ── Edit the goal via the card's overflow menu ──────────────────────
        var goalCard = find
            .ancestor(
              of: find.text(goalName),
              matching: find.byType(GestureDetector),
            )
            .first;
        await waitFor(tester, goalCard);
        await tapWhenVisible(
          tester,
          find.descendant(of: goalCard, matching: find.byIcon(Icons.more_vert)),
        );
        await waitFor(tester, find.text(AppStrings.edit));
        await tapWhenVisible(tester, find.text(AppStrings.edit));

        // The edit screen prefills the existing name and saves in place.
        await waitFor(tester, find.text(AppStrings.editGoal));
        final renamedGoal = uniqueName('Renamed');
        await enterTextInField(tester, find.widgetWithText(TextField, goalName), renamedGoal);
        await pumpReal(tester);
        FocusManager.instance.primaryFocus?.unfocus();
        await pumpAndSettleSafe(tester);
        await tapUntilMarker(
          tester,
          find.text(AppStrings.saveChanges),
          find.text(renamedGoal),
        );
        await waitFor(tester, find.text(renamedGoal));
        expect(find.text(goalName), findsNothing);
        expect(find.text(AppStrings.totalProgress), findsWidgets);

        // Long-press the renamed card to delete it. The text alone may match a
        // transient SnackBar, so wait for the actual card (GestureDetector).
        goalCard = find
            .ancestor(
              of: find.text(renamedGoal),
              matching: find.byType(GestureDetector),
            )
            .first;
        await waitFor(tester, goalCard);
        await longPressItem(tester, goalCard);
        await waitFor(tester, find.text('Delete Goal?'));
        await tapWhenVisible(tester, find.text(AppStrings.delete));
        await pumpReal(tester, const Duration(seconds: 3));
        expect(find.text(renamedGoal), findsNothing);

        await backToHome(tester);
      } else {
        await assertUpgradeScreen(tester);
      }

      // ── 2. Savings Challenges (gated by the `challenges` kill-switch) ───────
      // Make sure we are truly back on the home screen and no overlay (SnackBar
      // from the goal deletion, etc.) is swallowing the AppBar tap.
      await waitFor(tester, find.text(AppStrings.totalBalance));
      await dismissDialogs(tester);
      // The flag was enabled above, so the entry MUST be there. Asserting that
      // keeps the test from going vacuous if the entry point disappears.
      expect(
        await tapHomeOverflowItem(tester, Icons.emoji_events_outlined),
        isTrue,
        reason: 'the Challenges shortcut must be reachable in the overflow menu',
      );
      await waitFor(tester, find.text('Savings Challenges'));
      expect(find.text('Active'), findsWidgets);
      expect(find.text('Library'), findsWidgets);

      final challengeName = uniqueName('Save');
      await tapUntilMarker(
        tester,
        find.text('Custom'),
        find.text('Custom Challenge'),
      );

      await enterTextInField(
        tester,
        find.widgetWithText(TextField, 'Challenge Name'),
        challengeName,
      );
      await pumpReal(tester);
      await enterTextInField(tester, find.widgetWithText(TextField, 'Or enter custom days'), '14');
      await pumpReal(tester);

      FocusManager.instance.primaryFocus?.unfocus();
      await pumpAndSettleSafe(tester);
      await tapUntilMarker(
        tester,
        find.text('Start Challenge'),
        find.text(challengeName),
      );

      // The custom challenge appears on the Active tab with days remaining.
      expect(find.text(challengeName), findsWidgets);
      expect(find.textContaining('d left'), findsWidgets);

      // Delete it via the close button on the challenge's own card.
      final nameRow = find
          .ancestor(of: find.text(challengeName), matching: find.byType(Row))
          .first;
      await tapWhenVisible(
        tester,
        find.descendant(of: nameRow, matching: find.byIcon(Icons.close)),
      );
      await pumpReal(tester, const Duration(seconds: 3));
      expect(find.text(challengeName), findsNothing);

      await backToHome(tester);
    },
  );
}
