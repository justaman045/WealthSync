import Flutter
import UIKit
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// The BGTaskScheduler identifier of the periodic background task.
  ///
  /// It MUST be the same string as the `uniqueName` passed to
  /// `Workmanager().registerPeriodicTask(...)` in
  /// `lib/Services/background_worker.dart`, and it MUST appear in
  /// `BGTaskSchedulerPermittedIdentifiers` in `ios/Runner/Info.plist`.
  /// `test/platform_contract_test.dart` keeps all three in sync.
  private static let periodicTaskIdentifier = "periodic_checks_unique_v2"

  /// The frequency of the periodic task, in seconds.
  ///
  /// Must match `smsScanInterval` (15 minutes) in
  /// `lib/Services/background_worker.dart` — this is the earliest begin time
  /// iOS is asked for after the task has fired once.
  private static let periodicTaskFrequency: NSNumber = 15 * 60

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Required so the plugins the background isolate needs are registered on
    // the headless engine's registry. `callbackDispatcher` in
    // lib/Services/background_worker.dart boots a separate Dart isolate, whose
    // registry is NOT the one populated by GeneratedPluginRegistrant below —
    // without this callback the isolate starts with no Firebase/SharedPreferences
    // and the periodic SMS auto-import / expense reminder silently no-op on
    // iOS. (Android needs no equivalent: WorkManager starts the worker itself.)
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }

    // Registers the BGTaskScheduler LAUNCH HANDLER for the periodic task.
    //
    // The Dart `Workmanager().registerPeriodicTask(...)` call only SCHEDULES
    // the task (it ends in `BGTaskScheduler.shared.submit`); it does NOT
    // install the handler iOS invokes when the task fires. The handler is
    // installed only by this static call, and it has to happen before the app
    // finishes launching: an identifier that is scheduled but has no
    // registered handler is never dispatched, so the periodic SMS auto-import
    // and the expense reminder silently never ran on iOS.
    //
    // Registering it here is also why the identifier has to match the Dart
    // side exactly — the two are the same BGTaskScheduler identifier.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: Self.periodicTaskIdentifier,
      frequency: Self.periodicTaskFrequency
    )

    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
