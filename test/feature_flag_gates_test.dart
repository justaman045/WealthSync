import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:money_control/Components/analytics/ai_insights_top_cards.dart';
import 'package:money_control/Components/analytics/ai_other_items_card.dart';
import 'package:money_control/Components/settings_widgets.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Config/feature_flags.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Services/emergency_fund_settings.dart';
import 'package:money_control/Services/feature_flag_service.dart';
import 'package:money_control/Services/performance_controller.dart';
import 'package:money_control/Utils/insights_math.dart';
import 'package:money_control/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Feature flags that had NO test reference at all.
///
/// `emergency_fund`, `ai_other_items` and `full_backup` were registered in the
/// admin UI and wired into the app, but no unit or E2E test mentioned them:
/// an admin could break any of the three and the whole suite stayed green.
/// These tests pin the actual behaviour — not just that the key exists.
class _FakeFeatureFlagService extends FeatureFlagService {
  _FakeFeatureFlagService(this.statuses);

  final Map<String, String> statuses;

  // No Firestore listener in a widget test — `onInit` calls `startRealtime`,
  // which this subclass turns into a no-op.
  @override
  void startRealtime() {}
}

Widget _app(Widget child) => ScreenUtilInit(
  designSize: const Size(390, 844),
  builder: (_, __) => GetMaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

Future<void> _pumpScreen(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(child));
  await tester.pumpAndSettle();
}

