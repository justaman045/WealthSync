import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:money_control/Screens/Settings/data_support_settings.dart';
import 'package:money_control/Services/background_worker.dart';
import 'package:money_control/Services/feature_flag_service.dart';
import 'package:money_control/Services/performance_controller.dart';
import 'package:money_control/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The `full_backup` kill-switch.
///
/// It gates two things: the "Backup & Restore All Data" tile in Settings and
/// the nightly full-account snapshot the background worker takes. Both had no
/// test at all, so an admin could switch the feature off and the nightly
/// backup would keep copying the whole account anyway — with no test to
/// notice.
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

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
    Get.put<PerformanceController>(PerformanceController());
  });

  tearDown(Get.reset);

  group('the nightly full-account snapshot', () {
    // 23:00 on a fixed day: late enough for the daily schedule.
    final due = DateTime(2026, 12, 6, 23);

    test('a hidden flag stops the snapshot', () {
      final decision = decideDailySnapshot(
        flags: const {'full_backup': 'hidden'},
        now: due,
        userEmail: 'user@example.com',
        lastSuccessDay: null,
        lastAttemptMs: null,
      );

      expect(decision, DailySnapshotDecision.hiddenByFlag);
    });

    test('a hidden flag stops it even when the schedule says it is due', () {
      // The kill-switch wins over everything else: an admin who hides the
      // feature must not have their whole account copied at night.
      final decision = decideDailySnapshot(
        flags: const {'full_backup': 'hidden'},
        now: due,
        userEmail: 'user@example.com',
        lastSuccessDay: '2026-12-05',
        lastAttemptMs: 0,
      );

      expect(decision, DailySnapshotDecision.hiddenByFlag);
    });

    test('an enabled flag lets the snapshot run when it is due', () {
      final decision = decideDailySnapshot(
        flags: const {'full_backup': 'enabled'},
        now: due,
        userEmail: 'user@example.com',
        lastSuccessDay: null,
        lastAttemptMs: null,
      );

      expect(decision, DailySnapshotDecision.run);
    });

    test('a missing flag key means enabled (the app-wide default)', () {
      final decision = decideDailySnapshot(
        flags: const {},
        now: due,
        userEmail: 'user@example.com',
        lastSuccessDay: null,
        lastAttemptMs: null,
      );

      expect(decision, DailySnapshotDecision.run);
    });

    test('comingSoon is UI-only and does not stop the backup', () {
      final decision = decideDailySnapshot(
        flags: const {'full_backup': 'comingSoon'},
        now: due,
        userEmail: 'user@example.com',
        lastSuccessDay: null,
        lastAttemptMs: null,
      );

      expect(decision, DailySnapshotDecision.run);
    });

    test('without a signed-in user there is nothing to snapshot', () {
      expect(
        decideDailySnapshot(
          flags: const {'full_backup': 'enabled'},
          now: due,
          userEmail: null,
          lastSuccessDay: null,
          lastAttemptMs: null,
        ),
        DailySnapshotDecision.noUser,
      );
      expect(
        decideDailySnapshot(
          flags: const {'full_backup': 'enabled'},
          now: due,
          userEmail: '',
          lastSuccessDay: null,
          lastAttemptMs: null,
        ),
        DailySnapshotDecision.noUser,
      );
    });

    test('the daily schedule still applies when the flag is enabled', () {
      // Before 22:00 the snapshot waits, even with the feature enabled.
      expect(
        decideDailySnapshot(
          flags: const {'full_backup': 'enabled'},
          now: DateTime(2026, 12, 6, 21, 59),
          userEmail: 'user@example.com',
          lastSuccessDay: null,
          lastAttemptMs: null,
        ),
        DailySnapshotDecision.notDue,
      );

      // Already done today.
      expect(
        decideDailySnapshot(
          flags: const {'full_backup': 'enabled'},
          now: due,
          userEmail: 'user@example.com',
          lastSuccessDay: '2026-12-06',
          lastAttemptMs: null,
        ),
        DailySnapshotDecision.notDue,
      );
    });
  });

  group('the full_backup tile in Settings', () {
    Future<void> pumpDataSupport(
      WidgetTester tester,
      Map<String, String> statuses,
    ) async {
      final service = _FakeFeatureFlagService(statuses);
      Get.put<FeatureFlagService>(service);
      service.applyRaw(statuses);
      await _pumpScreen(tester, const DataSupportSettingsScreen());
    }

    testWidgets('the tile is there when the feature is enabled', (
      tester,
    ) async {
      await pumpDataSupport(tester, const {'full_backup': 'enabled'});

      expect(find.text(l10n.backupAndRestoreAllData), findsOneWidget);
    });

    testWidgets('the tile disappears when an admin hides it', (tester) async {
      await pumpDataSupport(tester, const {'full_backup': 'hidden'});

      expect(find.text(l10n.backupAndRestoreAllData), findsNothing);
    });
  });
}
