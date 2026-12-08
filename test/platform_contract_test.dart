import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/background_worker.dart';

/// Native/host contracts that fail *silently* when broken.
///
/// None of the mismatches below produce a Dart compile error or a failing unit
/// test — they produce a feature that simply never runs on a real device:
///   * a BGTaskScheduler identifier missing from Info.plist means iOS refuses
///     every schedule (BGTaskSchedulerErrorDomain Code 3) and background SMS
///     import / expense reminders never fire;
///   * a missing plugin-registrant callback means the background isolate boots
///     with no Firebase/SharedPreferences and its work quietly no-ops;
///   * a platform offered on a build with no native implementation behind it
///     throws MissingPluginException at the moment the user taps it.
///
/// `test/firestore_indexes_test.dart` is the same idea for composite indexes.
/// The identifier iOS uses for a periodic task: the `uniqueName` argument of
/// `registerPeriodicTask`, not the `taskName` the callback receives.
///
/// The argument may be a literal or a named constant — the constant is
/// resolved here so the two cannot drift apart.
String uniqueNameFromWorker(String workerSource) {
  final match = RegExp(
    r'''registerPeriodicTask\(\s*(?:['"]([^'"]+)['"]|([A-Za-z_][A-Za-z0-9_]*))''',
  ).firstMatch(workerSource);
  if (match == null) {
    fail('no registerPeriodicTask call found in the background worker');
  }
  final literal = match.group(1);
  if (literal != null) return literal;

  final constantName = match.group(2)!;
  final constant = RegExp(
    '''const\\s+String\\s+$constantName\\s*=\\s*['"]([^'"]+)['"]''',
  ).firstMatch(workerSource);
  if (constant == null) {
    fail(
      'the unique name constant "$constantName" has no literal value, so the '
      'scheduled identifier cannot be verified',
    );
  }
  return constant.group(1)!;
}

/// The frequency of the periodic task in seconds, as the Dart side declares it.
int workerFrequencySeconds(String workerSource) {
  final match = RegExp(
    r'smsScanInterval\s*=\s*Duration\(\s*minutes:\s*(\d+)\s*\)',
  ).firstMatch(workerSource);
  if (match == null) {
    fail('no smsScanInterval constant found in the background worker');
  }
  return int.parse(match.group(1)!) * 60;
}

/// The identifier the native AppDelegate registers its BGTaskScheduler launch
/// handler for.
String appDelegateTaskIdentifier(String appDelegate) {
  final match = RegExp(
    r'periodicTaskIdentifier\s*(?::\s*String\s*)?=\s*"([^"]+)"',
  ).firstMatch(appDelegate);
  if (match == null) {
    fail(
      'the AppDelegate declares no periodicTaskIdentifier constant, so it '
      'cannot register a BGTaskScheduler launch handler',
    );
  }
  return match.group(1)!;
}

/// The frequency, in seconds, the native AppDelegate registers its
/// BGTaskScheduler launch handler with.
int appDelegateFrequencySeconds(String appDelegate) {
  final match = RegExp(
    r'periodicTaskFrequency[^=]*=\s*(\d+)\s*\*\s*(\d+)',
  ).firstMatch(appDelegate);
  if (match == null) {
    fail(
      'the AppDelegate declares no periodicTaskFrequency constant, so the '
      'native handler and the Dart schedule would drift apart',
    );
  }
  return int.parse(match.group(1)!) * int.parse(match.group(2)!);
}

