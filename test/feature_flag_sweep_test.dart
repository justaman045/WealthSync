import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:money_control/Components/feature_gate.dart';
import 'package:money_control/Config/feature_flags.dart';
import 'package:money_control/Services/feature_flag_service.dart';
import 'package:money_control/Services/performance_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The exact set of features this sweep covers.
///
/// Listed EXPLICITLY instead of being derived from [FeatureFlag.all] on
/// purpose. A sweep that derived its list would silently cover a brand-new
/// flag with no thought about its behaviour, and the coverage contract in
/// `feature_coverage_test.dart` could no longer tell "somebody thought about
/// this feature" from "the registry grew". With an explicit list, adding a
/// flag breaks this file until the flag is added here deliberately — and the
/// `sweptFlags` assertion below fails loudly when the two drift apart.
const List<String> sweptFlags = [
  'transactions',
  'transaction_search',
  'upi_pay',
  'qr_scan',
  'budget',
  'category',
  'lent_money',
  'recurring',
  'goals',
  'challenges',
  'forecast',
  'home_month_summary',
  'analytics',
  'analytics_advanced',
  'data_filters',
  'financial_summary',
  'quick_overview',
  'current_period',
  'expense_breakdown',
  'spending_heatmap',
  'top_merchants',
  'salary_detected',
  'spending_personality',
  'export_csv',
  'export_pdf',
  'share_report',
  'ai_insights',
  'ai_monthly_forecast',
  'ai_daily_limit',
  'ai_other_items',
  'monthly_heatmap',
  'category_insights',
  'wealth',
  'custom_mode',
  'total_net_worth',
  'wealth_assets',
  'allocation',
  'ideal_income',
  'smart_suggestions',
  'loan_tracker',
  'sms_tracking',
  'sms_import',
  'sms_auto_import',
  'expense_reminder',
  'lite_mode',
  'biometric_app_lock',
  'privacy_mode',
  'restore_data',
  'import_data',
  'export_all_data',
  'full_backup',
  'transaction_audit',
  'sms_rules',
  'invite',
  'profile',
  'notifications',
  'home_widget',
  'update_checker',
  'emergency_fund',
];

class _FakeFeatureFlagService extends FeatureFlagService {
  _FakeFeatureFlagService();

  // No Firestore listener in a widget test — `onInit` calls `startRealtime`,
  // which this subclass turns into a no-op.
  @override
  void startRealtime() {}
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(390, 844),
      builder: (_, __) => GetMaterialApp(home: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    Get.put<PerformanceController>(PerformanceController());
  });

  tearDown(Get.reset);

  group('the swept list matches the registry', () {
    test('every registered feature is in the sweep, and vice versa', () {
      final registry = FeatureFlag.all.map((f) => f.key).toSet();
      expect(
        sweptFlags.toSet(),
        registry,
        reason:
            'The sweep and the registry have drifted apart. Add the new flag '
            'to sweptFlags (and give it a real test) or remove it from the '
            'registry.',
      );
    });

    test('the sweep has no duplicates', () {
      expect(sweptFlags.toSet().length, sweptFlags.length);
    });
  });

  group('every feature is behind a working kill-switch', () {
    for (final key in sweptFlags) {
      testWidgets('$key: hidden removes its surface, enabled keeps it', (
        tester,
      ) async {
        const surface = Center(child: Text('surface'));
        final service = _FakeFeatureFlagService();
        Get.put<FeatureFlagService>(service);

        await _pump(tester, FeatureVisible(flagKey: key, child: surface));
        expect(find.text('surface'), findsOneWidget);

        service.applyRaw({key: FeatureStatus.hidden});
        await tester.pump();
        expect(find.text('surface'), findsNothing);

        service.applyRaw({key: FeatureStatus.enabled});
        await tester.pump();
        expect(find.text('surface'), findsOneWidget);
      });

      testWidgets('$key: the status is reported for that exact key', (
        tester,
      ) async {
        // A typo in a flag key (a trailing space, a different separator) is
        // invisible at runtime: the surface simply stays visible while the
        // admin UI shows the feature as switched off. This pins the exact
        // string for every registered feature.
        final service = _FakeFeatureFlagService();
        Get.put<FeatureFlagService>(service);

        service.applyRaw({key: FeatureStatus.hidden});
        expect(service.isHidden(key), isTrue);
        expect(service.statusOf(key), FeatureStatus.hidden);

        service.applyRaw({key: FeatureStatus.comingSoon});
        expect(service.isComingSoon(key), isTrue);
        expect(service.isHidden(key), isFalse);

        service.applyRaw({key: FeatureStatus.enabled});
        expect(service.isEnabled(key), isTrue);
      });
    }
  });
}
