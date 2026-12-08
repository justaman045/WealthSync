import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/budget_service.dart';

/// The budget alert has three outcomes and two thresholds:
///
///   * under 90% of the budget — nothing;
///   * at 90% or above — "Approaching Limit";
///   * above 100% — "Budget Exceeded".
///
/// The thresholds used to be two inline comparisons buried in the middle of a
/// method that also read Firestore, read preferences and posted a
/// notification, so nothing could pin them: a change to `0.9` or to the
/// comparison operator would have shipped silently.
///
/// The dedupe is per user AND per category, for an hour: the same overspend
/// must not re-notify on every transaction, and a different category must not
/// be silenced by another category's alert.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the alert thresholds', () {
    test('a spend well under the budget says nothing', () {
      expect(
        BudgetService.alertLevelFor(spent: 500, limit: 1000),
        BudgetAlertLevel.none,
      );
    });

    test('a spend exactly at the warning threshold warns', () {
      expect(
        BudgetService.alertLevelFor(spent: 900, limit: 1000),
        BudgetAlertLevel.warning,
        reason: 'the warning fires AT 90%, not above it',
      );
    });

    test('a spend just under the warning threshold says nothing', () {
      expect(
        BudgetService.alertLevelFor(spent: 899, limit: 1000),
        BudgetAlertLevel.none,
      );
    });

    test('a spend exactly at the budget still only warns', () {
      // Spending exactly the budget is not OVER the budget.
      expect(
        BudgetService.alertLevelFor(spent: 1000, limit: 1000),
        BudgetAlertLevel.warning,
      );
    });

    test('a spend over the budget is the critical alert', () {
      expect(
        BudgetService.alertLevelFor(spent: 1001, limit: 1000),
        BudgetAlertLevel.exceeded,
      );
    });

    test('a budget of zero never alerts', () {
      // A budget of 0 means "no budget set", not "you have overspent by
      // everything".
      expect(
        BudgetService.alertLevelFor(spent: 500, limit: 0),
        BudgetAlertLevel.none,
      );
    });

    test('a negative budget never alerts', () {
      expect(
        BudgetService.alertLevelFor(spent: 500, limit: -100),
        BudgetAlertLevel.none,
      );
    });

    test('a spend of zero against a budget says nothing', () {
      expect(
        BudgetService.alertLevelFor(spent: 0, limit: 1000),
        BudgetAlertLevel.none,
      );
    });

    test('the warning threshold is 90%', () {
      expect(BudgetService.warningThreshold, 0.9);
    });
  });

  group('the dedupe', () {
    test('the dedupe key names the user and the category', () {
      expect(
        BudgetService.dedupeKey('a@example.com', 'Food'),
        'budget_notified_a@example.com_Food',
      );
    });

    test('two users have separate dedupe keys', () {
      expect(
        BudgetService.dedupeKey('a@example.com', 'Food'),
        isNot(BudgetService.dedupeKey('b@example.com', 'Food')),
        reason: 'one user\'s alert must not silence another user\'s',
      );
    });

    test('two categories have separate dedupe keys', () {
      expect(
        BudgetService.dedupeKey('a@example.com', 'Food'),
        isNot(BudgetService.dedupeKey('a@example.com', 'Travel')),
        reason: 'an alert for Food must not silence Travel',
      );
    });

    test('the dedupe window is one hour', () {
      expect(BudgetService.dedupeWindow, const Duration(hours: 1));
    });
  });
}
