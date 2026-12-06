import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Controllers/subscription_controller.dart';

/// The subscription doc stream is the ONLY thing that keeps `isPro` true.
/// When it breaks — a revoked permission, a dropped connection, an expired
/// session — the controller must drop the entitlement state instead of
/// leaving the user with Pro features the server no longer grants.
///
/// The earlier version of this file asserted `expect(true, isTrue)`: it named
/// the behaviour and checked nothing.
void main() {
  /// A controller holding a live entitlement, as it looks after a successful
  /// subscription read.
  SubscriptionController subscribedController() {
    final controller = SubscriptionController();
    controller.subscriptionStatus.value = SubscriptionStatus.pro;
    controller.expiryDate.value = DateTime.now().add(const Duration(days: 30));
    controller.trialEndDate.value = DateTime.now().add(const Duration(days: 7));
    controller.trialUsed.value = true;
    controller.isAdmin.value = true;
    controller.planType.value = 'Yearly';
    return controller;
  }

  group('Subscription polling errors', () {
    test('a stream error drops the entitlement instead of keeping it', () {
      final controller = subscribedController();
      expect(controller.isPro, isTrue, reason: 'precondition');

      controller.handleSubscriptionStreamError(
        Exception('PERMISSION_DENIED: missing or insufficient permissions'),
      );

      expect(controller.subscriptionStatus.value, SubscriptionStatus.free);
      expect(controller.expiryDate.value, isNull);
      expect(controller.trialEndDate.value, isNull);
      expect(controller.trialUsed.value, isFalse);
      expect(controller.isAdmin.value, isFalse);
      expect(controller.planType.value, isEmpty);
    });

    test('a stream error leaves no Pro and no trial behind', () {
      // `isPro` is `status == pro || isTrial`, and `isTrial` only asks
      // whether `trialEndDate` is in the future — so a reset that forgot the
      // trial would hand the NEXT account on a shared device a live trial.
      final controller = subscribedController();

      controller.handleSubscriptionStreamError(Exception('network error'));

      expect(controller.isPro, isFalse);
      expect(controller.isTrial, isFalse);
      expect(controller.trialActive, isFalse);
      expect(controller.daysLeftInTrial, 0);
    });

    test('a stream error on a controller with no entitlement is harmless', () {
      final controller = SubscriptionController();

      expect(
        () => controller.handleSubscriptionStreamError(Exception('network error')),
        returnsNormally,
      );
      expect(controller.subscriptionStatus.value, SubscriptionStatus.free);
    });
  });
}
