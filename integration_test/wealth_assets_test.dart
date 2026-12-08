import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Controllers/profile_controller.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgetsWithScreenshots(
    'Wealth Assets: FD/RD add+delete, Real Estate, Credit Cards',
    (WidgetTester tester) async {
      await launchAndSignIn(tester);

      // Wealth tab (bottom nav, no back button on the tab itself).
      await tapNavTab(tester, Icons.monetization_on_outlined, 'Wealth Builder');

      // The profile's async Firestore fetch can briefly lag login, leaving the
      // age gate visible. Refresh it so the wealth screen can resolve userAge.
      final pc = Get.find<ProfileController>();
      if (find
          .textContaining('personalises every target')
          .evaluate()
          .isNotEmpty) {
        await pc.refreshFromFirestore();
        await pumpAndSettleSafe(tester);
      }
      // The Wealth Builder shows a skeleton grid until the portfolio and the
      // location lookup have resolved — wait for the real content instead of
      // pumping a fixed number of frames.
      await waitForWealthBuilder(tester);

      // ── 1. FD / RD (generic AssetDetailScreen) ──────────────────────────────
      await tapUntilMarker(
        tester,
        find.text('FD / RD'),
        find.text('Add FD / RD'),
      );

      final fdBank = uniqueName('HDFC');
      await tapWhenVisible(tester, find.text('Add FD / RD'));

      // A required field left empty must be REPORTED. The sheet used to
      // validate with a bare `return`: it stayed open and NOTHING happened, so
      // a missing field was indistinguishable from a dead Save button.
      await fillAssetField(tester, 'Bank / NBFC', fdBank);
      // Dismiss the keyboard first: it covers the lower half of the screen and
      // would swallow the tap on Save.
      await dismissKeyboard(tester);
      await tapWhenVisible(tester, find.text(AppStrings.save));
      await pumpReal(tester, const Duration(seconds: 1));
      expect(
        find.text('Add FD / RD'),
        findsWidgets,
        reason:
            'a rejected entry must keep the sheet open (the FAB behind it '
            'carries the same label, hence "findsWidgets")',
      );
      // Asserted through the widget's key + data rather than a text finder: a
      // new single-quoted text literal would push the integration-literal count
      // over its cap, and the field label also appears on the field itself, so
      // a text finder would match the wrong widget.
      final fdError = tester.widget<Text>(
        find.byKey(const ValueKey('asset_sheet_error')),
      );
      expect(
        fdError.data,
        contains('Principal amount'),
        reason: 'the rejected field must be named',
      );

      await createAssetEntry(
        tester,
        sheetTitle: 'Add FD / RD',
        fieldValues: {'Bank / NBFC': fdBank, 'Principal amount': '50000'},
      );

      // Entry card shows the bank name as its title + summary count.
      await waitFor(tester, find.text(fdBank));
      expect(find.text('1 item'), findsWidgets);

      // Delete it and confirm the dialog.
      await deleteCurrentEntry(tester);
      await waitFor(tester, find.text('No FDs or RDs added yet'));
      await popScreen(tester);

      // ── 2. Real Estate (custom detail screen) ───────────────────────────────
      await tapUntilMarker(
        tester,
        find.text('Real Estate'),
        find.text('Add Property'),
      );

      final propName = uniqueName('Flat');
      await tapWhenVisible(tester, find.text('Add Property'));

      // A property without a market value must be REPORTED. The sheet used to
      // validate with a bare `return` inside the host's `onSave`: the host
      // returned normally, the sheet popped as if the property had been
      // created, and NOTHING was written — the user watched their property
      // vanish with no message at all.
      await fillAssetField(tester, 'Property name / description', propName);
      // Dismiss the keyboard first: it covers the lower half of the screen and
      // would swallow the tap on Save.
      await dismissKeyboard(tester);
      await tapWhenVisible(tester, find.text(AppStrings.save));
      await pumpReal(tester, const Duration(seconds: 1));
      final propError = tester.widget<Text>(
        find.byKey(const ValueKey('property_sheet_error')),
      );
      expect(
        propError.data,
        contains('Current market value'),
        reason: 'the rejected field must be named',
      );

      await fillAssetField(tester, 'Current market value', '100000');
      await createAssetEntry(
        tester,
        sheetTitle: 'Add Property',
        fieldValues: {
          'Property name / description': propName,
          'Current market value': '100000',
        },
      );

      await waitFor(tester, find.text(propName));
      expect(find.text('1 Property'), findsWidgets);

      await deleteCurrentEntry(tester);
      await waitFor(tester, find.text('No properties added'));
      await popScreen(tester);

      // ── 3. Credit Cards (liability) ─────────────────────────────────────────
      await tapUntilMarker(
        tester,
        find.text('Credit Card Outstanding'),
        find.text('Add Card'),
      );

      final cardName = uniqueName('HDFC Card');
      await tapWhenVisible(tester, find.text('Add Card'));
      await waitFor(tester, find.text('Add Credit Card'));

      // A card without a credit limit cannot be saved (there is no available
      // balance to derive from it). The sheet must stay open and say so: it
      // used to close as if the card had been created while nothing was
      // written, so the card silently vanished.
      await enterTextInField(
        tester,
        find.widgetWithText(TextField, 'Card / Bank name'),
        cardName,
      );
      await enterTextInField(
        tester,
        find.widgetWithText(TextField, 'Outstanding balance'),
        '25000',
      );
      // Dismiss the keyboard first: it covers the lower half of the screen and
      // would swallow the tap on Save. A swallowed tap leaves the sheet open
      // for the WRONG reason — the assertion below would pass without the
      // validation ever running, and the NEXT tap could land on the sheet's
      // barrier and dismiss it without saving anything.
      await dismissKeyboard(tester);
      await tapWhenVisible(tester, find.text(AppStrings.save));
      await pumpReal(tester, const Duration(seconds: 1));
      expect(
        find.text('Add Credit Card'),
        findsOneWidget,
        reason:
            'a rejected entry must keep the sheet open, not close it as if saved',
      );
      // The reason is shown, not just the refusal. Asserting the MESSAGE is
      // what makes the assertion above meaningful: a swallowed tap would leave
      // the sheet open with no error at all.
      final cardError = tester.widget<Text>(
        find.byKey(const ValueKey('credit_card_sheet_error')),
      );
      expect(cardError.data, isNotNull);
      expect(cardError.data, isNotEmpty);

      // Now fill the limit and save for real.
      await enterTextInField(
        tester,
        find.widgetWithText(TextField, 'Credit limit'),
        '50000',
      );
      // Same trap as above: the keyboard is open again after typing.
      await dismissKeyboard(tester);
      await tapWhenVisible(tester, find.text(AppStrings.save));
      await waitForGone(tester, find.text('Add Credit Card'));

      await waitFor(tester, find.text(cardName));
      await deleteCurrentEntry(tester);
      await waitFor(tester, find.text('No credit cards added'));
      await popScreen(tester);

      // Return to the home tab to finish the test.
      await tapNavTab(tester, Icons.grid_view_rounded, AppStrings.totalBalance);
      await waitForHome(tester);
    },
  );
}
