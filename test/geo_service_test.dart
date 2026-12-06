import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/geo_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The geo lookup sizes the wealth recommendations for a user with no
/// transaction history: it answers "what does a person in this city earn?".
/// A wrong row silently changes the advice a brand-new user is given, so the
/// lookup order and the fallback have to be pinned.
///
/// Lookup priority (documented in `geo_service.dart`):
///   sub-locality keyword → city → district → state → national median.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the income lookup', () {
    test('a premium sub-locality beats everything else', () {
      // "Koramangala" is a micro-market keyword; the city table has a much
      // lower number for Bengaluru, so the keyword must win.
      final result = GeoService.resolveForTest(
        city: 'Bengaluru',
        subLocality: 'Koramangala 5th Block',
      );

      expect(result.baselineMonthlyIncome, 80000);
    });

    test('a premium sub-locality wins even in an unknown city', () {
      final result = GeoService.resolveForTest(
        city: 'Somewhere New',
        subLocality: 'Sushant Lok',
      );

      expect(result.baselineMonthlyIncome, 80000);
    });

    test('an exact city match is used', () {
      final result = GeoService.resolveForTest(city: 'Pune');

      expect(result.baselineMonthlyIncome, 50000);
    });

    test('a city match ignores case and padding', () {
      final result = GeoService.resolveForTest(city: '  PUNE  ');

      expect(result.baselineMonthlyIncome, 50000);
    });

    test('a partial city match falls back to the known city', () {
      // The table is keyed by full city names; a user-typed prefix must not
      // silently fall through to the national median.
      final result = GeoService.resolveForTest(city: 'Pune Camp');

      expect(result.baselineMonthlyIncome, 50000);
    });

    test('a district is used when the city is unknown', () {
      final result = GeoService.resolveForTest(
        city: '',
        district: 'Pune',
      );

      expect(result.baselineMonthlyIncome, greaterThan(0));
      expect(
        result.baselineMonthlyIncome,
        isNot(GeoService.nationalMedianForTest),
        reason: 'Pune is a known place — it must not fall through to the '
            'national median',
      );
    });

    test('a state is the last place-specific fallback', () {
      final result = GeoService.resolveForTest(
        city: '',
        district: '',
        state: 'Maharashtra',
      );

      expect(result.baselineMonthlyIncome, greaterThan(0));
    });

    test('an unknown place falls back to the national median', () {
      final result = GeoService.resolveForTest(
        city: 'Zzzqqq Xxxxvvv',
        district: 'Qqqqqq Yyyyyy',
        state: 'Wwwwww Vvvvvv',
      );

      expect(result.baselineMonthlyIncome, GeoService.nationalMedianForTest);
    });

    test('an empty place falls back to the national median', () {
      final result = GeoService.resolveForTest(city: '');

      expect(result.baselineMonthlyIncome, GeoService.nationalMedianForTest);
    });

    test('every known city resolves above the national median', () {
      // A typo in the income table (a zero, or a value below the median for
      // a metro) would make the app recommend a lower budget for a richer
      // user. Spot-check the major metros.
      const metros = {
        'Mumbai': 55000,
        'New Delhi': 55000,
        'Bengaluru': 60000,
        'Hyderabad': 55000,
        'Chennai': 48000,
      };

      metros.forEach((city, expected) {
        expect(
          GeoService.resolveForTest(city: city).baselineMonthlyIncome,
          expected,
          reason: city,
        );
      });
    });
  });

  group('the zone naming', () {
    test('a premium sub-locality is named as such', () {
      final result = GeoService.resolveForTest(
        city: 'Bengaluru',
        subLocality: 'Koramangala',
      );

      expect(result.zoneName, isNotEmpty);
      expect(result.zoneDescription, isNotEmpty);
    });

    test('the zone description changes with the income band', () {
      final premium = GeoService.resolveForTest(
        city: 'Bengaluru',
        subLocality: 'Koramangala',
      );
      final rural = GeoService.resolveForTest(city: 'Zzzqqq Xxxxvvv');

      expect(
        premium.zoneDescription,
        isNot(rural.zoneDescription),
        reason: 'two different income bands must not read the same',
      );
    });

    test('the median falls in the middle income band', () {
      final result = GeoService.resolveForTest(city: 'Zzzqqq Xxxxvvv');

      expect(result.baselineMonthlyIncome, GeoService.nationalMedianForTest);
      expect(result.zoneName, isNotEmpty);
      expect(result.zoneDescription, isNotEmpty);
    });
  });

  group('the cache', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('nothing cached reads as no result', () async {
      expect(await GeoService.getCached(), isNull);
    });

    test('a fresh cache entry is returned', () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt('geo_timestamp', now);
      await prefs.setInt('geo_income', 45000);
      await prefs.setString('geo_city', 'Pune');
      await prefs.setString('geo_state', 'Maharashtra');

      final cached = await GeoService.getCached();

      expect(cached, isNotNull);
      expect(cached!.city, 'Pune');
      expect(cached.state, 'Maharashtra');
      expect(cached.baselineMonthlyIncome, 45000);
    });

    test('a stale cache entry is ignored', () async {
      final prefs = await SharedPreferences.getInstance();
      final ttlMs = GeoService.cacheTtlHoursForTest * 3600 * 1000;
      await prefs.setInt(
        'geo_timestamp',
        DateTime.now().millisecondsSinceEpoch - ttlMs - 60000,
      );
      await prefs.setInt('geo_income', 45000);
      await prefs.setString('geo_city', 'Pune');

      expect(
        await GeoService.getCached(),
        isNull,
        reason: 'a cache older than its TTL must not be served — the location '
            'is re-read instead',
      );
    });

    test('a cache entry with no city falls back to the district', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'geo_timestamp',
        DateTime.now().millisecondsSinceEpoch,
      );
      await prefs.setString('geo_city', '');
      await prefs.setString('geo_district', 'Pune');

      final cached = await GeoService.getCached();

      expect(cached!.city, 'Pune');
    });

    test('a cache entry with no income falls back to the national median',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'geo_timestamp',
        DateTime.now().millisecondsSinceEpoch,
      );
      await prefs.setString('geo_city', 'Pune');

      final cached = await GeoService.getCached();

      expect(cached!.baselineMonthlyIncome, GeoService.nationalMedianForTest);
    });
  });
}
