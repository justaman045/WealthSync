import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Architecture contracts that fail *silently* when broken.
///
/// None of the mismatches below produce a Dart compile error. They produce an
/// app that starts and then misbehaves in ways that are hard to trace back:
///
///   * an eager `InAppPurchase.instance` opens a Play Billing connection in
///     the constructor, and `Get.put(IapService())` runs at startup — so every
///     launch on a device without Play Billing raised an unhandled
///     `PlatformException`, a false startup crash;
///   * a phase-1 service that opens a bare `.snapshots()` listener reads
///     `app_config` before the user is signed in, which Firestore denies — the
///     listener then sits denied for the whole session;
///   * registering `BudgetController` before `TransactionController` crashes
///     the app on sign-in, because `BudgetController.init` calls
///     `Get.find<TransactionController>()`, and GetX throws when the
///     dependency is not registered yet;
///   * a screen opening its own listener on the transactions collection
///     doubles the Firestore read cost of every screen and, on web, can trip
///     the JS SDK's WatchChangeAggregator assertion.
///
/// `test/firestore_indexes_test.dart` and `test/platform_contract_test.dart`
/// are the same idea for the index set and the native hosts.
void main() {
  late String mainSource;
  late String iapSource;
  late String featureFlagSource;
  late String paymentConfigSource;
  late List<File> libFiles;

  setUpAll(() {
    mainSource = File('lib/main.dart').readAsStringSync();
    iapSource = File('lib/Services/iap_service.dart').readAsStringSync();
    featureFlagSource =
        File('lib/Services/feature_flag_service.dart').readAsStringSync();
    paymentConfigSource =
        File('lib/Services/payment_config_service.dart').readAsStringSync();
    libFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
  });

  /// Every `Get.put(X())` in the source, in order.
  List<String> registrations(String source) => RegExp(
        r'Get\.put\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\(',
      ).allMatches(source).map((m) => m.group(1)!).toList();

  group('the in-app purchase handle', () {
    test('it stays lazy', () {
      // `InAppPurchase.instance` is a side-effecting handle: it registers the
      // platform implementation, whose constructor opens a Play Billing
      // connection. An eager field initializer touches it the moment the
      // service is constructed — and `Get.put(IapService())` runs at startup.
      expect(
        iapSource,
        contains('late final InAppPurchase _iap'),
        reason: 'the IAP handle must stay `late final` so the store is only '
            'touched from init() and the purchase calls',
      );
    });

    test('it is not an eager field', () {
      expect(
        RegExp(r'(?<!late )final\s+InAppPurchase\s+_iap').hasMatch(iapSource),
        isFalse,
        reason: 'an eager `final InAppPurchase _iap = ...` opens a Play '
            'Billing connection in the constructor',
      );
    });

    test('the handle is still the real one', () {
      expect(iapSource, contains('InAppPurchase.instance'));
    });

    test('the service is registered at startup', () {
      // If it stopped being registered at startup, the lazy handle would no
      // longer be the thing that protects the launch path.
      expect(mainSource, contains('Get.put(IapService())'));
    });
  });

  group('the phase-1 services', () {
    test('the feature-flag service subscribes through the auth gate', () {
      expect(featureFlagSource, contains('auth_gated_listener.dart'));
      expect(
        featureFlagSource,
        contains('AuthGatedListener'),
        reason: 'the service must own an AuthGatedListener',
      );
      expect(
        featureFlagSource,
        contains('.start('),
        reason: 'the listener must be started through the gate',
      );
    });

    test('the payment-config service subscribes through the auth gate', () {
      expect(paymentConfigSource, contains('auth_gated_listener.dart'));
      expect(paymentConfigSource, contains('AuthGatedListener'));
      expect(paymentConfigSource, contains('.start('));
    });

    test('the snapshot call sits inside the gated factory', () {
      // The gate creates the stream AFTER authentication. A `.snapshots()`
      // outside the `factory:` closure is read before sign-in and denied.
      for (final source in [featureFlagSource, paymentConfigSource]) {
        final startIndex = source.indexOf('.start(');
        expect(startIndex, isNot(-1), reason: 'no gated start() found');

        final factoryIndex = source.indexOf('factory:', startIndex);
        expect(factoryIndex, isNot(-1), reason: 'no factory: argument found');

        // Search from the factory onwards: the doc comments above it also
        // mention `.snapshots()`, and matching one of those would make this
        // check pass for the wrong reason.
        final snapshotsIndex = source.indexOf('.snapshots(', factoryIndex);
        expect(
          snapshotsIndex,
          greaterThan(factoryIndex),
          reason: 'the snapshots() call must live inside the factory closure, '
              'so it is created only once the user is signed in',
        );
      }
    });

    test('the web polling starts only after sign-in', () {
      // The web path polls instead of listening, and the poll is started
      // from the authenticated branch of the auth handler.
      final handlerIndex = mainSource.indexOf('void _handleAuthChange(');
      expect(handlerIndex, isNot(-1), reason: 'no auth handler found');

      for (final service in [
        'PaymentConfigService',
        'FeatureFlagService',
      ]) {
        final pollIndex = mainSource.indexOf('$service.to.startPolling()');
        expect(
          pollIndex,
          greaterThan(handlerIndex),
          reason: '$service must not poll before the user is signed in',
        );
      }
    });
  });

  group('the two-phase controller registration', () {
    test('the phase-2 controllers are all registered', () {
      final registered = registrations(mainSource);

      const phaseTwo = [
        'TransactionController',
        'ProfileController',
        'AnalyticsController',
        'BudgetController',
        'GoalsController',
        'EmergencyFundService',
        'LoanController',
        'ChallengesController',
        'LentMoneyController',
        'RecurringPaymentController',
      ];

      for (final name in phaseTwo) {
        expect(
          registered,
          contains(name),
          reason: '$name is never registered',
        );
      }
    });

    test('the phase-2 controllers are registered in the documented order', () {
      final registered = registrations(mainSource);

      const order = [
        'TransactionController',
        'ProfileController',
        'AnalyticsController',
        'BudgetController',
        'GoalsController',
        'EmergencyFundService',
        'LoanController',
        'ChallengesController',
        'LentMoneyController',
        'RecurringPaymentController',
      ];

      final positions = order.map((name) => registered.indexOf(name)).toList();

      for (var i = 0; i < order.length; i++) {
        expect(
          positions[i],
          isNot(-1),
          reason: '${order[i]} is never registered',
        );
      }

      for (var i = 1; i < positions.length; i++) {
        expect(
          positions[i],
          greaterThan(positions[i - 1]),
          reason: '${order[i]} must be registered after ${order[i - 1]} — '
              'the order is not cosmetic: the later controllers resolve the '
              'earlier ones with Get.find() in their init',
        );
      }
    });

    test('the transaction controller comes before the controllers that '
        'resolve it', () {
      final registered = registrations(mainSource);

      // `AnalyticsController.init` and `BudgetController.init` both call
      // `Get.find<TransactionController>()`. Registering either of them in
      // phase 1 crashes the app on sign-in with "not found" from GetX.
      final tx = registered.indexOf('TransactionController');
      expect(tx, isNot(-1));

      for (final dependent in [
        'AnalyticsController',
        'BudgetController',
      ]) {
        expect(
          registered.indexOf(dependent),
          greaterThan(tx),
          reason: '$dependent resolves TransactionController in its init',
        );
      }
    });

    test('the goals controller comes before the emergency-fund service', () {
      final registered = registrations(mainSource);

      expect(
        registered.indexOf('EmergencyFundService'),
        greaterThan(registered.indexOf('GoalsController')),
        reason: 'the emergency fund reads GoalsController in onInit',
      );
    });

    test('no phase-2 controller is registered before the auth handler', () {
      // Phase 1 runs before login. A phase-2 controller registered there
      // would open its Firestore listener while nobody is signed in.
      final handlerIndex = mainSource.indexOf('void _handleAuthChange(');
      expect(handlerIndex, isNot(-1), reason: 'no auth handler found');

      final phaseOne = mainSource.substring(0, handlerIndex);
      final phaseOneRegistrations = registrations(phaseOne);

      for (final name in const [
        'TransactionController',
        'ProfileController',
        'AnalyticsController',
        'BudgetController',
        'GoalsController',
        'EmergencyFundService',
        'LoanController',
        'ChallengesController',
        'LentMoneyController',
        'RecurringPaymentController',
      ]) {
        expect(
          phaseOneRegistrations,
          isNot(contains(name)),
          reason: '$name must not be registered in phase 1',
        );
      }
    });

    test('the phase-1 services are registered', () {
      final registered = registrations(mainSource);

      for (final name in const [
        'ThemeController',
        'PrivacyController',
        'CurrencyController',
        'AuthController',
        'SubscriptionController',
        'PaymentConfigService',
        'FeatureFlagService',
        'PerformanceController',
        'ConnectivityController',
        'IapService',
        'BiometricService',
      ]) {
        expect(
          registered,
          contains(name),
          reason: '$name is never registered',
        );
      }
    });
  });

  group('one listener per collection', () {
    /// The files that call [method], excluding the file that DEFINES it.
    ///
    /// [requiredImport] narrows the search to the files that actually reach
    /// the class owning the method — `CategoryService` has a method of the
    /// same name as the repository's, and it is a different listener.
    List<String> callersOf(
      String method, {
      String? definedIn,
      String? requiredImport,
    }) {
      final callers = <String>[];
      for (final file in libFiles) {
        if (definedIn != null && file.path == definedIn) continue;
        final source = file.readAsStringSync();
        if (requiredImport != null && !source.contains(requiredImport)) {
          continue;
        }
        if (source.contains('$method(')) callers.add(file.path);
      }
      return callers;
    }

    test('only the transaction controller opens the transactions listener', () {
      expect(
        callersOf(
          'getTransactionsStream',
          definedIn: 'lib/Repositories/transaction_repository.dart',
          requiredImport:
              'package:money_control/Repositories/transaction_repository.dart',
        ),
        ['lib/Controllers/transaction_controller.dart'],
        reason: 'a second listener on the transactions collection doubles '
            'the read cost of every screen and can trip the web SDK\'s '
            'WatchChangeAggregator assertion',
      );
    });

    test('only the transaction controller opens the categories listener', () {
      expect(
        callersOf(
          'getCategoriesStream',
          definedIn: 'lib/Repositories/transaction_repository.dart',
          requiredImport:
              'package:money_control/Repositories/transaction_repository.dart',
        ),
        ['lib/Controllers/transaction_controller.dart'],
      );
    });

    test('no screen calls a repository stream', () {
      // The repositories expose exactly these stream methods. A screen that
      // calls one opens a second listener the owning controller does not know
      // about — and a repository write path that bypasses the controller
      // loses the controller's cache invalidation.
      const streamMethods = [
        'getTransactionsStream',
        'getCategoriesStream',
        'getEntriesStream',
        'getLoansStream',
        'getChallengesStream',
      ];

      final screens = Directory('lib/Screens')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      for (final file in screens) {
        final source = file.readAsStringSync();

        // Only a screen that actually reaches a repository can call one.
        final importsRepository =
            source.contains('package:money_control/Repositories/');
        if (!importsRepository) continue;

        for (final method in streamMethods) {
          expect(
            source.contains('$method('),
            isFalse,
            reason: '${file.path} calls the repository stream "$method" — the '
                'owning controller already listens',
          );
        }
      }
    });

    test('the recurring service keeps ONE shared Firestore subscription', () {
      // `getPayments()` is called by the controller AND by two screens. The
      // service deliberately keeps a single `snapshots()` subscription and
      // replays the last value to late subscribers — opening one per
      // subscriber would multiply the read cost of every recurring screen.
      final source =
          File('lib/Services/recurring_service.dart').readAsStringSync();

      expect(source, contains('StreamSubscription<List<RecurringPayment>>?'));
      expect(
        RegExp(r'_firestoreSub\s*=\s*_paymentsFromFirestore\(\)')
            .allMatches(source)
            .length,
        1,
        reason: 'the Firestore subscription must be opened in exactly one '
            'place',
      );
      expect(
        source.contains('if (_paymentsController == null)'),
        isTrue,
        reason: 'the shared controller must be created only once',
      );
      expect(
        source.contains('_firestoreSub?.cancel()'),
        isTrue,
        reason: 'the shared subscription must be cancelled on sign-out',
      );
    });

    test('a screen that opens a Firestore stream holds on to it', () {
      // A stream created inside `build()` is a new listener on every
      // rebuild — the screen's read cost grows with every keystroke that
      // triggers a rebuild, and the old listeners are never cancelled.
      final screens = Directory('lib/Screens')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      for (final file in screens) {
        final source = file.readAsStringSync();
        if (!source.contains('.snapshots(')) continue;

        final cached = source.contains('??=');
        final held = source.contains('StreamSubscription');
        expect(
          cached || held,
          isTrue,
          reason: '${file.path} opens a Firestore stream but neither caches '
              'it in a field nor holds the subscription — it must not create '
              'a new listener on every rebuild',
        );
      }
    });
  });

  group('the wealth dashboard', () {
    late String wealthBuilderSource;

    setUpAll(() {
      wealthBuilderSource =
          File('lib/Screens/wealth_builder.dart').readAsStringSync();
    });

    test('it listens to the portfolio stream', () {
      expect(
        wealthBuilderSource,
        contains('WealthService.streamPortfolio()'),
        reason: 'the dashboard must react to the portfolio stream, not poll '
            'for it',
      );
    });

    test('it keeps an ever worker on the transaction list', () {
      // The transaction-derived wealth values (balance, insights, targets)
      // only stay reactive if the worker re-runs them when the list changes.
      expect(
        wealthBuilderSource,
        contains('ever('),
        reason: 'the wealth values are transaction-derived and must rebuild '
            'when the transactions change',
      );
    });

    test('it cancels the worker and the subscription on dispose', () {
      expect(wealthBuilderSource, contains('_txWorker?.dispose()'));
      expect(wealthBuilderSource, contains('_portfolioSub?.cancel()'));
    });
  });

  group('the money basis', () {
    test('the portfolio total excludes the insurance sum assured', () {
      final wealthData =
          File('lib/Models/wealth_data.dart').readAsStringSync();

      final totalAssets = wealthData.substring(
        wealthData.indexOf('double get totalAssets'),
        wealthData.indexOf('double get totalLiabilities'),
      );

      expect(
        totalAssets,
        isNot(contains('insurance')),
        reason: 'the sum assured is a coverage figure, not money the user '
            'owns — counting it inflates Net worth by the policy value',
      );
    });
  });
}
