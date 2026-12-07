import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:integration_test/integration_test.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Controllers/profile_controller.dart';
import 'test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Loans / Liabilities is free (no Pro gate on LoanTrackerScreen). Full
  // round trip: add a loan (creates its linked recurring EMI payment), verify
  // the card + amortization schedule, then remove it.
  testWidgetsWithScreenshots('Loan tracker: add, amortization, remove', (
    WidgetTester tester,
  ) async {
    await launchAndSignIn(tester);
    await tapNavTab(tester, Icons.monetization_on_outlined, 'Wealth Builder');

    final pc = Get.find<ProfileController>();
    if (find.textContaining('personalises every target').evaluate().isNotEmpty) {
      await pc.refreshFromFirestore();
      await pumpAndSettleSafe(tester);
    }
    // The Wealth Builder shows a skeleton grid until the portfolio and the
    // location lookup have resolved — wait for the real content instead of
    // pumping a fixed number of frames.
    await waitForWealthBuilder(tester);

    final loanName = uniqueName('Loan');
    await scrollUntilVisible(tester, find.text('Loans / Liabilities'));
    await tapUntilMarker(tester, find.text('Loans / Liabilities'), find.text('Loan Tracker'));

    // ── 1. Add a loan through the sheet ─────────────────────────────────────
    await tapWhenVisible(tester, find.text('Add Loan'));
    await waitFor(tester, find.text('Loan Name'));
    await enterTextInField(tester, find.widgetWithText(TextField, 'Loan Name'), loanName);
    await pumpReal(tester);
    await enterTextInField(tester, find.widgetWithText(TextField, 'Principal (₹)'), '200000');
    await pumpReal(tester);
    await enterTextInField(tester, find.widgetWithText(TextField, 'Rate (% p.a.)'), '8.5');
    await pumpReal(tester);
    await enterTextInField(tester, find.widgetWithText(TextField, 'Tenure (months)'), '60');
    await pumpReal(tester);

    FocusManager.instance.primaryFocus?.unfocus();
    await pumpAndSettleSafe(tester);
    // The sheet's submit button is a FilledButton. The HOME screen's empty
    // state carries an ElevatedButton with the SAME "Add Loan" label, so an
    // unscoped `widgetWithText(ElevatedButton, 'Add Loan')` taps the CTA
    // hidden behind the modal barrier and the loan is never created.
    final submit = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.widgetWithText(FilledButton, 'Add Loan'),
    );
    await tapWhenVisible(
      tester,
      submit.evaluate().isEmpty
          ? find.widgetWithText(FilledButton, 'Add Loan')
          : submit,
    );
    await pumpReal(tester, const Duration(seconds: 3));

    // The sheet must be gone before the card is asserted: while it is open
    // the loan name is still in the "Loan Name" field, and `find.text` also
    // matches EditableText — so a sheet that never submitted would look like
    // a created loan.
    await waitForGone(tester, find.text('Loan Name'));

    // ── 2. Verify the loan card ─────────────────────────────────────────────
    await waitFor(tester, find.text(loanName));
    expect(find.text(loanName), findsWidgets);
    expect(find.textContaining('/mo'), findsWidgets);
    expect(find.textContaining('mo paid'), findsWidgets);
    expect(find.textContaining('Outstanding:'), findsWidgets);

    // ── 3. Amortization schedule sheet ──────────────────────────────────────
    await tester.tap(find.text(loanName), warnIfMissed: false);
    await waitFor(tester, find.textContaining('Schedule'));
    expect(find.textContaining('Total interest:'), findsWidgets);
    // Close the sheet explicitly. `dismissDialogs` taps the top-left corner,
    // which on a device lands on the Android status bar and does nothing —
    // and a sheet left open swallows every tap that follows (the card's
    // "Remove" button is behind it, so the tap lands on the sheet and the
    // confirmation dialog never opens).
    expect(
      await closeTopSheet(tester),
      isTrue,
      reason: 'the schedule sheet must close before the loan can be removed',
    );
    await waitForGone(tester, find.textContaining('Schedule'));

    // ── 4. Remove the loan (also deletes its recurring payment) ─────────────
    await scrollUntilVisible(tester, find.text('Remove'));
    await tapWhenVisible(tester, find.widgetWithText(TextButton, 'Remove'));
    await waitFor(tester, find.text('Remove Loan'));
    // The card's own "Remove" button is still in the tree behind the dialog,
    // so the confirmation action has to be scoped to the dialog — otherwise
    // the tap lands on the card's button and nothing is deleted.
    await tapWhenVisible(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Remove'),
      ),
    );
    await waitForGone(tester, find.text(loanName));
    await waitFor(tester, find.text('No loans tracked yet'));
    expect(find.text('No loans tracked yet'), findsWidgets);

    await popScreen(tester); // back to the Wealth tab
    await tapNavTab(tester, Icons.grid_view_rounded, AppStrings.totalBalance);
    await waitForHome(tester);
  });
}
