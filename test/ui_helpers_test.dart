import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Screens/splashscreen.dart';
import 'package:money_control/Utils/income_mode_label.dart';
import 'package:money_control/Utils/platform_support.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/wealth_math.dart';
import 'package:money_control/l10n/app_localizations.dart';

/// The small pure helpers the screens lean on.
///
/// None of them carries much logic, which is exactly why they drift: a
/// threshold nudged by one, a label copied into two branches, a platform
/// check that quietly starts treating a mobile browser as a native Android
/// build. Each of those is invisible in review and visible to the user.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the income-mode label', () {
    late AppLocalizations l10n;

    setUp(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    test('every mode has a label', () {
      for (final mode in IncomeMode.values) {
        expect(incomeModeLabel(l10n, mode), isNotEmpty, reason: mode.name);
      }
    });

    test('the three modes have three different labels', () {
      final labels = IncomeMode.values
          .map((m) => incomeModeLabel(l10n, m))
          .toList();

      expect(labels.toSet(), hasLength(IncomeMode.values.length));
    });

    test('the manual mode reads as manual', () {
      expect(
        incomeModeLabel(l10n, IncomeMode.manual),
        l10n.incomeModeManual,
      );
    });

    test('the blend mode reads as the blend', () {
      expect(
        incomeModeLabel(l10n, IncomeMode.autoBlend),
        l10n.incomeModeBlend,
      );
    });

    test('the salary-window mode reads as the salary window', () {
      expect(
        incomeModeLabel(l10n, IncomeMode.autoSalaryWindow),
        l10n.incomeModeSalaryWindow,
      );
    });
  });

  group('the splash pages', () {
    late AppLocalizations l10n;

    setUp(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    test('there are three pages', () {
      expect(AnimatedSplashScreen.pagesFor(l10n), hasLength(3));
    });

    test('the three headlines are different', () {
      final headlines = AnimatedSplashScreen.pagesFor(l10n)
          .map((p) => p.headline)
          .toList();

      expect(
        headlines.toSet(),
        hasLength(3),
        reason: 'the onboarding pages repeat themselves if two headlines '
            'match',
      );
    });

    test('the three subtitles are different', () {
      final subtitles = AnimatedSplashScreen.pagesFor(l10n)
          .map((p) => p.subtitle)
          .toList();

      expect(subtitles.toSet(), hasLength(3));
    });

    test('the three button labels are different', () {
      // "Get Started → Continue → Let's Start" only reads as a progression
      // when the labels differ.
      final buttons = AnimatedSplashScreen.pagesFor(l10n)
          .map((p) => p.buttonText)
          .toList();

      expect(buttons.toSet(), hasLength(3));
    });

    test('every page has a headline, a subtitle and a button', () {
      for (final p in AnimatedSplashScreen.pagesFor(l10n)) {
        expect(p.headline, isNotEmpty);
        expect(p.subtitle, isNotEmpty);
        expect(p.buttonText, isNotEmpty);
        expect(p.image, isNotEmpty);
      }
    });

    test('the three pages use three different images', () {
      final images = AnimatedSplashScreen.pagesFor(l10n).map((p) => p.image);

      expect(images.toSet(), hasLength(3));
    });

    test('the images live under assets/', () {
      for (final p in AnimatedSplashScreen.pagesFor(l10n)) {
        expect(p.image, startsWith('assets/'), reason: p.image);
      }
    });
  });

  group('the responsive layout', () {
    /// Measures against a media query of the given size.
    ///
    /// The measurement runs INSIDE the build, because a context captured from
    /// one pump and read after another sees the SECOND size — the widget tree
    /// is reused, so the old context is not a snapshot.
    Future<T> withSize<T>(
      WidgetTester tester, {
      required double width,
      required double height,
      required T Function(BuildContext) measure,
    }) async {
      late T result;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: Size(width, height)),
          child: Builder(
            builder: (context) {
              result = measure(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return result;
    }

    testWidgets('a phone is not a tablet', (tester) async {
      final isTablet = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: Responsive.isTablet,
      );

      expect(isTablet, isFalse);
    });

    testWidgets('a tablet is a tablet', (tester) async {
      final isTablet = await withSize(
        tester,
        width: 800,
        height: 1200,
        measure: Responsive.isTablet,
      );

      expect(isTablet, isTrue);
    });

    testWidgets('the tablet cut-off is 600 on the shortest side',
        (tester) async {
      final justUnder = await withSize(
        tester,
        width: 599,
        height: 900,
        measure: Responsive.isTablet,
      );
      expect(justUnder, isFalse);

      final justOver = await withSize(
        tester,
        width: 600,
        height: 900,
        measure: Responsive.isTablet,
      );
      expect(justOver, isTrue);
    });

    testWidgets('the grid is two columns on a phone', (tester) async {
      final columns = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: Responsive.gridColumns,
      );

      expect(columns, 2);
    });

    testWidgets('the grid is three columns on a tablet', (tester) async {
      final columns = await withSize(
        tester,
        width: 1000,
        height: 800,
        measure: Responsive.gridColumns,
      );

      expect(columns, 3);
    });

    testWidgets('the grid is four columns on a desktop', (tester) async {
      final columns = await withSize(
        tester,
        width: 1400,
        height: 900,
        measure: Responsive.gridColumns,
      );

      expect(columns, 4);
    });

    testWidgets('the wealth grid matches the grid', (tester) async {
      final columns = await withSize(
        tester,
        width: 1000,
        height: 800,
        measure: (context) => (
              grid: Responsive.gridColumns(context),
              wealth: Responsive.wealthGridColumns(context),
            ),
      );

      expect(columns.wealth, columns.grid);
    });

    testWidgets('the content is capped at 1100 on a wide screen',
        (tester) async {
      final maxWidth = await withSize(
        tester,
        width: 2000,
        height: 900,
        measure: Responsive.contentMaxWidth,
      );

      expect(maxWidth, 1100);
    });

    testWidgets('the content is not capped on a phone', (tester) async {
      final maxWidth = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: Responsive.contentMaxWidth,
      );

      expect(maxWidth, 400);
    });

    testWidgets('a sheet is uncapped on a phone', (tester) async {
      final maxWidth = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: Responsive.sheetMaxWidth,
      );

      expect(
        maxWidth,
        double.infinity,
        reason: 'a phone sheet takes the full width',
      );
    });

    testWidgets('a sheet is capped at 520 on a tablet', (tester) async {
      final maxWidth = await withSize(
        tester,
        width: 800,
        height: 1200,
        measure: Responsive.sheetMaxWidth,
      );

      expect(maxWidth, 520);
    });

    testWidgets('the aspect ratio is wider on a tablet', (tester) async {
      final phoneRatio = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: (context) => Responsive.childAspectRatio(context),
      );
      final tabletRatio = await withSize(
        tester,
        width: 800,
        height: 1200,
        measure: (context) => Responsive.childAspectRatio(context),
      );

      expect(tabletRatio, greaterThan(phoneRatio));
    });

    testWidgets('the aspect ratio honours a custom base', (tester) async {
      final ratio = await withSize(
        tester,
        width: 400,
        height: 800,
        measure: (context) => Responsive.childAspectRatio(context, base: 1.5),
      );

      expect(ratio, 1.5);
    });
  });

  group('the platform support check', () {
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('a native Android build is Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      expect(isAndroidPlatform, isTrue);
    });

    test('iOS is not Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      expect(isAndroidPlatform, isFalse);
    });

    test('a desktop is not Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;

      expect(isAndroidPlatform, isFalse);
    });

    test('Windows is not Android', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;

      expect(isAndroidPlatform, isFalse);
    });
  });
}
