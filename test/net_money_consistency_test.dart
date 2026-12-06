import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Services/audit_service.dart';
import 'package:money_control/Services/wealth_service.dart';

/// Money IN is reported net everywhere, and money OUT gross — the tax field
/// holds the TDS withheld from an income and the tax charged on an expense.
///
/// The bank balance is the sum of `TransactionModel.total`, so every surface
/// that reports a total has to use the same net figures. Several surfaces
/// reported the GROSS amount instead: the Analytics screen, the Forecast card,
/// the audit ledger, the tax-summary PDF, the category history and the
/// savings challenges. The ledger was the worst of them: its running balance
/// ended up ABOVE the app's own bank balance by exactly the tax withheld on
/// the income rows.
///
/// The BUDGET and daily-limit surfaces are the documented exception: they
/// measure the transaction *amount* only, and stay that way.
TransactionModel _tx({
  required double amount,
  String senderId = 'other',
  String recipientId = '',
  double tax = 0,
  String? category,
  DateTime? date,
}) {
  final day = date ?? DateTime(2026, 11, 10);
  return TransactionModel(
    id: 'tx-${day.millisecondsSinceEpoch}-$amount-$senderId',
    senderId: senderId,
    recipientId: recipientId,
    recipientName: category ?? 'x',
    amount: amount,
    currency: 'INR',
    tax: tax,
    category: category,
    date: day,
    createdAt: day,
  );
}

TransactionModel _expense(double amount, {double tax = 0, DateTime? date}) =>
    _tx(amount: -amount.abs(), senderId: 'me', tax: tax, date: date);

TransactionModel _income(double amount, {double tax = 0, DateTime? date}) =>
    _tx(amount: amount, recipientId: 'me', tax: tax, date: date);

/// The surfaces that report money IN or money OUT to the user.
const _reportingSurfaces = [
  'lib/Screens/analytics.dart',
  'lib/Screens/analytics_trends.dart',
  'lib/Screens/cateogaries_history.dart',
  'lib/Controllers/analytics_controller.dart',
  'lib/Controllers/challenges_controller.dart',
  'lib/Services/wealth_service.dart',
  'lib/Services/export_service.dart',
  'lib/Services/audit_service.dart',
];

/// The surfaces that measure the transaction AMOUNT (budget, daily limit).
/// They deliberately stay net — see AGENTS.md, "Money semantics".
const _budgetSurfaces = [
  'lib/Utils/insights_math.dart',
  'lib/Utils/spending_filter.dart',
  'lib/Services/budget_service.dart',
  'lib/Controllers/budget_controller.dart',
];

