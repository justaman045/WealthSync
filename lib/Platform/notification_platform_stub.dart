// Stub for flutter_local_notifications on web

// ignore_for_file: unused_import

class AndroidFlutterLocalNotificationsPlugin {
  Future<bool?> requestNotificationsPermission() async => false;
}

class IOSFlutterLocalNotificationsPlugin {
  Future<bool?> requestPermissions({
    bool alert = true,
    bool badge = true,
    bool sound = true,
    bool critical = false,
    bool provisional = false,
  }) async => false;
}

class FlutterLocalNotificationsPlugin {
  Future<void> initialize(
    covariant InitializationSettings settings, {
    void Function(NotificationResponse)? onDidReceiveNotificationResponse,
  }) async {}
  Future<void> show(int id, String? title, String? body,
      NotificationDetails? details,
      {String? payload}) async {}
  dynamic resolvePlatformSpecificImplementation<T>() => null;
}

class AndroidNotificationDetails {
  final String channelId;
  final String channelName;
  final String? channelDescription;
  final Importance? importance;
  final Priority? priority;
  final String? ticker;
  final dynamic styleInformation;
  AndroidNotificationDetails(this.channelId, this.channelName,
      {this.channelDescription,
      this.importance,
      this.priority,
      this.ticker,
      this.styleInformation});
}

class InitializationSettings {
  final AndroidInitializationSettings? android;
  final DarwinInitializationSettings? iOS;
  const InitializationSettings({this.android, this.iOS});
}

class AndroidInitializationSettings {
  final String? defaultIcon;
  const AndroidInitializationSettings(this.defaultIcon);
}

/// The web build never talks to APNs, but the settings object must exist so
/// the shared notification code compiles unchanged.
class DarwinInitializationSettings {
  final bool requestAlertPermission;
  final bool requestBadgePermission;
  final bool requestSoundPermission;
  const DarwinInitializationSettings({
    this.requestAlertPermission = true,
    this.requestBadgePermission = true,
    this.requestSoundPermission = true,
  });
}

class NotificationDetails {
  final AndroidNotificationDetails? android;
  final DarwinNotificationDetails? iOS;
  NotificationDetails({this.android, this.iOS});
}

/// The web build never talks to APNs, but the details object must exist so the
/// shared notification code compiles unchanged.
class DarwinNotificationDetails {
  final bool? presentAlert;
  final bool? presentBadge;
  final bool? presentSound;
  const DarwinNotificationDetails({
    this.presentAlert,
    this.presentBadge,
    this.presentSound,
  });
}

class NotificationResponse {
  String? get payload => '';
}

class Importance {
  static const max = Importance._();
  const Importance._();
}

class Priority {
  static const high = Priority._();
  const Priority._();
}

class BigTextStyleInformation {
  final String bigText;
  BigTextStyleInformation(this.bigText);
}
