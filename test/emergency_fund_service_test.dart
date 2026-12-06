import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Services/emergency_fund_service.dart';
import 'package:money_control/Services/income_settings.dart';
import 'package:money_control/Utils/wealth_math.dart';

/// The emergency fund's target is **6 × expected monthly income**.
///
/// That target is the whole product decision: it is what the goal is created
/// with, what the daily limit reserves against, and what the progress bar
/// measures against. The multiplier and the "no income → no target" rule used
/// to live inside a method that also read auth, read the income settings and
/// called into the income maths, so nothing could pin them.
///
/// A target of 0 is not a small target — it is "no target". The service then
/// refuses to offer the fund at all, and a goal created with target 0 is
/// instantly complete. So the zero cases are the ones that matter most.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uid = 'uid-me';

  late EmergencyFundService service;

  setUp(() {
    service = EmergencyFundService();
    EmergencyFundService.uidOverride = () => uid;
    IncomeSettings.mode.value = IncomeMode.autoBlend;
    IncomeSettings.manualMonthly.value = 0.0;
  });

  tearDown(() {
    EmergencyFundService.resetForTest();
    IncomeSettings.mode.value = IncomeMode.autoBlend;
    IncomeSettings.manualMonthly.value = 0.0;
  });

  /// An income row that landed in the account.
  TransactionModel income(double amount, {DateTime? date}) {
    final day = date ?? DateTime.now().subtract(const Duration(days: 2));
    return TransactionModel(
      id: 'in-${day.millisecondsSinceEpoch}-$amount',
      senderId: '',
      recipientId: uid,
      recipientName: 'Employer',
      amount: amount,
      currency: 'INR',
      tax: 0,
      category: 'Salary',
      date: day,
    );
  }

  /// An expense row that left the account.
  TransactionModel expense(double amount, {DateTime? date}) {
    final day = date ?? DateTime.now().subtract(const Duration(days: 2));
    return TransactionModel(
      id: 'out-${day.millisecondsSinceEpoch}-$amount',
      senderId: uid,
      recipientId: '',
      recipientName: 'Shop',
      amount: -amount.abs(),
      currency: 'INR',
      tax: 0,
      category: 'Food',
      date: day,
    );
  }

  group('the manual-income target', () {
    test('the target is six times the manual monthly income', () {
      IncomeSettings.mode.value = IncomeMode.manual;
      IncomeSettings.manualMonthly.value = 50000;

      expect(
        service.getTargetAmount(allTx: const []),
        300000,
        reason: 'six months of expenses',
      );
    });

    test('a target of zero income is zero', () {
      IncomeSettings.mode.value = IncomeMode.manual;
      IncomeSettings.manualMonthly.value = 0;

      expect(service.getTargetAmount(allTx: const []), 0);
    });
  });

  group('the no-income target', () {
    test('no income at all gives no target', () {
      // Neither a manual income nor any income transactions.
      expect(
        service.getTargetAmount(allTx: const []),
        0,
        reason: 'a target of 0 means "no target" — the fund is not offered '
            'and a goal with target 0 is instantly complete',
      );
    });

    test('expenses alone give no target', () {
      expect(
        service.getTargetAmount(allTx: [expense(50000)]),
        0,
        reason: 'spending is not income',
      );
    });

    test('another user\'s income gives no target', () {
      final theirs = TransactionModel(
        id: 'theirs',
        senderId: '',
        recipientId: 'uid-someone-else',
        recipientName: 'Employer',
        amount: 100000,
        currency: 'INR',
        tax: 0,
        category: 'Salary',
        date: DateTime.now().subtract(const Duration(days: 2)),
      );

      expect(service.getTargetAmount(allTx: [theirs]), 0);
    });

    test('a signed-out user gets no target', () {
      IncomeSettings.mode.value = IncomeMode.manual;
      IncomeSettings.manualMonthly.value = 50000;
      EmergencyFundService.uidOverride = () => null;

      expect(
        service.getTargetAmount(allTx: const []),
        0,
        reason: 'a signed-out user has no income to plan for',
      );
    });

    test('manual mode with no manual value falls back to the blend', () {
      // The mode chooser may be set to "manual" before the user has typed an
      // amount. The service must fall back to the detected income rather
      // than report no target.
      IncomeSettings.mode.value = IncomeMode.manual;
      IncomeSettings.manualMonthly.value = 0;

      expect(
        service.getTargetAmount(allTx: [income(20000)]),
        120000,
        reason: '6 × the 20,000 the blend detected',
      );
    });
  });

  group('the auto-blend target', () {
    test('the target is six times this month\'s income', () {
      final target = service.getTargetAmount(allTx: [income(40000)]);

      expect(target, 240000);
    });

    test('the target uses the better of this month and the average', () {
      // Three months of income: 10,000 / 10,000 / 60,000. The average of the
      // months that recorded income is 26,666 but THIS month is 60,000, so
      // the blend takes the larger — and the target is 6 × 60,000.
      //
      // The current month's income is dated the 1st so it is never in the
      // future, whatever day of the month the suite runs on.
      final now = DateTime.now();
      final tx = <TransactionModel>[
        income(10000, date: DateTime(now.year, now.month - 2, 5)),
        income(10000, date: DateTime(now.year, now.month - 1, 5)),
        income(60000, date: DateTime(now.year, now.month, 1)),
      ];

      expect(service.getTargetAmount(allTx: tx), 360000);
    });

    test('expenses do not reduce the income-based target', () {
      final target = service.getTargetAmount(
        allTx: [income(40000), expense(30000)],
      );

      expect(
        target,
        240000,
        reason: 'the target is income-based — a big month of spending must '
            'not shrink the safety net the user is building',
      );
    });

    test('future income does not raise the target', () {
      // A salary credited next month is not this month\'s income.
      final now = DateTime.now();
      final future = DateTime(now.year, now.month + 1, 5);

      expect(service.getTargetAmount(allTx: [income(90000, date: future)]), 0);
    });
  });

  group('the salary-window target', () {
    test('the target is six times the salary window', () {
      IncomeSettings.mode.value = IncomeMode.autoSalaryWindow;

      final now = DateTime.now();
      // A salary in the first week of this month, dated the 1st so it is
      // never in the future whatever day of the month the suite runs on.
      final salary = income(
        55000,
        date: DateTime(now.year, now.month, 1),
      );

      expect(service.getTargetAmount(allTx: [salary]), 330000);
    });

    test('an empty salary window falls back to the blend', () {
      IncomeSettings.mode.value = IncomeMode.autoSalaryWindow;

      // The salary landed two months ago — outside this month's first week
      // and outside the last working day of the previous month, so the
      // salary window is empty. The blend still sees the income, so the
      // target is not lost.
      final now = DateTime.now();
      final late = income(45000, date: DateTime(now.year, now.month - 2, 15));

      expect(service.getTargetAmount(allTx: [late]), 270000);
    });
  });

  group('the target is always six times a non-negative income', () {
    test('the target is never negative', () {
      for (final tx in <List<TransactionModel>>[
        const [],
        [income(1000)],
        [expense(1000)],
      ]) {
        expect(service.getTargetAmount(allTx: tx), greaterThanOrEqualTo(0));
      }
    });

    test('a manual income of zero gives no target, not a target of zero',
        () {
      IncomeSettings.mode.value = IncomeMode.manual;
      IncomeSettings.manualMonthly.value = 0;

      expect(service.getTargetAmount(allTx: [income(50000)]), 300000);
    });
  });
}