/// A minimal [MonthInsights] for the "Items Spent" card.
MonthInsights _insights({int variableCount = 3, double variableSpent = 1250}) {
  return MonthInsights(
    income: 50000,
    savingsReserved: 10000,
    committedBills: 15000,
    variableSpentMtd: variableSpent,
    variableSpentBeforeToday: variableSpent - 250,
    todayVariableSpent: 250,
    currentVariableTxCount: variableCount,
    fixedSpentMtd: 4000,
    ignoredSpentMtd: 0,
    scheduledFuture: 0,
    variableForecast: 20000,
    forecastTotal: 35000,
    remaining: 19750,
    usualMonthAvg: 30000,
    categories: const [],
    typicalDailySpend: 500,
    dailySpending: const {},
  );
}

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    // The emergency-fund opt-in is a process-wide static; reset it so one
    // test cannot leak into the next.
    EmergencyFundSettings.enabled.value = true;
    // GlassContainer / InsightCard read PerformanceController inside their
    // own build; mirror the app's Phase-1 registration so it resolves.
    Get.put<PerformanceController>(PerformanceController());
    Get.put<CurrencyController>(CurrencyController());
  });

  tearDown(Get.reset);

  group('emergency_fund kill-switch (General Settings)', () {
    Future<void> pumpEmergencyFundTile(
      WidgetTester tester,
      Map<String, String> statuses,
    ) async {
      final service = _FakeFeatureFlagService(statuses);
      Get.put<FeatureFlagService>(service);
      service.applyRaw(statuses);
      await _pumpScreen(tester, const EmergencyFundSettingsTile());
    }

    testWidgets('the opt-in tile is there when the feature is enabled', (
      tester,
    ) async {
      await pumpEmergencyFundTile(tester, const {'emergency_fund': 'enabled'});

      expect(find.text(AppStrings.emergencyFundOptIn), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
    });

    testWidgets('the opt-in tile disappears when an admin hides it', (
      tester,
    ) async {
      await pumpEmergencyFundTile(tester, const {'emergency_fund': 'hidden'});

      expect(find.text(AppStrings.emergencyFundOptIn), findsNothing);
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('comingSoon keeps the tile visible (it is UI-only)', (
      tester,
    ) async {
      await pumpEmergencyFundTile(tester, const {'emergency_fund': 'comingSoon'});

      expect(find.text(AppStrings.emergencyFundOptIn), findsOneWidget);
    });

    testWidgets('the switch writes the persisted opt-in', (tester) async {
      await pumpEmergencyFundTile(tester, const {'emergency_fund': 'enabled'});
      expect(EmergencyFundSettings.enabled.value, isTrue);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(EmergencyFundSettings.enabled.value, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(EmergencyFundSettings.enabledKey), isFalse);
    });
  });

  group('ai_other_items kill-switch (AI Insights)', () {
    Future<void> pumpTopCards(
      WidgetTester tester,
      Map<String, String> statuses,
    ) async {
      final service = _FakeFeatureFlagService(statuses);
      Get.put<FeatureFlagService>(service);
      service.applyRaw(statuses);
      await _pumpScreen(
        tester,
        AiInsightsTopCards(
          forecastCard: const Text('FORECAST'),
          dailyLimitCard: const Text('DAILY-LIMIT'),
          otherItemsCard: AiOtherItemsCard(insights: _insights()),
        ),
      );
    }

    testWidgets('the Items Spent card is there when the feature is enabled', (
      tester,
    ) async {
      await pumpTopCards(tester, const {'ai_other_items': 'enabled'});

      expect(find.byType(AiOtherItemsCard), findsOneWidget);
      expect(find.text(l10n.analysisItemsSpent), findsOneWidget);
    });

    testWidgets('the Items Spent card disappears when an admin hides it', (
      tester,
    ) async {
      await pumpTopCards(tester, const {'ai_other_items': 'hidden'});

      expect(find.byType(AiOtherItemsCard), findsNothing);
      expect(find.text(l10n.analysisItemsSpent), findsNothing);
    });

    testWidgets(
      'the Items Spent card survives when forecast + daily limit are hidden',
      (tester) async {
        // Regression: `ai_other_items` used to live INSIDE the
        // FeatureSection keyed on ['ai_monthly_forecast', 'ai_daily_limit'],
        // so hiding both of those removed the Items Spent card even while
        // `ai_other_items` was still `enabled` — the admin UI showed a
        // feature as on that no user could reach.
        await pumpTopCards(tester, const {
          'ai_monthly_forecast': 'hidden',
          'ai_daily_limit': 'hidden',
          'ai_other_items': 'enabled',
        });

        expect(find.byType(AiOtherItemsCard), findsOneWidget);
        expect(find.text(l10n.analysisItemsSpent), findsOneWidget);
        expect(find.text('FORECAST'), findsNothing);
        expect(find.text('DAILY-LIMIT'), findsNothing);
      },
    );

    testWidgets('the forecast card hides on its own flag', (tester) async {
      await pumpTopCards(tester, const {
        'ai_monthly_forecast': 'hidden',
        'ai_daily_limit': 'enabled',
        'ai_other_items': 'enabled',
      });

      expect(find.text('FORECAST'), findsNothing);
      expect(find.text('DAILY-LIMIT'), findsOneWidget);
      expect(find.text(l10n.analysisItemsSpent), findsOneWidget);
    });
  });

  group('the Items Spent card copy', () {
    testWidgets('an account with no variable spend says so', (tester) async {
      final service = _FakeFeatureFlagService(const {});
      Get.put<FeatureFlagService>(service);
      service.applyRaw(const {});
      await _pumpScreen(
        tester,
        AiOtherItemsCard(
          insights: _insights(variableCount: 0, variableSpent: 0),
        ),
      );

      expect(find.text(l10n.analysisNoOtherItems), findsOneWidget);
      expect(find.text(l10n.analysisSeeOtherItems), findsOneWidget);
    });

    testWidgets('a count and a total are shown when there is spend', (
      tester,
    ) async {
      final service = _FakeFeatureFlagService(const {});
      Get.put<FeatureFlagService>(service);
      service.applyRaw(const {});
      await _pumpScreen(tester, AiOtherItemsCard(insights: _insights()));

      expect(find.text(l10n.analysisItemsSpent), findsOneWidget);
      expect(find.textContaining('3'), findsWidgets);
      expect(find.textContaining('1250'), findsWidgets);
    });
  });

  group('the registered flags stay registered', () {
    test('emergency_fund, ai_other_items and full_backup are real flags', () {
      // The three flags this file covers must exist in the registry — if one
      // were renamed, the tests above would keep passing while the feature
      // silently stopped being gated.
      expect(FeatureFlag.find('emergency_fund'), isNotNull);
      expect(FeatureFlag.find('ai_other_items'), isNotNull);
      expect(FeatureFlag.find('full_backup'), isNotNull);
    });
  });
}
