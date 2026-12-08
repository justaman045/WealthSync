import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Utils/transaction_role.dart';

/// One category row of the tax-summary PDF.
class TaxCategorySummary {
  const TaxCategorySummary({
    required this.spend,
    required this.tax,
    required this.count,
  });

  /// What left the account in this category, tax included.
  final double spend;

  /// How much of [spend] was tax. A memo column, not an extra amount.
  final double tax;

  /// How many transactions the category holds.
  final int count;
}

/// One month row of the tax-summary PDF.
class TaxMonthSummary {
  const TaxMonthSummary({required this.spend, required this.income});

  /// What left the account that month, tax included.
  final double spend;

  /// What landed that month, after the tax withheld at source.
  final double income;

  /// The real cash change that month.
  double get net => income - spend;
}

/// The figures the tax-summary PDF reports.
///
/// Pure on purpose. The arithmetic used to live only inside the PDF builder,
/// where the summary boxes, the category table and the month table were three
/// separate accumulations of the same loop — and they disagreed: the month
/// table was the only figure that included the tax, so its "Net" column was
/// not `Total Income - Total Expenses`.
///
/// Every figure is on ONE basis:
///   * money OUT is **gross** (`TransactionModel.netExpense` — the price plus
///     the tax charged on it), because that is what left the account and it
///     is what the app's own bank balance moves by;
///   * money IN is **net** (`TransactionModel.netIncome` — the credit minus
///     the tax withheld at source), because that is what actually landed.
///
/// The tax is reported separately as a memo column and a memo box; it is
/// never double-counted.
class TaxSummary {
  const TaxSummary({
    required this.totalIncome,
    required this.totalSpend,
    required this.totalTax,
    required this.categories,
    required this.months,
  });

  /// The income that actually landed, across every row.
  final double totalIncome;

  /// What left the account, tax included, across every row.
  final double totalSpend;

  /// How much of [totalSpend] was tax. A memo figure.
  final double totalTax;

  /// Category name -> its totals.
  final Map<String, TaxCategorySummary> categories;

  /// `YYYY-MM` -> its totals.
  final Map<String, TaxMonthSummary> months;

  /// The real cash change over the period.
  double get net => totalIncome - totalSpend;

  /// Categories ordered by spend, biggest first.
  List<MapEntry<String, TaxCategorySummary>> get sortedCategories {
    final entries = categories.entries.toList()
      ..sort((a, b) => b.value.spend.compareTo(a.value.spend));
    return entries;
  }

  /// Months in chronological order.
  List<String> get sortedMonths => months.keys.toList()..sort();

  /// The sum of the category spends. Must equal [totalSpend].
  double get categorySpendTotal =>
      categories.values.fold(0.0, (total, c) => total + c.spend);

  /// The sum of the month spends. Must equal [totalSpend].
  double get monthSpendTotal =>
      months.values.fold(0.0, (total, m) => total + m.spend);

  /// The sum of the month incomes. Must equal [totalIncome].
  double get monthIncomeTotal =>
      months.values.fold(0.0, (total, m) => total + m.income);
}

/// Builds the tax-summary figures for [filtered].
///
/// [uid] is the signed-in user: a row is an expense when the user sent it and
/// an income when the user received it.
///
/// This is a straight extraction of the loop the PDF builder used to run
/// inline — same rows, same buckets, same order — so the report cannot drift
/// from the tables printed underneath it.
TaxSummary computeTaxSummary(
  List<TransactionModel> filtered,
  String uid,
) {
  final categoryTotals = <String, TaxCategorySummary>{};
  final monthTotals = <String, TaxMonthSummary>{};
  var totalSpend = 0.0;
  var totalTax = 0.0;
  var totalIncome = 0.0;

  for (final tx in filtered) {
    final role = resolveTransactionRole(tx, uid);
    // A self-transfer is neither income nor spending: the money moved
    // between the user's own accounts, so nothing was earned and nothing
    // was spent. Counting it as BOTH (the two independent `if`s this
    // replaced) inflated the tax report's income and spend at the same
    // time. `resolveTransactionRole` is the one resolver — the Home card
    // and the Forecast screen already applied this rule.
    if (role == TransactionRole.none ||
        role == TransactionRole.selfTransfer) {
      continue;
    }
    final isExpense = role == TransactionRole.expense;
    final isIncome = role == TransactionRole.income;
    final month =
        '${tx.date.year}-${tx.date.month.toString().padLeft(2, '0')}';

    if (isExpense) {
      final category = tx.category ?? 'Uncategorized';
      final existing = categoryTotals[category];
      categoryTotals[category] = TaxCategorySummary(
        spend: (existing?.spend ?? 0) + tx.netExpense,
        tax: (existing?.tax ?? 0) + tx.tax,
        count: (existing?.count ?? 0) + 1,
      );
      totalSpend += tx.netExpense;
      totalTax += tx.tax;

      final m = monthTotals[month];
      monthTotals[month] = TaxMonthSummary(
        spend: (m?.spend ?? 0) + tx.netExpense,
        income: m?.income ?? 0,
      );
    }
    if (isIncome) {
      // The income that actually landed (after the tax withheld at source),
      // like every other money-in figure in the app.
      totalIncome += tx.netIncome;

      final m = monthTotals[month];
      monthTotals[month] = TaxMonthSummary(
        spend: m?.spend ?? 0,
        income: (m?.income ?? 0) + tx.netIncome,
      );
    }
  }

  return TaxSummary(
    totalIncome: totalIncome,
    totalSpend: totalSpend,
    totalTax: totalTax,
    categories: categoryTotals,
    months: monthTotals,
  );
}