void main() {
  late String workerSource;
  late String plist;
  late String appDelegate;

  setUpAll(() {
    workerSource = File(
      'lib/Services/background_worker.dart',
    ).readAsStringSync();
    plist = File('ios/Runner/Info.plist').readAsStringSync();
    appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
  });

  group('iOS background work', () {
    test('the periodic task identifier is declared in Info.plist', () {
      final uniqueName = uniqueNameFromWorker(workerSource);
      expect(
        plist,
        contains('BGTaskSchedulerPermittedIdentifiers'),
        reason: 'Info.plist has no BGTaskSchedulerPermittedIdentifiers key',
      );
      expect(
        plist,
        contains('<string>$uniqueName</string>'),
        reason:
            'iOS schedules "$uniqueName" but Info.plist does not advertise it. '
            'Every background schedule then fails with Code 3 and the periodic '
            'SMS auto-import / expense reminder never runs on iOS.',
      );
    });

    test('background modes are declared for BGTaskScheduler', () {
      expect(plist, contains('<key>UIBackgroundModes</key>'));
      expect(
        RegExp(r'<string>(fetch|processing)</string>').hasMatch(plist),
        isTrue,
        reason: 'UIBackgroundModes must include fetch and/or processing',
      );
    });

    test('AppDelegate wires the background plugin registrant', () {
      expect(
        appDelegate,
        contains('setPluginRegistrantCallback'),
        reason:
            'the background isolate runs in its own registry; without this '
            'callback it has no Firebase/SharedPreferences and silently no-ops',
      );
      expect(appDelegate, contains('GeneratedPluginRegistrant.register'));
    });

    test('AppDelegate imports the federated Apple module that exists', () {
      // workmanager split into workmanager_android / workmanager_apple at 0.8.0.
      // Importing the retired "workmanager_ios" module breaks the iOS build.
      expect(appDelegate, contains('import workmanager_apple'));
      expect(
        appDelegate.contains('import workmanager_ios'),
        isFalse,
        reason: 'workmanager_ios is not a module in workmanager >= 0.8.0',
      );
    });

    test('AppDelegate registers the BGTaskScheduler launch handler', () {
      // The Dart `Workmanager().registerPeriodicTask(...)` call only SCHEDULES
      // the task (it ends in `BGTaskScheduler.shared.submit`). The handler
      // iOS invokes when the task fires is installed ONLY by the plugin's
      // static `WorkmanagerPlugin.registerPeriodicTask(withIdentifier:frequency:)`,
      // which the app has to call from `didFinishLaunchingWithOptions`.
      //
      // Without it the identifier was scheduled but had no handler, so
      // BGTaskScheduler never dispatched it and the periodic SMS auto-import /
      // expense reminder silently never ran on iOS — no error anywhere.
      expect(
        appDelegate,
        contains('WorkmanagerPlugin.registerPeriodicTask'),
        reason:
            'the BGTaskScheduler launch handler is never installed without this '
            'call, so the scheduled periodic task is never dispatched on iOS',
      );
      expect(
        appDelegate,
        contains('withIdentifier:'),
        reason: 'the launch handler must name the task it handles',
      );
    });

    test('the native launch handler and the Dart schedule agree', () {
      final uniqueName = uniqueNameFromWorker(workerSource);
      expect(
        appDelegateTaskIdentifier(appDelegate),
        uniqueName,
        reason:
            'the native launch handler handles "$uniqueName" but the AppDelegate '
            'registers a different identifier, so the scheduled task is never '
            'dispatched',
      );
      expect(
        appDelegateFrequencySeconds(appDelegate),
        workerFrequencySeconds(workerSource),
        reason:
            'the native handler and the Dart schedule must use the same '
            'frequency',
      );
    });

    test('the Dart callback accepts the task name iOS hands back', () {
      // iOS ignores the `taskName` passed to `registerPeriodicTask` and
      // hands the `uniqueName` back to the Dart callback instead. A guard
      // that only accepts the Android task name rejects every iOS dispatch,
      // so no background work ever runs on iOS — silently.
      final uniqueName = uniqueNameFromWorker(workerSource);
      expect(
        isPeriodicTask(uniqueName),
        isTrue,
        reason:
            'the callback dispatcher rejects "$uniqueName", the identifier iOS '
            'dispatches the task under, so no background work runs on iOS',
      );
      expect(
        isPeriodicTask(taskName),
        isTrue,
        reason: 'the callback dispatcher rejects the Android task name',
      );
    });

    test('the scheduled unique name is the one the callback accepts', () {
      // The unique name is a constant, and the constant is what the
      // dispatcher has to accept — two literals would drift apart silently.
      expect(uniqueNameFromWorker(workerSource), periodicTaskUniqueName);
      expect(
        isPeriodicTask(periodicTaskUniqueName),
        isTrue,
      );
    });
  });

  group('Android-only capabilities', () {
    test('UPI entry points are gated on a real Android build', () {
      // dart:io's Platform would break the web build, so the gate has to go
      // through the shared helper.
      for (final path in [
        'lib/Screens/add_transaction.dart',
        'lib/Screens/homescreen.dart',
      ]) {
        expect(
          File(path).readAsStringSync(),
          contains('isAndroidPlatform'),
          reason: '$path offers an Android-only native feature ungated',
        );
      }
      expect(
        File('lib/Utils/platform_support.dart').readAsStringSync(),
        contains('defaultTargetPlatform'),
        reason: 'the helper must stay web-safe (no dart:io)',
      );
    });

    test('the SMS import screen refuses non-Android builds', () {
      final source = File('lib/Screens/sms_import_screen.dart').readAsStringSync();
      expect(source, contains('isAndroidPlatform'));
    });

    test('release signing fail-fast never fires for debug/test builds', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      // The guard used to throw inside `signingConfigs { create("release") }`,
      // which Gradle evaluates for EVERY build. A debug APK — including the one
      // `flutter test integration_test` compiles — then failed with "Release
      // signing requires KEYSTORE_PASSWORD", so the whole E2E suite was
      // unbuildable in CI. The throw must stay scoped to a release task.
      expect(gradle, contains('val buildingRelease'));
      expect(gradle, contains('if (buildingRelease && !hasReleaseSigning)'));
      final throwAt = gradle.indexOf('throw GradleException');
      expect(throwAt, isNot(-1));
      expect(
        throwAt,
        greaterThan(gradle.indexOf('if (buildingRelease && !hasReleaseSigning)')),
      );
      expect(
        gradle.indexOf('buildTypes {'),
        lessThan(throwAt),
        reason: 'A throw inside signingConfigs runs at configuration time for '
            'debug builds too.',
      );
      // A release build without the keystore must still refuse to fall back to
      // the debug key: that would ship an artifact nobody can update.
      expect(gradle, contains('Debug keystore fallback is disabled'));
    });
  });
}
