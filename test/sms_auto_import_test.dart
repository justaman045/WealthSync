import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Screens/Settings/general_settings.dart';
import 'package:money_control/Services/background_worker.dart';
import 'package:money_control/Services/sms_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('autoImportWatermarkKey', () {
    test('formats the per-user prefs key', () {
      expect(
        SmsService.autoImportWatermarkKey('a@b.com'),
        'last_sms_scan_ms_a@b.com',
      );
    });
  });

  group('which imported rows trigger a budget alert', () {
    SmsTransaction row({
      required bool isDebit,
      required String category,
      double amount = 500,
    }) =>
        SmsTransaction(
          sender: 'BANK',
          body: 'txn',
          date: DateTime(2026, 11, 1),
          amount: amount,
          merchant: 'Merchant',
          isDebit: isDebit,
          category: category,
        );

    test('a debit row is checked', () {
      expect(
        SmsService.budgetCategoriesFor([row(isDebit: true, category: 'Food')]),
        {'Food'},
      );
    });

    test('a credit row is never checked', () {
      // A credit is money coming IN — it can never push a category over its
      // spending budget.
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: false, category: 'Salary'),
        ]),
        isEmpty,
      );
    });

    test('the amount sign does not decide — the direction does', () {
      // SmsTransaction.amount is UNSIGNED; the direction lives in `isDebit`
      // and is only applied to the sign at write time. Filtering on
      // `amount < 0` therefore never selected a row, and the budget alert
      // could never fire on a bulk SMS import.
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: true, category: 'Food', amount: 500),
        ]),
        {'Food'},
        reason: 'a debit of a POSITIVE amount is still an expense',
      );
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: false, category: 'Food', amount: 500),
        ]),
        isEmpty,
        reason: 'a credit of a positive amount is not an expense',
      );
    });

    test('the category is canonicalised to the budget document name', () {
      // The budget document id is the category's display name, so an
      // imported "food" has to be checked as "Food" or the budget is not
      // found.
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: true, category: 'food'),
        ]),
        {'Food'},
      );
    });

    test('an empty category is skipped', () {
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: true, category: ''),
        ]),
        isEmpty,
      );
    });

    test('the same category is reported once', () {
      expect(
        SmsService.budgetCategoriesFor([
          row(isDebit: true, category: 'Food'),
          row(isDebit: true, category: 'food'),
          row(isDebit: true, category: 'Food'),
        ]),
        {'Food'},
      );
    });
  });

  group('setAutoImportEnabled', () {
    test('enabling flips the flag and seeds the watermark to ~now', () async {
      SharedPreferences.setMockInitialValues({'user_email': 'auto@test.com'});
      final before = DateTime.now().millisecondsSinceEpoch;

      await SmsService.setAutoImportEnabled(true);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SmsService.autoImportEnabledKey), isTrue);
      final ms = prefs.getInt('last_sms_scan_ms_auto@test.com');
      expect(ms, isNotNull);
      expect(ms, inInclusiveRange(before, DateTime.now().millisecondsSinceEpoch));
    });

    test('re-enabling overwrites the previous watermark (new enable time)',
        () async {
      SharedPreferences.setMockInitialValues({
        'user_email': 'auto@test.com',
        'last_sms_scan_ms_auto@test.com': 987654321,
      });

      await SmsService.setAutoImportEnabled(true);

      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt('last_sms_scan_ms_auto@test.com');
      expect(ms, isNot(987654321));
      expect(ms, greaterThan(987654321));
    });

    test('disabling flips the flag but leaves the watermark untouched',
        () async {
      SharedPreferences.setMockInitialValues({
        'user_email': 'auto@test.com',
        'last_sms_scan_ms_auto@test.com': 123456789,
      });

      await SmsService.setAutoImportEnabled(false);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SmsService.autoImportEnabledKey), isFalse);
      // Turning off never rescans history; the watermark only moves when
      // re-enabled.
      expect(prefs.getInt('last_sms_scan_ms_auto@test.com'), 123456789);
    });

    test('enabling without a known email still flips the flag (no backfill)',
        () async {
      await SmsService.setAutoImportEnabled(true);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SmsService.autoImportEnabledKey), isTrue);
      // No user_email in prefs and no Firebase auth in tests -> no watermark
      // written; the background importer's missing-watermark default (start
      // from now) prevents any historical backfill.
      expect(prefs.getKeys(), contains(SmsService.autoImportEnabledKey));
    });
  });

  group('resolveSmsScanStart', () {
    test('missing watermark (0) starts from now, never epoch', () {
      final now = DateTime(2026, 1, 15, 12);
      expect(resolveSmsScanStart(lastScanMs: 0, now: now), now);
    });

    test('negative watermark is treated as a seed', () {
      final now = DateTime(2026, 2, 1, 9);
      expect(resolveSmsScanStart(lastScanMs: -1, now: now), now);
    });

    test('a stored watermark is honored', () {
      final ms = DateTime(2026, 1, 10, 8, 30).millisecondsSinceEpoch;
      expect(
        resolveSmsScanStart(lastScanMs: ms),
        DateTime.fromMillisecondsSinceEpoch(ms),
      );
    });
  });

  group('nextSmsAutoImportEstimate', () {
    test('null when never scanned', () {
      expect(nextSmsAutoImportEstimate(lastScanMs: 0), isNull);
      expect(nextSmsAutoImportEstimate(lastScanMs: -1), isNull);
    });

    test('projects watermark + scan interval', () {
      final base = DateTime(2026, 1, 10, 8, 30).millisecondsSinceEpoch;
      expect(
        nextSmsAutoImportEstimate(lastScanMs: base),
        DateTime.fromMillisecondsSinceEpoch(base + smsScanInterval.inMilliseconds),
      );
    });

    test('estimate tracks the smsScanInterval const', () {
      expect(smsScanInterval, const Duration(minutes: 15));
    });
  });

  group('formatCountdown', () {
    test('zero renders as 00:00', () {
      expect(formatCountdown(Duration.zero), '00:00');
    });

    test('clamps negative to 00:00', () {
      expect(formatCountdown(const Duration(seconds: -5)), '00:00');
    });

    test('sub-hour renders as mm:ss', () {
      expect(formatCountdown(const Duration(seconds: 61)), '01:01');
      expect(formatCountdown(const Duration(minutes: 14, seconds: 32)), '14:32');
    });

    test('past an hour renders as h:mm:ss', () {
      expect(
        formatCountdown(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '1:02:03',
      );
    });
  });
}