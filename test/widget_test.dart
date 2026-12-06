import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Controllers/subscription_controller.dart';

/// The entitlement write is the one thing an admin does by hand, and it is
/// the one thing the user notices when it is wrong: a grant that expires on
/// March 2 instead of February 29 cuts a month off a paid year.
///
/// These tests drive the REAL [SubscriptionController.approveUpgrade] — the
/// earlier version of this file re-implemented the calendar arithmetic inline
/// and asserted against its own copy, so it could not fail no matter what
/// `approveUpgrade` did.
void main() {
  tearDown(SubscriptionController.resetForTest);

  /// The fields [approveUpgrade] wrote, per email.
  final written = <String, Map<String, dynamic>>{};

  /// Points the controller at an in-memory account and records the write.
  ///
  /// [request] is the pending upgrade request the account holds (null = no
  /// request at all).
  void givenAccount({Map<String, dynamic>? request}) {
    written.clear();
    SubscriptionController.readUpgradeRequestOverride = (email) async => request;
    SubscriptionController.writeUpgradeOverride = (email, fields) async {
      written[email] = fields;
    };
  }

  group('SubscriptionController', () {
    test('SubscriptionStatus enum has expected values', () {
      expect(
        SubscriptionStatus.values.map((e) => e.name).toList(),
        containsAll(['free', 'pending', 'pro']),
      );
    });
  });

  group('approveUpgrade', () {
    test('writes a pro entitlement for the account', () async {
      givenAccount(request: {'requestedPlan': 'Yearly'});
      final controller = SubscriptionController();

      await controller.approveUpgrade('a@b.com');

      final fields = written['a@b.com'];
      expect(fields, isNotNull, reason: 'nothing was written');
      expect(fields!['subscriptionStatus'], 'pro');
      expect(fields['isPro'], isTrue);
      expect(fields['planType'], 'Yearly');
      expect(fields['expiryDate'], isA<Timestamp>());
    });

    test('honours the plan the account requested', () async {
      givenAccount(request: {'requestedPlan': 'Monthly'});
      final controller = SubscriptionController();

      await controller.approveUpgrade('a@b.com');

      expect(written['a@b.com']!['planType'], 'Monthly');
    });

    test('falls back to a monthly plan when there is no request', () async {
      // An admin can approve an account that never requested an upgrade.
      givenAccount();
      final controller = SubscriptionController();

      await controller.approveUpgrade('a@b.com');

      expect(written['a@b.com']!['planType'], 'Monthly');
    });

    test('writes the expiry the pinned calendar arithmetic produces',
        () async {
      givenAccount(request: {'requestedPlan': 'Monthly'});
      final controller = SubscriptionController();

      final before = DateTime.now();
      await controller.approveUpgrade('a@b.com');
      final after = DateTime.now();

      final expiry = (written['a@b.com']!['expiryDate'] as Timestamp).toDate();
      final expectedBefore = SubscriptionController.upgradeExpiry(before, 'Monthly');
      final expectedAfter = SubscriptionController.upgradeExpiry(after, 'Monthly');
      expect(
        expiry == expectedBefore || expiry == expectedAfter,
        isTrue,
        reason: 'the written expiry ($expiry) is neither the expected expiry '
            'before ($expectedBefore) nor after ($expectedAfter) the write',
      );
    });
  });

  group('upgradeExpiry', () {
    test('a monthly grant keeps the day of the month', () {
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2024, 3, 15), 'Monthly'),
        DateTime(2024, 4, 15),
      );
    });

    test('a monthly grant clamps to the last day of a shorter month', () {
      // Jan 31 + 1 month is Feb 29 (2024 is a leap year), NOT Mar 2 — which
      // is what a naive `now.month + 1` overflows to.
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2024, 1, 31), 'Monthly'),
        DateTime(2024, 2, 29),
      );
    });

    test('a monthly grant clamps in a non-leap year too', () {
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2023, 1, 31), 'Monthly'),
        DateTime(2023, 2, 28),
      );
    });

    test('a yearly grant adds twelve months', () {
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2024, 3, 15), 'Yearly'),
        DateTime(2025, 3, 15),
      );
    });

    test('a yearly grant clamps a leap day', () {
      // Feb 29 + 12 months is Feb 28 (2025 is not a leap year).
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2024, 2, 29), 'Yearly'),
        DateTime(2025, 2, 28),
      );
    });

    test('a yearly grant rolls over the year', () {
      expect(
        SubscriptionController.upgradeExpiry(DateTime(2024, 11, 30), 'Yearly'),
        DateTime(2025, 11, 30),
      );
    });
  });
}
