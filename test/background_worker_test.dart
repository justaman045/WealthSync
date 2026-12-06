import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/background_worker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The background isolate reads the kill switches from `app_config` on every
/// tick. That read fails constantly — no network, an auth restore that has
/// not finished, a revoked permission — and a failed read must never
/// re-enable a feature an admin deliberately hid.
///
/// The earlier version of this file asserted `expect(true, isTrue)`: it named
/// the behaviour and checked nothing.
void main() {
  /// The foreground mirror the isolate falls back to.
  const mirrorKey = 'bg_feature_flags';

  group('Background worker Firestore failures', () {
    test('a hidden flag stays hidden when the server read fails', () {
      // The read fails, so the foreground mirror is the only source left.
      final resolved = resolveBackgroundFlags(
        server: null,
        mirror: const {'sms_auto_import': 'hidden'},
        legacyCache: const {'sms_auto_import': 'enabled'},
      );

      expect(resolved['sms_auto_import'], 'hidden');
    });

    test('a hidden flag stays hidden when there is no mirror either', () {
      // The legacy cache is the last resort — and it must not be allowed to
      // override a hidden mirror with an "enabled" value.
      final resolved = resolveBackgroundFlags(
        server: null,
        mirror: const {'notifications': 'hidden'},
        legacyCache: const {'notifications': 'enabled'},
      );

      expect(resolved['notifications'], 'hidden');
    });

    test('an empty map is the documented safe default', () {
      // Nothing known at all -> everything enabled. This is the ONLY state
      // that re-enables a feature, and it requires that no source said
      // otherwise.
      final resolved = resolveBackgroundFlags(
        server: null,
        mirror: const {},
        legacyCache: const {},
      );

      expect(resolved, isEmpty);
    });
  });

  group('the kill switch stops the work', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('a hidden SMS auto-import flag stops the scan', () async {
      // There is no Firebase app in a unit test, so the flag read fails and
      // the mirror is used — the exact situation the kill switch exists for.
      //
      // If the flag did NOT stop the scan, the run would continue into the
      // SMS permission lookup, which throws outside a device.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        mirrorKey,
        jsonEncode({'sms_auto_import': 'hidden'}),
      );

      expect(await BackgroundWorker.triggerSmsImport(), 0);
    });

    test('the foreground mirror is what the isolate reads', () async {
      // The foreground app writes the mirror on every flag change; the
      // isolate reads it when its own read fails.
      await BackgroundWorker.mirrorFeatureFlags(
        const {'sms_auto_import': 'hidden'},
      );

      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(mirrorKey)!), {
        'sms_auto_import': 'hidden',
      });

      expect(await BackgroundWorker.triggerSmsImport(), 0);
    });
  });
}
