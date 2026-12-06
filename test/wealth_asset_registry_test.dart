import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Config/wealth_asset_registry.dart';
import 'package:money_control/Models/wealth_data.dart';

/// The wealth asset registry is the single list of every asset type the
/// wealth screen knows about. Four things have to hold for it, or the screen
/// silently loses money:
///
///   * every key is unique — a duplicate key means one asset's card shows
///     another's value;
///   * every descriptor is complete — a missing label renders an empty card,
///     a missing config makes a card that navigates nowhere;
///   * liabilities and coverage cards are NOT in the allocation chart — the
///     allocation percentages are computed from that list, so a liability in
///     it makes the percentages sum over 100%;
///   * `insurance.sumAssured` is NOT an asset. It is a coverage figure, not
///     money the user owns. Including it would inflate Net worth by the
///     sum assured of a life policy, which can be tens of lakhs.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final assets = WealthAssetRegistry.assets;

  group('the registry itself', () {
    test('it is not empty', () {
      expect(assets, isNotEmpty);
    });

    test('every asset key is unique', () {
      final keys = assets.map((a) => a.key).toList();
      final duplicates = keys.toSet().where(
            (k) => keys.where((x) => x == k).length > 1,
          );

      expect(
        duplicates,
        isEmpty,
        reason: 'a duplicate key means one asset card shows another '
            'asset\'s value',
      );
    });

    test('no asset key is empty or padded', () {
      for (final a in assets) {
        expect(a.key, isNotEmpty, reason: '${a.label} has no key');
        expect(a.key.trim(), a.key, reason: '${a.label} has a padded key');
      }
    });

    test('every descriptor is complete', () {
      for (final a in assets) {
        expect(a.label, isNotEmpty, reason: a.key);
        expect(a.shortLabel, isNotEmpty, reason: a.key);
        expect(a.label.trim(), a.label, reason: '${a.key} has a padded label');
        expect(
          a.shortLabel.trim(),
          a.shortLabel,
          reason: '${a.key} has a padded short label',
        );
      }
    });

    test('the short label is shorter than or as long as the label', () {
      // The short label is what fits on the allocation chart. A short label
      // LONGER than the full label is a copy-paste mistake.
      for (final a in assets) {
        expect(
          a.shortLabel.length,
          lessThanOrEqualTo(a.label.length),
          reason: a.key,
        );
      }
    });

    test('the age window is not inverted', () {
      for (final a in assets) {
        expect(
          a.minAge,
          lessThanOrEqualTo(a.maxAge),
          reason: '${a.key} has minAge ${a.minAge} > maxAge ${a.maxAge}',
        );
        expect(a.minAge, greaterThanOrEqualTo(0));
        expect(a.maxAge, lessThanOrEqualTo(120));
      }
    });

    test('a config-backed destination carries a config', () {
      for (final a in assets) {
        if (a.destination != WealthAssetDestination.config) continue;
        expect(
          a.config,
          isNotNull,
          reason: '${a.key} navigates to a config screen but has no config',
        );
      }
    });

    test('a hand-written destination carries no config', () {
      // A config on a hand-written screen is dead weight, and a config on a
      // `none` destination means the card is dead.
      for (final a in assets) {
        if (a.destination == WealthAssetDestination.config) continue;
        expect(
          a.config,
          isNull,
          reason: '${a.key} navigates to ${a.destination} but carries a '
              'config',
        );
      }
    });

    test('a card that is not tappable is read-only', () {
      for (final a in assets) {
        if (a.destination != WealthAssetDestination.none) continue;
        expect(
          a.readOnly,
          isTrue,
          reason: '${a.key} has no destination but is not marked read-only',
        );
      }
    });

    test('every asset belongs to exactly one known group', () {
      for (final a in assets) {
        expect(
          WealthAssetRegistry.groupOrder,
          contains(a.group),
          reason: '${a.key} is in a group the section list does not know',
        );
      }
    });

    test('the group list covers every asset exactly once', () {
      var covered = 0;
      for (final group in WealthAssetRegistry.groupOrder) {
        covered += WealthAssetRegistry.inGroup(group).length;
      }

      expect(
        covered,
        assets.length,
        reason: 'an asset must appear in exactly one Custom Mode section',
      );
    });

    test('every group holds at least one asset', () {
      for (final group in WealthAssetRegistry.groupOrder) {
        expect(
          WealthAssetRegistry.inGroup(group),
          isNotEmpty,
          reason: '$group has no assets — the section would render empty',
        );
      }
    });
  });

  group('looking an asset up', () {
    test('byKey finds every registered asset', () {
      for (final a in assets) {
        expect(
          WealthAssetRegistry.byKey(a.key),
          isNotNull,
          reason: '${a.key} is in the list but not in the lookup',
        );
        expect(WealthAssetRegistry.byKey(a.key)!.key, a.key);
      }
    });

    test('byKey returns null for a custom asset', () {
      // Custom assets live in the `custom` map, not the registry. A lookup
      // miss must be null, never a wrong descriptor.
      expect(WealthAssetRegistry.byKey('my-custom-thing'), isNull);
      expect(WealthAssetRegistry.byKey(''), isNull);
    });
  });

  group('the allocation chart', () {
    test('liabilities are not in the allocation', () {
      for (final a in WealthAssetRegistry.allocationAssets) {
        expect(
          a.isLiability,
          isFalse,
          reason: '${a.key} is a liability — it must not be an allocation '
              'slice, or the percentages sum over 100%',
        );
      }
    });

    test('coverage-style cards are not in the allocation', () {
      for (final a in WealthAssetRegistry.allocationAssets) {
        expect(
          a.coverageStyle,
          isFalse,
          reason: '${a.key} shows a coverage figure, not an amount',
        );
      }
    });

    test('insurance is NOT in the allocation', () {
      // The sum assured is a coverage figure. Putting it in the allocation
      // would make the chart claim the user owns their life policy.
      final insurance = WealthAssetRegistry.byKey('insurance')!;

      expect(insurance.coverageStyle, isTrue);
      expect(insurance.includedInAllocation, isFalse);
      expect(
        WealthAssetRegistry.allocationAssets.map((a) => a.key),
        isNot(contains('insurance')),
      );
    });

    test('the allocation is exactly the non-liability, non-coverage assets',
        () {
      final expected =
          assets.where((a) => !a.isLiability && !a.coverageStyle).map((a) => a.key);

      expect(
        WealthAssetRegistry.allocationAssets.map((a) => a.key),
        expected,
      );
    });

    test('the allocation is never empty', () {
      expect(WealthAssetRegistry.allocationAssets, isNotEmpty);
    });
  });

  group('the smart-mode recommendations', () {
    test('recommendedFor only returns assets whose age window matches', () {
      for (final age in [18, 25, 30, 40, 55, 65, 70]) {
        final recommended = WealthAssetRegistry.recommendedFor(age);

        for (final key in recommended) {
          final a = WealthAssetRegistry.byKey(key)!;
          expect(
            a.isRecommendedFor(age),
            isTrue,
            reason: '$key was recommended for age $age but its window is '
                '${a.minAge}-${a.maxAge}',
          );
        }
      }
    });

    test('an age below an asset\'s minimum excludes that asset', () {
      // Age 0 is below every asset's minimum age except the ones that
      // deliberately have no age limit (bank, gold, jewelry, loans).
      final recommended = WealthAssetRegistry.recommendedFor(0);

      for (final key in recommended) {
        expect(
          WealthAssetRegistry.byKey(key)!.minAge,
          0,
          reason: '$key must not be recommended below age '
              '${WealthAssetRegistry.byKey(key)!.minAge}',
        );
      }

      // And an asset with a real minimum age is excluded at age 0.
      expect(recommended, isNot(contains('fd')));
      expect(recommended, isNot(contains('realEstate')));
    });

    test('a boundary age is included', () {
      // The window is inclusive at both ends: minAge and maxAge both count.
      final fd = WealthAssetRegistry.byKey('fd')!;
      expect(fd.minAge, 18);
      expect(fd.maxAge, 100);

      expect(WealthAssetRegistry.recommendedFor(fd.minAge), contains('fd'));
      expect(WealthAssetRegistry.recommendedFor(fd.maxAge), contains('fd'));
      expect(
        WealthAssetRegistry.recommendedFor(fd.minAge - 1),
        isNot(contains('fd')),
      );
      expect(
        WealthAssetRegistry.recommendedFor(fd.maxAge + 1),
        isNot(contains('fd')),
      );
    });

    test('an age recommends fewer things than a middle-aged saver', () {
      // The point of the age windows is that a 20-year-old is not told to
      // buy real estate and a 60-year-old is not told to start a SIP.
      final young = WealthAssetRegistry.recommendedFor(19);
      final mid = WealthAssetRegistry.recommendedFor(35);

      expect(mid.length, greaterThan(young.length));
    });
  });

  group('the portfolio value lookup', () {
    WealthPortfolio portfolio() => WealthPortfolio(
          sip: 1,
          fd: 2,
          stocks: 3,
          pf: 4,
          crypto: 5,
          gold: 6,
          realEstate: 7,
          nps: 8,
          loans: 9,
          etf: 10,
          reit: 11,
          p2p: 12,
          ppf: 13,
          sgb: 14,
          bonds: 15,
          insurance: 16,
          foreignStocks: 17,
          vpf: 18,
          postOffice: 19,
          chitFund: 20,
          startupEquity: 21,
          business: 22,
          vehicle: 23,
          jewelry: 24,
          agriLand: 25,
          creditCard: 26,
          bnpl: 27,
          lastUpdated: DateTime(2026, 11, 10),
        );

    test('every registered asset resolves to its own portfolio field', () {
      final p = portfolio();

      // Each key gets a distinct value in the fixture, so a wrong mapping
      // shows up as the wrong number.
      const expected = {
        'sip': 1,
        'fd': 2,
        'stocks': 3,
        'pf': 4,
        'crypto': 5,
        'gold': 6,
        'realEstate': 7,
        'nps': 8,
        'etf': 10,
        'reit': 11,
        'p2p': 12,
        'ppf': 13,
        'sgb': 14,
        'bonds': 15,
        'insurance': 16,
        'foreignStocks': 17,
        'vpf': 18,
        'postOffice': 19,
        'chitFund': 20,
        'startupEquity': 21,
        'business': 22,
        'vehicle': 23,
        'jewelry': 24,
        'agriLand': 25,
      };

      expected.forEach((key, value) {
        expect(
          wealthAssetValue(p, key),
          value,
          reason: key,
        );
      });
    });

    test('the bank balance is NOT read from the portfolio', () {
      // The cash balance comes from the transaction stream, not from a
      // portfolio field. Reading it from the portfolio would show the user
      // a stale number.
      expect(wealthAssetValue(portfolio(), 'bank'), 0);
    });

    test('an unknown key resolves to zero instead of throwing', () {
      expect(wealthAssetValue(portfolio(), 'my-custom-thing'), 0);
      expect(wealthAssetValue(portfolio(), ''), 0);
    });

    test('the liability fields resolve to their own fields', () {
      final p = portfolio();

      expect(wealthAssetValue(p, 'loans'), 9);
      expect(wealthAssetValue(p, 'creditCard'), 26);
      expect(wealthAssetValue(p, 'bnpl'), 27);
    });
  });

  group('the insurance sum assured is NOT an asset', () {
    test('it is excluded from total assets', () {
      final p = WealthPortfolio(
        insurance: 5000000,
        fd: 100000,
        lastUpdated: DateTime(2026, 11, 10),
      );

      expect(
        p.totalAssets,
        100000,
        reason: 'the sum assured of a life policy is a coverage figure — '
            'counting it as an asset would inflate Net worth by lakhs',
      );
    });

    test('it is excluded from the liabilities', () {
      final p = WealthPortfolio(
        insurance: 5000000,
        lastUpdated: DateTime(2026, 11, 10),
      );

      expect(p.totalLiabilities, 0);
    });

    test('an empty portfolio has no assets', () {
      final p = WealthPortfolio(lastUpdated: DateTime(2026, 11, 10));

      expect(p.totalAssets, 0);
      expect(p.totalLiabilities, 0);
    });

    test('the custom assets DO count towards total assets', () {
      final p = WealthPortfolio(
        custom: {'my-custom-thing': 25000},
        lastUpdated: DateTime(2026, 11, 10),
      );

      expect(p.totalAssets, 25000);
    });

    test('the total assets add up', () {
      final p = WealthPortfolio(
        sip: 100,
        fd: 200,
        stocks: 300,
        pf: 400,
        crypto: 500,
        gold: 600,
        realEstate: 700,
        nps: 800,
        etf: 900,
        reit: 1000,
        p2p: 1100,
        ppf: 1200,
        sgb: 1300,
        bonds: 1400,
        foreignStocks: 1500,
        vpf: 1600,
        postOffice: 1700,
        chitFund: 1800,
        startupEquity: 1900,
        business: 2000,
        vehicle: 2100,
        jewelry: 2200,
        agriLand: 2300,
        custom: {'x': 100},
        lastUpdated: DateTime(2026, 11, 10),
      );

      // 100..2300 in steps of 100 = 23 terms, sum = 100 * (23*24/2) = 27600.
      expect(p.totalAssets, closeTo(27600 + 100, 0.001));
    });

    test('the liabilities add up', () {
      final p = WealthPortfolio(
        loans: 100000,
        creditCard: 25000,
        bnpl: 5000,
        lastUpdated: DateTime(2026, 11, 10),
      );

      expect(p.totalLiabilities, 130000);
    });
  });
}
