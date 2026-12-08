import 'package:csv/csv.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Models/recurring_payment_model.dart';
import 'package:money_control/Models/audit_models.dart';
import 'package:money_control/Utils/transaction_role.dart';

class AuditService {
  /// Detect duplicate transactions by merchant + date + amount.
  static List<DuplicateGroup> detectDuplicates(
    List<TransactionModel> transactions,
  ) {
    final groups = <String, List<TransactionModel>>{};
    for (final tx in transactions) {
      // Signed amount (not abs) — an income and an expense of the same size
      // to the same merchant on the same day are NOT duplicates.
      final key =
          '${tx.recipientName.toLowerCase()}_${tx.date.day}_${tx.date.month}_${tx.date.year}_${tx.amount.toStringAsFixed(2)}';
      groups.putIfAbsent(key, () => []).add(tx);
    }
    final now = DateTime.now();
    var counter = 0;
    return groups.entries
        .where((e) => e.value.length > 1)
        .map((e) => DuplicateGroup(
              id: 'dupe_${now.millisecondsSinceEpoch}_${counter++}',
              merchant: e.value.first.recipientName,
              amount: e.value.first.amount.abs(),
              date: e.value.first.date,
              transactions: e.value,
            ))
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Detect transactions with wrong sign convention.
  static List<SignError> detectSignErrors(
    List<TransactionModel> transactions,
    String uid,
  ) {
    final errors = <SignError>[];
    var counter = 0;
    final now = DateTime.now();
    for (final tx in transactions) {
      // A self-transfer (the user is BOTH sender and recipient) has no single
      // correct sign: the same row can legitimately be stored as an outflow
      // from one account or an inflow into another. The old
      // `senderId == uid` / `recipientId == uid` chain flagged it as "income
      // with the wrong sign" and offered to "fix" it into a positive income —
      // which then read as a self-transfer with the wrong sign again, an
      // infinite fix loop. `resolveTransactionRole` is the one resolver.
      final role = resolveTransactionRole(tx, uid);
      if (role == TransactionRole.selfTransfer) continue;
      if (role == TransactionRole.expense && tx.amount > 0) {
        errors.add(SignError(
          id: 'sign_${now.millisecondsSinceEpoch}_${counter++}',
          transaction: tx,
          expected: 'negative (expense)',
          actual: 'positive (income)',
        ));
      } else if (role == TransactionRole.income && tx.amount < 0) {
        errors.add(SignError(
          id: 'sign_${now.millisecondsSinceEpoch}_${counter++}',
          transaction: tx,
          expected: 'positive (income)',
          actual: 'negative (expense)',
        ));
      } else if (tx.amount == 0) {
        errors.add(SignError(
          id: 'sign_${now.millisecondsSinceEpoch}_${counter++}',
          transaction: tx,
          expected: 'non-zero amount',
          actual: 'zero',
        ));
      }
    }
    return errors;
  }

  /// Detect orphaned recurring payments (active but no transaction created).
  static List<OrphanedRecurring> detectOrphanedRecurring(
    List<RecurringPayment> payments,
    List<TransactionModel> transactions,
  ) {
    final now = DateTime.now();
    final orphans = <OrphanedRecurring>[];
    var counter = 0;
    for (final payment in payments) {
      if (!payment.isActive) continue;
      // Non-auto-pay bills are "pending" by design until the user marks them
      // paid manually — not orphans.
      if (!payment.autoPay) continue;
      if (payment.nextDueDate.isAfter(now)) continue;
      final hasTx = transactions.any((tx) =>
          tx.recurringPaymentId == payment.id &&
          tx.date.isAfter(payment.nextDueDate.subtract(const Duration(days: 1))));
      if (!hasTx) {
        orphans.add(OrphanedRecurring(
          id: 'orphan_${now.millisecondsSinceEpoch}_${counter++}',
          payment: payment,
          reason: 'No transaction found for due date ${payment.nextDueDate}',
        ));
      }
    }
    return orphans;
  }

  /// Compare bank statement CSV rows against app transactions.
  static Map<String, List<BankComparisonRow>> compareBankStatement(
    List<List<dynamic>> csvRows,
    List<TransactionModel> transactions,
    Map<String, int> columnMap,
    String uid,
  ) {
    final matched = <BankComparisonRow>[];
    final bankOnly = <BankComparisonRow>[];
    final usedTxIds = <String>{};

    for (final row in csvRows) {
      final amount = _parseBankAmount(row, columnMap);
      final date = _parseBankDate(row, columnMap['date'] ?? 0);
      final merchant = _parseBankString(row, columnMap['merchant'] ?? 0);

      if (amount == null || date == null) {
        bankOnly.add(BankComparisonRow(bankRow: row, status: 'bank-only'));
        continue;
      }

      TransactionModel? bestMatch;
      var bestScore = 0;
      for (final tx in transactions) {
        if (usedTxIds.contains(tx.id)) continue;
        if ((tx.amount - amount).abs() > 0.01) continue;
        final dateDiff = tx.date.difference(date).inDays.abs();
        if (dateDiff > 1) continue;
        var score = 100 - dateDiff * 10;
        if (merchant != null &&
            tx.recipientName.toLowerCase().contains(merchant.toLowerCase())) {
          score += 20;
        }
        if (score > bestScore) {
          bestScore = score;
          bestMatch = tx;
        }
      }

      if (bestMatch != null && bestScore >= 80) {
        usedTxIds.add(bestMatch.id);
        matched.add(BankComparisonRow(
          bankRow: row,
          matchedAppTx: bestMatch,
          status: 'matched',
        ));
      } else {
        bankOnly.add(BankComparisonRow(bankRow: row, status: 'bank-only'));
      }
    }

    return {'matched': matched, 'bank-only': bankOnly};
  }

  /// Build a running balance ledger from transactions.
  static List<LedgerEntry> buildLedger(
    List<TransactionModel> transactions,
    double openingBalance,
    String uid,
  ) {
    final sorted = List<TransactionModel>.from(transactions)
      ..sort((a, b) => a.date.compareTo(b.date));
    final entries = <LedgerEntry>[];
    var balance = openingBalance;
    for (final tx in sorted) {
      double? debit;
      double? credit;
      if (tx.senderId == uid) {
        // `netExpense`: what left the account, with the tax charged on the
        // purchase included — the same movement the bank balance records.
        debit = tx.netExpense;
        balance -= debit;
      } else if (tx.recipientId == uid) {
        // The credit is what LANDED: the Tax field holds the TDS withheld
        // from the income, so the gross amount would leave the ledger's
        // running balance above the app's own bank balance by exactly the
        // tax withheld on the income rows.
        credit = tx.netIncome;
        balance += credit;
      }
      entries.add(LedgerEntry(
        date: tx.date,
        description: tx.recipientName.isNotEmpty ? tx.recipientName : (tx.note ?? 'Transaction'),
        category: tx.category ?? 'Uncategorized',
        debit: debit,
        credit: credit,
        runningBalance: balance,
        transactionId: tx.id,
      ));
    }
    return entries;
  }

  /// Export ledger to CSV string.
  static String exportLedgerCsv(List<LedgerEntry> entries) {
    final rows = <List<dynamic>>[
      ['Date', 'Description', 'Category', 'Debit', 'Credit', 'Running Balance'],
      ...entries.map((e) => [
            e.date.toLocal().toIso8601String().substring(0, 10),
            e.description,
            e.category,
            e.debit?.toStringAsFixed(2) ?? '',
            e.credit?.toStringAsFixed(2) ?? '',
            e.runningBalance.toStringAsFixed(2),
          ]),
    ];
    return const ListToCsvConverter().convert(rows);
  }

  /// Parses a bank row into a signed amount, matching the app's convention
  /// (expense negative, income positive).
  ///
  /// Bank exports come in two shapes: a single Amount cell that carries the
  /// direction in a DR/CR suffix, or separate Debit and Credit columns. Both
  /// are handled, because comparing magnitudes instead of signs reports an
  /// app income as reconciled with a bank debit of the same value.
  static double? _parseBankAmount(List<dynamic> row, Map<String, int> columnMap) {
    double? valueAt(String key) {
      final idx = columnMap[key];
      if (idx == null || idx >= row.length) return null;
      final cell = row[idx].toString();
      final cleaned = cell.replaceAll(RegExp(r'[^0-9.-]'), '');
      return double.tryParse(cleaned);
    }

    final debit = valueAt('debit');
    final credit = valueAt('credit');
    if (debit != null || credit != null) {
      final d = debit == null || debit == 0 ? 0.0 : -debit.abs();
      final c = credit == null ? 0.0 : credit.abs();
      final combined = d + c;
      if (combined != 0) return combined;
    }

    final amount = valueAt('amount');
    if (amount == null) return null;

    final raw = row[columnMap['amount']!].toString();
    final lower = raw.toLowerCase();
    final isAccountingNegative = raw.contains('(') && raw.contains(')');
    final isDebit = RegExp(
      r'\b(dr|debit|withdrawn|sent|deducted|paid)\b',
    ).hasMatch(lower);
    final isCredit = RegExp(
      r'\b(cr|credit|deposit|received|credited|refund)\b',
    ).hasMatch(lower);

    var signed = isAccountingNegative ? -amount.abs() : amount;
    if (isDebit) signed = -signed.abs();
    if (isCredit) signed = signed.abs();
    return signed;
  }

  static DateTime? _parseBankDate(List<dynamic> row, int idx) {
    if (idx >= row.length) return null;
    final raw = row[idx].toString().trim();
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    final parts = raw.split(RegExp(r'[/\-]'));
    if (parts.length == 3) {
      final day = int.tryParse(parts[0]);
      final month = int.tryParse(parts[1]);
      final year = int.tryParse(parts[2]);
      if (day != null && month != null && year != null && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        final y = year < 100 ? 2000 + year : year;
        return DateTime(y, month, day);
      }
    }
    return null;
  }

  static String? _parseBankString(List<dynamic> row, int idx) {
    if (idx >= row.length) return null;
    final raw = row[idx].toString().trim();
    return raw.isEmpty ? null : raw;
  }
}
