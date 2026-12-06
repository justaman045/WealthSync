import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/iap_service.dart';

/// The in-app purchase service.
///
/// Two contracts matter here:
///
///   * The store must only be TOUCHED when the service is actually used.
///     `InAppPurchase.instance` registers the platform implementation, and on
///     Android that opens a Play Billing connection inside the platform
///     implementation's constructor. A service that grabbed the handle in
///     its constructor opened a billing connection on every app launch, and
///     on a device without Play Billing the connection's rejection was an
///     UNHANDLED asynchronous error — a startup crash on every launch.
////
///   * Only the products this app actually sells may be granted. A purchase
///     for any other id must never complete or activate a plan.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the store handle', () {
    test('is not created by constructing the service', () async {
      final service = IapService();
      expect(service, isNotNull);

      // Give a connection attempt time to fail and surface. If the
      // constructor still touched the store, the rejection would land here
      // as an unhandled asynchronous error and fail the test.
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(service, isNotNull);
    });

    test('the service is a singleton', () {
      expect(identical(IapService(), IapService()), isTrue);
    });

    test('a freshly constructed service is not available yet', () {
      // Availability is only known after [init] has talked to the store — it
      // must never be assumed.
      expect(IapService().isAvailable.value, isFalse);
      expect(IapService().products, isEmpty);
    });
  });

  group('isKnownProduct', () {
    test('accepts the two plans the app sells', () {
      expect(IapService.isKnownProduct(IapService.kMonthlyId), isTrue);
      expect(IapService.isKnownProduct(IapService.kYearlyId), isTrue);
    });

    test('rejects anything else', () {
      // A stale build, a different app, a purchase whose id was tampered
      // with: none of these may ever grant a plan.
      expect(IapService.isKnownProduct('money_control_lifetime'), isFalse);
      expect(IapService.isKnownProduct(''), isFalse);
      expect(IapService.isKnownProduct(null), isFalse);
    });
  });
}