void main() {
  group('the audit ledger agrees with the bank balance', () {
    test('a salary with TDS is credited with what actually landed', () {
      final ledger = AuditService.buildLedger(
        [_income(100000, tax: 10000)],
        0,
        'me',
      );

      expect(ledger.single.credit, 90000, reason: 'the gross salary did not '
          'land: 10000 was withheld at source');
    });

    test('the running balance ends where the bank balance does', () {
      const opening = 5000.0;
      final transactions = [
        _income(100000, tax: 10000, date: DateTime(2026, 11, 1)),
        _expense(20000, tax: 200, date: DateTime(2026, 11, 2)),
        _income(25000, tax: 2500, date: DateTime(2026, 11, 3)),
      ];

      final ledger = AuditService.buildLedger(transactions, opening, 'me');
      final bankBalance = WealthService.calculateBankBalance(
        transactions,
        uid: 'me',
      );

      expect(
        ledger.last.runningBalance,
        opening + bankBalance,
        reason: 'the exported ledger must reconcile with the app\'s balance',
      );
    });

    test('an expense is debited with its tax', () {
      final ledger = AuditService.buildLedger(
        [_expense(1000, tax: 180)],
        0,
        'me',
      );

      expect(ledger.single.debit, 1180);
    });
  });

  group('the model names the two net figures', () {
    test('netIncome is what landed and netExpense is what left', () {
      expect(_income(1000, tax: 100).netIncome, 900);
      expect(_expense(1000, tax: 180).netExpense, 1180);
    });

    test('a row with no tax is its own amount', () {
      expect(_income(1000).netIncome, 1000);
      expect(_expense(1000).netExpense, 1000);
    });

    test('netIncome and netExpense are always positive', () {
      // The Audit screen detects wrong-sign rows and offers to fix them, but
      // a report must not turn one into a NEGATIVE income or a NEGATIVE
      // spend — that would silently cancel a real total out.
      final wrongSignIncome = _tx(amount: -5000, recipientId: 'me', tax: 500);
      final wrongSignExpense = _tx(amount: 5000, senderId: 'me', tax: 500);

      expect(wrongSignIncome.netIncome, greaterThan(0));
      expect(wrongSignExpense.netExpense, greaterThan(0));
    });

    test('a wrong-sign income row still counts as money in', () {
      // amount = -5000, tax = 500 -> the gross credit was 5000; the sign is
      // wrong, but the money that arrived is still a positive income.
      final wrongSignIncome = _tx(amount: -5000, recipientId: 'me', tax: 500);

      expect(wrongSignIncome.netIncome, 5000);
    });

    test('a wrong-sign expense row still counts as money out', () {
      final wrongSignExpense = _tx(amount: 5000, senderId: 'me', tax: 500);

      expect(wrongSignExpense.netExpense, 5500);
    });
  });

  group('the money-reporting surfaces use the net figures', () {
    // The Analytics screen and the Forecast card aggregate inside a private
    // widget state, so they cannot be unit-tested without a live Firebase
    // session. A source scan pins the same contract the ledger test pins
    // behaviourally — the same rationale as `early_return_guard_test.dart`.
    test('no reporting surface adds a transaction by its raw amount', () {
      for (final path in _reportingSurfaces) {
        final source = File(path).readAsStringSync();
        for (final line in source.split('\n')) {
          final trimmed = line.trim();
          // Only arithmetic that ADDS the row into a total. A bare
          // `tx.amount` (a CSV column, a dedupe key, a sign guard) is not an
          // aggregation and is left alone.
          final addsRawAmount = trimmed.contains('+ tx.amount');
          if (!addsRawAmount) continue;
          expect(
            trimmed.contains('netIncome') || trimmed.contains('netExpense'),
            isTrue,
            reason: '$path adds a transaction by its raw amount: $trimmed\n'
                '  Use `netIncome` for money in and `netExpense` for money out.',
          );
        }
      }
    });

    test('the reporting surfaces never hand-roll the gross expense', () {
      for (final path in _reportingSurfaces) {
        final source = File(path).readAsStringSync();
        for (final line in source.split('\n')) {
          final trimmed = line.trim();
          // `amount.abs() + tax` is the same number as `netExpense`, but it
          // is a second copy of the rule — and the two drift.
          if (!trimmed.contains('tx.amount.abs()')) continue;
          final isAnExpenseTotal = trimmed.contains('expense') ||
              trimmed.contains('Expense') ||
              trimmed.contains('spend') ||
              trimmed.contains('Spend') ||
              trimmed.contains('debit') ||
              trimmed.contains('categoryTotal');
          if (!isAnExpenseTotal) continue;
          expect(
            trimmed.contains('netExpense'),
            isTrue,
            reason: '$path hand-rolls the gross expense: $trimmed\n'
                '  Use `netExpense` instead.',
          );
        }
      }
    });
  });

  group('the budget surfaces stay on the documented net convention', () {
    // AGENTS.md, "Money semantics": the budget and the daily limit measure
    // the transaction AMOUNT. Switching them to the gross figure would
    // silently change every budget, every limit and every alert.
    test('no budget surface uses the gross expense figure', () {
      for (final path in _budgetSurfaces) {
        final source = File(path).readAsStringSync();
        expect(
          source.contains('netExpense'),
          isFalse,
          reason: '$path uses `netExpense` — the budget/daily-limit '
              'convention is the transaction amount only',
        );
      }
    });
  });
}
