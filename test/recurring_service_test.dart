import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/recurring_payment_model.dart';
import 'package:money_control/Services/recurring_service.dart';

/// The recurring-payment date arithmetic.
///
/// This is the code that decides when a bill is next due, and it is the code
/// that decides how many transactions a background worker creates for a bill
/// that has been overdue for a week. Two rules matter:
///
///   * **one cycle, not one day.** The next due date advances by a whole
///     cycle from the reference date, so a bill overdue since the 1st becomes
///     due next month — not tomorrow. Advancing by a day created one
///     auto-payment transaction per day until the bill caught up;
///   * **clamped to the end of the month.** A bill due on the 31st becomes
///     due on the 28th (or the 29th in a leap year), never on the 3rd of
///     March. An unclamped advance drifts every month.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  RecurringPayment payment({
    required RecurringFrequency frequency,
    required DateTime nextDueDate,
    String id = 'p1',
    double amount = 499,
  }) =>
      RecurringPayment(
        id: id,
        userId: 'u1',
        title: 'Netflix',
        amount: amount,
        category: 'Entertainment',
        frequency: frequency,
        startDate: DateTime(2026, 1, 1),
        nextDueDate: nextDueDate,
        isActive: true,
      );

  group('the monthly cycle', () {
    test('a mid-month due date advances one month', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 1, 15),
        ),
      );

      expect(next, DateTime(2026, 2, 15));
    });

    test('a 31st is clamped to the last day of a shorter month', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 1, 31),
        ),
      );

      expect(
        next,
        DateTime(2026, 2, 28),
        reason: 'the 31st has no counterpart in February — it must not '
            'drift into March',
      );
    });

    test('a 31st is clamped to the 29th in a leap February', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2028, 1, 31),
        ),
      );

      expect(next, DateTime(2028, 2, 29));
    });

    test('a 30th is clamped in February', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 1, 30),
        ),
      );

      expect(next, DateTime(2026, 2, 28));
    });

    test('December rolls into January of the next year', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 12, 10),
        ),
      );

      expect(next, DateTime(2027, 1, 10));
    });

    test('a 31st in December rolls into January, not February', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 12, 31),
        ),
      );

      expect(
        next,
        DateTime(2027, 1, 31),
        reason: 'January has 31 days — the day only moves when the TARGET '
            'month is shorter',
      );
    });

    test('a 30th in December rolls into January, not February', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 12, 30),
        ),
      );

      expect(next, DateTime(2027, 1, 30));
    });

    test('the month advances by exactly one, never two', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 3, 10),
        ),
      );

      expect(next.month, 4);
      expect(next.year, 2026);
    });
  });

  group('the weekly cycle', () {
    test('a due date advances seven days', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.weekly,
          nextDueDate: DateTime(2026, 1, 7),
        ),
      );

      expect(next, DateTime(2026, 1, 14));
    });

    test('a weekly due date crosses a month boundary cleanly', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.weekly,
          nextDueDate: DateTime(2026, 1, 28),
        ),
      );

      expect(next, DateTime(2026, 2, 4));
    });

    test('a weekly due date crosses a year boundary cleanly', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.weekly,
          nextDueDate: DateTime(2026, 12, 29),
        ),
      );

      expect(next, DateTime(2027, 1, 5));
    });
  });

  group('the yearly cycle', () {
    test('a due date advances one year', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.yearly,
          nextDueDate: DateTime(2026, 6, 15),
        ),
      );

      expect(next, DateTime(2027, 6, 15));
    });

    test('a 29th of February is clamped in a non-leap year', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.yearly,
          nextDueDate: DateTime(2028, 2, 29),
        ),
      );

      expect(
        next,
        DateTime(2029, 2, 28),
        reason: '2029 has no 29th of February',
      );
    });

    test('a 31st is clamped in a shorter target month', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.yearly,
          nextDueDate: DateTime(2026, 1, 31),
        ),
      );

      expect(next, DateTime(2027, 1, 31));
    });
  });

  group('the reference date', () {
    test('the cycle advances from the reference date, not the stored one', () {
      // The catch-up rule: an overdue bill that was due on the 1st and is
      // being processed on the 20th becomes due NEXT month — not on the 21st,
      // and not on the 1st plus twenty days.
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 1, 1),
        ),
        DateTime(2026, 1, 20),
      );

      expect(
        next,
        DateTime(2026, 2, 20),
        reason: 'one cycle from the reference date — otherwise an overdue '
            'bill creates one transaction per day',
      );
    });

    test('the reference date overrides the stored due date entirely', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 8, 8),
        ),
        DateTime(2026, 3, 15),
      );

      expect(next, DateTime(2026, 4, 15));
    });

    test('without a reference date the stored due date is used', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 8, 8),
        ),
      );

      expect(next, DateTime(2026, 9, 8));
    });

    test('a reference date in a shorter month is clamped too', () {
      final next = RecurringService.advanceDateForTest(
        payment(
          frequency: RecurringFrequency.monthly,
          nextDueDate: DateTime(2026, 1, 31),
        ),
        DateTime(2026, 1, 31),
      );

      expect(next, DateTime(2026, 2, 28));
    });
  });

  group('the money normalisation', () {
    test('an amount is rounded to paisa precision', () {
      // Legacy float garbage must not leak into a new transaction.
      expect(RecurringPayment.roundAmount(10242.621637042335), 10242.62);
      expect(RecurringPayment.roundAmount(499.004), 499.0);
      expect(RecurringPayment.roundAmount(499.994), 499.99);
      expect(RecurringPayment.roundAmount(0.1 + 0.2), 0.3);
    });

    test('a negative amount is rounded the same way', () {
      expect(RecurringPayment.roundAmount(-10242.621637042335), -10242.62);
    });
  });
}
