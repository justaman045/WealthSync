import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:money_control/Platform/notification_platform.dart';
import 'package:money_control/Services/feature_flag_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Master on/off for ALL app notifications (in-app + background). Lives in
/// SharedPreferences so both the foreground [NotificationService] and the
/// WorkManager isolate can read it.
const String notificationsMasterEnabledKey = 'notifications_all_enabled';

/// Per-channel toggle prefix — the full preference key is
/// `notif_enabled_<channelId>` so each notification channel can be muted
/// independently while `hidden` on the global `notifications` flag is the
/// admin-level kill switch.
const String notificationChannelEnabledKeyPrefix = 'notif_enabled_';
String notificationChannelEnabledKey(String channelId) =>
    '$notificationChannelEnabledKeyPrefix$channelId';

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static Future<void> init({
    void Function(NotificationResponse)? onDidReceiveNotificationResponse,
  }) async {
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    // iOS settings are REQUIRED, not optional: the plugin throws
    // `ArgumentError('iOS settings must be set when targeting iOS platform.')`
    // when they are missing. The app only supplied the Android ones, so on
    // iOS the plugin initialisation threw inside `mainCommon` — before
    // `runApp` — and the app never painted a screen.
    //
    // The permission is NOT requested here: the prompt is shown explicitly
    // (see [requestPermission]) so it appears in context rather than at
    // startup. iOS silently drops every notification until the user grants
    // it, so [requestPermission] must run for the feature to work at all.
    const DarwinInitializationSettings initializationSettingsDarwin =
        DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const InitializationSettings initializationSettings =
        InitializationSettings(
          android: initializationSettingsAndroid,
          iOS: initializationSettingsDarwin,
        );

    await _notificationsPlugin.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: onDidReceiveNotificationResponse,
    );
  }

  /// Asks the platform for permission to post notifications.
  ///
  /// Android 13+ needs `POST_NOTIFICATIONS`; iOS needs the alert/badge/sound
  /// grant. Both are one-shot system prompts — a denied request is not asked
  /// again, so the app treats a refusal as "no notifications" rather than
  /// retrying on every launch.
  ///
  /// Returns whether the permission is granted.
  static Future<bool> requestPermission() async {
    try {
      if (kIsWeb) return false;
      final plugin = FlutterLocalNotificationsPlugin();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
        return await android?.requestNotificationsPermission() ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
        return await ios?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
      }
      return false;
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
      return false;
    }
  }

  /// Whether a notification may be posted.
  ///
  /// Three independent switches can suppress one:
  ///   * the **admin kill switch** — a `hidden` `notifications` feature flag;
  ///   * the **master toggle** — Settings → General → Notifications;
  ///   * the **per-channel toggle** — one mute per channel.
  ///
  /// Pure on purpose. A missing check means a muted notification still
  /// reaches the user, which is exactly the bug a user reports as "I turned
  /// it off and it still fired".
  ///
  /// Missing preference keys default to *on*, so an install that predates a
  /// switch keeps working.
  static bool notificationAllowed({
    required bool masterEnabled,
    required bool channelEnabled,
    bool featureHidden = false,
  }) =>
      !featureHidden && masterEnabled && channelEnabled;

  /// Test seam: replaces the platform post and the Firestore history write.
  ///
  /// `null` = post for real. Set it to observe what the service WOULD post
  /// without a plugin, an Android channel or a Firebase app.
  @visibleForTesting
  static Future<void> Function({
    required String title,
    required String body,
    required String channelId,
    String? payload,
  })? postOverride;

  /// Clears the test seam. Called by the tests' tear-down.
  @visibleForTesting
  static void resetForTest() {
    postOverride = null;
  }

  static Future<void> showNotification({
    required String title,
    required String body,
    String channelId = 'general_notifications',
    String channelName = 'General Notifications',
    String? payload,
  }) async {
    // Many callers fire this without awaiting (a subscription status change, a
    // budget alert). A throw — plugin not registered, no Android channel, a
    // prefs read failure — would then surface as an unhandled async error in
    // whatever unrelated code happened to be running. A failed notification is
    // never worth that, so this boundary swallows everything and logs.
    try {
      await _showNotification(
        title: title,
        body: body,
        channelId: channelId,
        channelName: channelName,
        payload: payload,
      );
    } catch (e) {
      debugPrint('Notification "$title" could not be shown: $e');
    }
  }

  static Future<void> _showNotification({
    required String title,
    required String body,
    required String channelId,
    required String channelName,
    String? payload,
  }) async {
    // Kill-switch: a `hidden` notifications flag (admin) suppresses ALL
    // notification posting — no display and no Firestore history entry.
    final featureHidden = Get.isRegistered<FeatureFlagService>() &&
        FeatureFlagService.to.isHidden('notifications');

    // User prefs: master toggle + per-channel toggle (Settings → General →
    // Notifications). Missing keys default to on so old installs keep working.
    final prefs = await SharedPreferences.getInstance();
    final allowed = notificationAllowed(
      masterEnabled: prefs.getBool(notificationsMasterEnabledKey) ?? true,
      channelEnabled:
          prefs.getBool(notificationChannelEnabledKey(channelId)) ?? true,
      featureHidden: featureHidden,
    );
    if (!allowed) return;

    // Test seam: observe the post without a plugin or a Firebase app.
    final override = postOverride;
    if (override != null) {
      await override(
        title: title,
        body: body,
        channelId: channelId,
        payload: payload,
      );
      return;
    }

    // 1. Show Local Notification
    AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: 'General app notifications',
          importance: Importance.max,
          priority: Priority.high,
          ticker: 'ticker',
          styleInformation: BigTextStyleInformation(body),
        );

    NotificationDetails platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
      // iOS needs its own presentation details: without them the plugin
      // sends no platform specifics and the notification is delivered with
      // the bare defaults (no title/body presentation on some iOS versions).
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    await _notificationsPlugin.show(
      DateTime.now().microsecondsSinceEpoch % 2147483647, // unique id
      title,
      body,
      platformChannelSpecifics,
      payload: payload,
    );

    // 2. Persist to Firestore
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && user.email != null) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.email)
            .collection('notifications')
            .add({
              'title': title,
              'body': body,
              'timestamp': FieldValue.serverTimestamp(),
              'read': false,
              'type': channelId,
            });
      }
    } catch (e) {
      // Fail silently for persistence so we don't crash app flow
      debugPrint("Error saving notification: $e");
    }
  }
}
