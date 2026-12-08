import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Utils/tax_summary.dart';

/// The tax-summary PDF reports three things about the same period: the
/// summary boxes, the category table and the month table.
///
/// They used to be three separate accumulations of the same loop, and they
/// disagreed — the month table was the only figure that included the tax, so
/// its "Net" column was not `Total Income - Total Expenses`. Every figure
/// has to be on ONE basis:
///
///   * money OUT is **gross** (`netExpense` — the price plus the tax charged
///     on it), because that is what left the account and what the app's own
///     bank balance moves by;
///   * money IN is **net** (`netIncome` — the credit minus the tax withheld
///     at source), because that is what actually landed.
///
/// The tax is a memo figure: it is shown in its own column and its own box,
/// never added twice.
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

TransactionModel _expense(
  double amount, {
  double tax = 0,
  String? category,
  DateTime? date,
}) =>
    _tx(
      amount: -amount.abs(),
      senderId: 'me',
      tax: tax,
      category: category,
      date: date,
    );

TransactionModel _income(
  double amount, {
  double tax = 0,
  DateTime? date,
}) =>
    _tx(amount: amount, recipientId: 'me', tax: tax, date: date);

void main() {
  group('the tax summary totals', () {
    test('an expense is counted with the tax that left the account', () {
      final summary = computeTaxSummary(
        [_expense(1000, tax: 180, category: 'Food')],
        'me',
      );

      expect(summary.totalSpend, 1180, reason: '1000 of price plus 180 of tax');
      expect(summary.totalTax, 180);
    });

    test('an income is counted with what actually landed', () {
      final summary = computeTaxSummary(
        [_income(100000, tax: 10000)],
        'me',
      );

      expect(summary.totalIncome, 90000, reason: 'the TDS never landed');
      expect(summary.totalTax, 0, reason: 'an income withholds tax, it does '
          'not spend it — so it is not part of "Total Tax Paid"');
    });

    test('net is total income minus total expenses', () {
      final summary = computeTaxSummary(
        [
          _income(100000, tax: 10000, date: DateTime(2026, 11, 1)),
          _expense(20000, tax: 200, date: DateTime(2026, 11, 2)),
        ],
        'me',
      );

      expect(summary.net, 90000 - 20200);
      expect(summary.net, summary.totalIncome - summary.totalSpend);
    });

    test('a row that is neither sent nor received by the user is ignored', () {
      final summary = computeTaxSummary(
        [_tx(amount: -5000, senderId: 'someone-else', category: 'Food')],
        'me',
      );

      expect(summary.totalSpend, 0);
      expect(summary.totalIncome, 0);
      expect(summary.categories, isEmpty);
    });

    test('a row between the user\'s own accounts is neither income nor spend',
        () {
      // The user is BOTH the sender and the recipient: money moved between
      // their own accounts. The tax report used two independent `if`s, so
      // this row was counted as income AND as spending at the same time —
      // inflating both totals of the PDF the user files.
      //
      // The Home card and the Forecast screen already excluded it (see
      // `resolveTransactionRole`); the tax report did not.
      final summary = computeTaxSummary(
        [
          _tx(
            amount: -5000,
            senderId: 'me',
            recipientId: 'me',
            category: 'Transfer',
          ),
        ],
        'me',
      );

      expect(summary.totalSpend, 0);
      expect(summary.totalIncome, 0);
      expect(summary.totalTax, 0);
      expect(summary.categories, isEmpty);
      expect(summary.months, isEmpty);
    });
  });

  group('the category table', () {
    test('groups by category and counts the transactions', () {
      final summary = computeTaxSummary(
        [
          _expense(500, tax: 50, category: 'Food', date: DateTime(2026, 11, 1)),
          _expense(300, tax: 30, category: 'Food', date: DateTime(2026, 11, 2)),
          _expense(1000, category: 'Travel', date: DateTime(2026, 11, 3)),
        ],
        'me',
      );

      expect(summary.categories['Food']!.count, 2);
      expect(summary.categories['Food']!.spend, 550 + 330);
      expect(summary.categories['Food']!.tax, 80);
      expect(summary.categories['Travel']!.count, 1);
      expect(summary.categories['Travel']!.spend, 1000);
    });

    test('a row with no category lands in Uncategorized', () {
      final summary = computeTaxSummary([_expense(100)], 'me');

      expect(summary.categories.keys, contains('Uncategorized'));
    });

    test('the category spends sum to the total spend', () {
      final summary = computeTaxSummary(
        [
          _expense(500, tax: 50, category: 'Food'),
          _expense(300, tax: 30, category: 'Travel'),
          _expense(100, category: null),
        ],
        'me',
      );

      expect(summary.categorySpendTotal, summary.totalSpend);
    });

    test('the categories are ordered by spend, biggest first', () {
      final summary = computeTaxSummary(
        [
          _expense(100, category: 'Small'),
          _expense(900, category: 'Big'),
          _expense(500, category: 'Medium'),
        ],
        'me',
      );

      expect(
        summary.sortedCategories.map((e) => e.key),
        ['Big', 'Medium', 'Small'],
      );
    });
  });

  group('the month table', () {
    test('splits the period into calendar months', () {
      final summary = computeTaxSummary(
        [
          _income(10000, date: DateTime(2026, 10, 15)),
          _income(20000, date: DateTime(2026, 11, 15)),
          _expense(5000, date: DateTime(2026, 11, 20)),
        ],
        'me',
      );

      expect(summary.months.keys, containsAll(['2026-10', '2026-11']));
      expect(summary.months['2026-10']!.income, 10000);
      expect(summary.months['2026-10']!.spend, 0);
      expect(summary.months['2026-11']!.income, 20000);
      expect(summary.months['2026-11']!.spend, 5000);
    });

    test('a month is keyed by year AND month', () {
      // The same month number in two years must not collapse into one row.
      final summary = computeTaxSummary(
        [
          _expense(100, date: DateTime(2025, 11, 1)),
          _expense(200, date: DateTime(2026, 11, 1)),
        ],
        'me',
      );

      expect(summary.months.keys, containsAll(['2025-11', '2026-11']));
      expect(summary.months['2025-11']!.spend, 100);
      expect(summary.months['2026-11']!.spend, 200);
    });

    test('the months are in chronological order', () {
      final summary = computeTaxSummary(
        [
          _expense(100, date: DateTime(2026, 11, 1)),
          _expense(200, date: DateTime(2026, 9, 1)),
          _expense(300, date: DateTime(2026, 10, 1)),
        ],
        'me',
      );

      expect(summary.sortedMonths, ['2026-09', '2026-10', '2026-11']);
    });

    test('the month spends and incomes sum to the totals', () {
      final summary = computeTaxSummary(
        [
          _income(100000, tax: 10000, date: DateTime(2026, 10, 1)),
          _income(50000, tax: 5000, date: DateTime(2026, 11, 1)),
          _expense(20000, tax: 200, date: DateTime(2026, 11, 2)),
        ],
        'me',
      );

      expect(summary.monthSpendTotal, summary.totalSpend);
      expect(summary.monthIncomeTotal, summary.totalIncome);
    });

    test('a month net is its income minus its spend', () {
      final summary = computeTaxSummary(
        [
          _income(50000, tax: 5000, date: DateTime(2026, 11, 1)),
          _expense(20000, tax: 200, date: DateTime(2026, 11, 2)),
        ],
        'me',
      );

      final november = summary.months['2026-11']!;
      expect(november.net, november.income - november.spend);
      expect(november.net, 45000 - 20200);
    });
  });

  group('the report is internally consistent', () {
    test('the month nets add up to the overall net', () {
      final summary = computeTaxSummary(
        [
          _income(100000, tax: 10000, date: DateTime(2026, 10, 1)),
          _expense(20000, tax: 200, date: DateTime(2026, 10, 2)),
          _income(50000, tax: 5000, date: DateTime(2026, 11, 1)),
          _expense(10000, tax: 100, date: DateTime(2026, 11, 2)),
        ],
        'me',
      );

      final monthNets =
          summary.months.values.fold(0.0, (total, m) => total + m.net);

      expect(
        monthNets,
        closeTo(summary.net, 0.001),
        reason: 'the month table and the summary boxes must not disagree',
      );
    });

    test('the total tax is the sum of the per-category tax', () {
      final summary = computeTaxSummary(
        [
          _expense(500, tax: 50, category: 'Food'),
          _expense(300, tax: 30, category: 'Travel'),
        ],
        'me',
      );

      final categoryTax =
          summary.categories.values.fold(0.0, (total, c) => total + c.tax);

      expect(categoryTax, summary.totalTax);
    });

    test('the tax is never counted twice — it is inside the spend', () {
      final summary = computeTaxSummary(
        [_expense(1000, tax: 180)],
        'me',
      );

      expect(summary.totalSpend, 1180);
      // The tax is a memo figure inside the spend, not an extra amount.
      expect(summary.totalTax, 180);
      expect(summary.totalSpend, lessThan(1000 + 180 + 180));
    });

    test('an empty period reports zeroes, not nulls', () {
      final summary = computeTaxSummary(const [], 'me');

      expect(summary.totalIncome, 0);
      expect(summary.totalSpend, 0);
      expect(summary.totalTax, 0);
      expect(summary.net, 0);
      expect(summary.categories, isEmpty);
      expect(summary.months, isEmpty);
      expect(summary.sortedCategories, isEmpty);
    });
  });
}
