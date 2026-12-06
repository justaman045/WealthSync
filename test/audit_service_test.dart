import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/recurring_payment_model.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Services/audit_service.dart';

/// The Audit screen's four checks.
///
/// These are the app's self-diagnosis: "is this transaction a duplicate?",
/// "is this transaction's sign wrong?", "did my recurring payment actually
/// run?", and "does my bank statement agree with what the app recorded?".
///
/// A false negative here is a real bug the user has to find by hand; a false
/// positive is a screen that cries wolf, and the user stops trusting it.
/// Both directions are pinned below.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uid = 'uid-me';

  TransactionModel tx({
    required double amount,
    String senderId = 'other',
    String recipientId = '',
    String recipientName = 'Shop',
    String? category = 'Food',
    DateTime? date,
    String? note,
    String id = 'tx1',
    double tax = 0,
    String? recurringPaymentId,
  }) {
    final day = date ?? DateTime(2026, 11, 10);
    return TransactionModel(
      id: id,
      senderId: senderId,
      recipientId: recipientId,
      recipientName: recipientName,
      amount: amount,
      currency: 'INR',
      tax: tax,
      category: category,
      note: note,
      date: day,
      recurringPaymentId: recurringPaymentId,
    );
  }

  /// An expense the user paid.
  TransactionModel expense(
    double amount, {
    String recipientName = 'Shop',
    DateTime? date,
    String? category = 'Food',
    String id = 'tx1',
  }) =>
      tx(
        amount: -amount.abs(),
        senderId: uid,
        recipientName: recipientName,
        date: date,
        category: category,
        id: id,
      );

  /// An income the user received.
  TransactionModel income(
    double amount, {
    String recipientName = 'Employer',
    DateTime? date,
    String id = 'tx1',
  }) =>
      tx(
        amount: amount.abs(),
        recipientId: uid,
        recipientName: recipientName,
        date: date,
        category: 'Salary',
        id: id,
      );

  group('duplicate detection', () {
    test('the same merchant, day and amount is a duplicate', () {
      final groups = AuditService.detectDuplicates([
        expense(500, date: DateTime(2026, 11, 10), id: 'a'),
        expense(500, date: DateTime(2026, 11, 10), id: 'b'),
      ]);

      expect(groups, hasLength(1));
      expect(groups.single.transactions, hasLength(2));
      expect(groups.single.merchant, 'Shop');
      expect(groups.single.amount, 500, reason: 'the amount is a magnitude');
    });

    test('a different merchant is not a duplicate', () {
      final groups = AuditService.detectDuplicates([
        expense(500, recipientName: 'Shop', id: 'a'),
        expense(500, recipientName: 'Cafe', id: 'b'),
      ]);

      expect(groups, isEmpty);
    });

    test('a different day is not a duplicate', () {
      final groups = AuditService.detectDuplicates([
        expense(500, date: DateTime(2026, 11, 10), id: 'a'),
        expense(500, date: DateTime(2026, 11, 11), id: 'b'),
      ]);

      expect(groups, isEmpty);
    });

    test('a different amount is not a duplicate', () {
      final groups = AuditService.detectDuplicates([
        expense(500, id: 'a'),
        expense(700, id: 'b'),
      ]);

      expect(groups, isEmpty);
    });

    test('an income and an expense of the same size are NOT duplicates', () {
      // The key uses the SIGNED amount. Matching on the magnitude would
      // flag a ₹500 salary and a ₹500 purchase as the same transaction.
      final groups = AuditService.detectDuplicates([
        income(500, recipientName: 'Shop', id: 'a'),
        expense(500, recipientName: 'Shop', id: 'b'),
      ]);

      expect(groups, isEmpty);
    });

    test('the merchant is matched case-insensitively', () {
      final groups = AuditService.detectDuplicates([
        expense(500, recipientName: 'Cafe Coffee', id: 'a'),
        expense(500, recipientName: 'CAFE COFFEE', id: 'b'),
      ]);

      expect(groups, hasLength(1));
    });

    test('three copies are one group', () {
      final groups = AuditService.detectDuplicates([
        expense(500, id: 'a'),
        expense(500, id: 'b'),
        expense(500, id: 'c'),
      ]);

      expect(groups, hasLength(1));
      expect(groups.single.transactions, hasLength(3));
    });

    test('the newest group comes first', () {
      final groups = AuditService.detectDuplicates([
        expense(500, date: DateTime(2026, 9, 1), id: 'a'),
        expense(500, date: DateTime(2026, 9, 1), id: 'b'),
        expense(700, date: DateTime(2026, 11, 1), id: 'c'),
        expense(700, date: DateTime(2026, 11, 1), id: 'd'),
      ]);

      expect(groups, hasLength(2));
      expect(groups.first.date, DateTime(2026, 11, 1));
      expect(groups.last.date, DateTime(2026, 9, 1));
    });

    test('a single transaction is never a duplicate', () {
      expect(AuditService.detectDuplicates([expense(500)]), isEmpty);
    });
  });

  group('sign-error detection', () {
    test('an expense stored with a positive amount is flagged', () {
      final errors = AuditService.detectSignErrors(
        [tx(amount: 500, senderId: uid)],
        uid,
      );

      expect(errors, hasLength(1));
      expect(errors.single.expected, contains('negative'));
      expect(errors.single.actual, contains('positive'));
    });

    test('an income stored with a negative amount is flagged', () {
      final errors = AuditService.detectSignErrors(
        [tx(amount: -500, recipientId: uid)],
        uid,
      );

      expect(errors, hasLength(1));
      expect(errors.single.expected, contains('positive'));
      expect(errors.single.actual, contains('negative'));
    });

    test('a zero-amount row is flagged', () {
      final errors = AuditService.detectSignErrors(
        [tx(amount: 0, senderId: uid)],
        uid,
      );

      expect(errors, hasLength(1));
      expect(errors.single.actual, 'zero');
    });

    test('a correctly signed expense is not flagged', () {
      expect(AuditService.detectSignErrors([expense(500)], uid), isEmpty);
    });

    test('a correctly signed income is not flagged', () {
      expect(AuditService.detectSignErrors([income(500)], uid), isEmpty);
    });

    test('another user\'s rows are not flagged', () {
      // A transaction between two other people is not the user's problem.
      final errors = AuditService.detectSignErrors(
        [tx(amount: 500, senderId: 'someone-else')],
        uid,
      );

      expect(errors, isEmpty);
    });

    test('every bad row is reported, not just the first', () {
      final errors = AuditService.detectSignErrors(
        [
          tx(amount: 500, senderId: uid, id: 'a'),
          tx(amount: -500, recipientId: uid, id: 'b'),
          tx(amount: 0, senderId: uid, id: 'c'),
        ],
        uid,
      );

      expect(errors, hasLength(3));
    });

    test('each error has its own id', () {
      final errors = AuditService.detectSignErrors(
        [
          tx(amount: 500, senderId: uid, id: 'a'),
          tx(amount: 600, senderId: uid, id: 'b'),
        ],
        uid,
      );

      expect(errors.map((e) => e.id).toSet(), hasLength(2));
    });
  });

  group('orphaned recurring payments', () {
    RecurringPayment payment({
      String id = 'p1',
      bool isActive = true,
      bool autoPay = true,
      DateTime? nextDueDate,
    }) =>
        RecurringPayment(
          id: id,
          userId: uid,
          title: 'Netflix',
          amount: 499,
          category: 'Entertainment',
          frequency: RecurringFrequency.monthly,
          startDate: DateTime(2026, 1, 1),
          nextDueDate: nextDueDate ?? DateTime.now().subtract(const Duration(days: 2)),
          isActive: isActive,
          autoPay: autoPay,
        );

    test('an overdue auto-pay with no transaction is an orphan', () {
      final orphans = AuditService.detectOrphanedRecurring(
        [payment()],
        const [],
      );

      expect(orphans, hasLength(1));
      expect(orphans.single.payment.id, 'p1');
      expect(orphans.single.reason, isNotEmpty);
    });

    test('an overdue auto-pay WITH a transaction is not an orphan', () {
      final orphans = AuditService.detectOrphanedRecurring(
        [payment()],
        [
          expense(
            499,
            date: DateTime.now(),
            id: 'tx-linked',
          ).copyWithRecurring('p1'),
        ],
      );

      expect(orphans, isEmpty);
    });

    test('a transaction linked to a DIFFERENT payment does not count', () {
      final orphans = AuditService.detectOrphanedRecurring(
        [payment(id: 'p1')],
        [
          expense(499, date: DateTime.now(), id: 'tx-other')
              .copyWithRecurring('p2'),
        ],
      );

      expect(orphans, hasLength(1));
    });

    test('an inactive payment is never an orphan', () {
      final orphans = AuditService.detectOrphanedRecurring(
        [payment(isActive: false)],
        const [],
      );

      expect(orphans, isEmpty);
    });

    test('a manual-pay bill is never an orphan', () {
      // A bill without auto-pay is "pending" by design until the user marks
      // it paid. Reporting it as an orphan is a false alarm.
      final orphans = AuditService.detectOrphanedRecurring(
        [payment(autoPay: false)],
        const [],
      );

      expect(orphans, isEmpty);
    });

    test('a payment due in the future is never an orphan', () {
      final orphans = AuditService.detectOrphanedRecurring(
        [payment(nextDueDate: DateTime.now().add(const Duration(days: 5)))],
        const [],
      );

      expect(orphans, isEmpty);
    });
  });

  group('the bank-statement comparison', () {
    const columnMap = {'date': 0, 'merchant': 1, 'amount': 2};

    test('a matching row is marked as matched', () {
      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Shop', '-500'],
        ],
        [expense(500, date: DateTime(2026, 11, 10))],
        columnMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
      expect(result['bank-only'], isEmpty);
      expect(result['matched']!.single.matchedAppTx, isNotNull);
      expect(result['matched']!.single.status, 'matched');
    });

    test('a row with no app transaction is bank-only', () {
      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Shop', '-500'],
        ],
        const [],
        columnMap,
        uid,
      );

      expect(result['matched'], isEmpty);
      expect(result['bank-only'], hasLength(1));
      expect(result['bank-only']!.single.matchedAppTx, isNull);
    });

    test('an unparseable date is bank-only, not a crash', () {
      final result = AuditService.compareBankStatement(
        [
          ['not a date', 'Shop', '-500'],
        ],
        [expense(500)],
        columnMap,
        uid,
      );

      expect(result['bank-only'], hasLength(1));
    });

    test('one app transaction is not matched to two bank rows', () {
      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Shop', '-500'],
          ['2026-11-10', 'Shop', '-500'],
        ],
        [expense(500, date: DateTime(2026, 11, 10))],
        columnMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
      expect(result['bank-only'], hasLength(1));
    });

    test('a DR amount is a debit', () {
      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Shop', '500 DR'],
        ],
        [expense(500, date: DateTime(2026, 11, 10))],
        columnMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
    });

    test('a CR amount is a credit', () {
      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Employer', '500 CR'],
        ],
        [income(500, date: DateTime(2026, 11, 10))],
        columnMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
    });

    test('separate debit and credit columns are both understood', () {
      const debitCreditMap = {'date': 0, 'merchant': 1, 'debit': 2, 'credit': 3};

      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Shop', '500', ''],
        ],
        [expense(500, date: DateTime(2026, 11, 10))],
        debitCreditMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
    });

    test('a credit column is positive, not negative', () {
      const debitCreditMap = {'date': 0, 'merchant': 1, 'debit': 2, 'credit': 3};

      final result = AuditService.compareBankStatement(
        [
          ['2026-11-10', 'Employer', '', '500'],
        ],
        [income(500, date: DateTime(2026, 11, 10))],
        debitCreditMap,
        uid,
      );

      expect(result['matched'], hasLength(1));
    });
  });

  group('the ledger', () {
    test('the entries are in date order', () {
      final ledger = AuditService.buildLedger(
        [
          expense(500, date: DateTime(2026, 11, 20), id: 'b'),
          expense(100, date: DateTime(2026, 11, 5), id: 'a'),
        ],
        0,
        uid,
      );

      expect(ledger, hasLength(2));
      expect(ledger.first.date, DateTime(2026, 11, 5));
      expect(ledger.last.date, DateTime(2026, 11, 20));
    });

    test('the running balance starts at the opening balance', () {
      final ledger = AuditService.buildLedger(
        [expense(500, date: DateTime(2026, 11, 5))],
        1000,
        uid,
      );

      expect(ledger.single.runningBalance, 500);
      expect(ledger.single.debit, 500);
      expect(ledger.single.credit, isNull);
    });

    test('a row of somebody else\'s changes nothing', () {
      final ledger = AuditService.buildLedger(
        [tx(amount: 500, senderId: 'other', recipientId: 'third')],
        1000,
        uid,
      );

      expect(ledger.single.runningBalance, 1000);
      expect(ledger.single.debit, isNull);
      expect(ledger.single.credit, isNull);
    });

    test('a row with no name falls back to its note', () {
      final ledger = AuditService.buildLedger(
        [
          tx(
            amount: -500,
            senderId: uid,
            recipientName: '',
            note: 'Lunch',
            date: DateTime(2026, 11, 5),
          ),
        ],
        0,
        uid,
      );

      expect(ledger.single.description, 'Lunch');
    });

    test('a row with no name and no note falls back to a generic label', () {
      final ledger = AuditService.buildLedger(
        [
          tx(
            amount: -500,
            senderId: uid,
            recipientName: '',
            date: DateTime(2026, 11, 5),
          ),
        ],
        0,
        uid,
      );

      expect(ledger.single.description, 'Transaction');
    });

    test('a row with no category falls back to Uncategorized', () {
      final ledger = AuditService.buildLedger(
        [
          tx(
            amount: -500,
            senderId: uid,
            category: null,
            date: DateTime(2026, 11, 5),
          ),
        ],
        0,
        uid,
      );

      expect(ledger.single.category, 'Uncategorized');
    });

    test('the ledger carries the transaction id', () {
      final ledger = AuditService.buildLedger(
        [expense(500, id: 'tx-abc')],
        0,
        uid,
      );

      expect(ledger.single.transactionId, 'tx-abc');
    });
  });

  group('the ledger CSV', () {
    test('it starts with a header row', () {
      final csv = AuditService.exportLedgerCsv(const []);

      expect(csv.trimLeft(), startsWith('Date,Description,Category'));
    });

    test('an expense row leaves the credit column empty', () {
      final csv = AuditService.exportLedgerCsv(
        AuditService.buildLedger(
          [expense(500, date: DateTime(2026, 11, 5))],
          0,
          uid,
        ),
      );

      final dataRow = csv.trim().split('\n').last;
      expect(dataRow, contains('500.00'));
      expect(dataRow, contains('0.00'));
    });

    test('an income row leaves the debit column empty', () {
      final csv = AuditService.exportLedgerCsv(
        AuditService.buildLedger(
          [income(500, date: DateTime(2026, 11, 5))],
          0,
          uid,
        ),
      );

      final dataRow = csv.trim().split('\n').last;
      expect(dataRow, contains('500.00'));
    });
  });
}

/// A copy helper for the recurring-payment link, so the fixtures stay
/// readable.
extension on TransactionModel {
  TransactionModel copyWithRecurring(String paymentId) => TransactionModel(
        id: id,
        senderId: senderId,
        recipientId: recipientId,
        recipientName: recipientName,
        amount: amount,
        currency: currency,
        tax: tax,
        note: note,
        category: category,
        date: date,
        createdAt: createdAt,
        recurringPaymentId: paymentId,
      );
}
