import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A notification has THREE independent ways to be suppressed:
///
///   * the **admin kill switch** — a `hidden` `notifications` feature flag;
///   * the **master toggle** — Settings → General → Notifications;
///   * the **per-channel toggle** — one mute per channel.
///
/// Missing one is invisible: the user muted it, it fired anyway, and the
/// report reads "I turned it off and it still fired".
///
/// These tests drive the REAL [NotificationService.showNotification] — the
/// earlier version of this file asserted `expect(service, isNotNull)`: it
/// named the service and checked nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Everything the service would have posted.
  final posted = <({
    String title,
    String body,
    String channelId,
    String? payload,
  })>[];

  setUp(() {
    posted.clear();
    SharedPreferences.setMockInitialValues({});
    NotificationService.postOverride = ({
      required String title,
      required String body,
      required String channelId,
      String? payload,
    }) async {
      posted.add((
        title: title,
        body: body,
        channelId: channelId,
        payload: payload,
      ));
    };
  });

  tearDown(NotificationService.resetForTest);

  group('the gate', () {
    test('a notification is allowed by default', () {
      // Missing preference keys default to ON so an install that predates a
      // switch keeps working.
      expect(
        NotificationService.notificationAllowed(
          masterEnabled: true,
          channelEnabled: true,
        ),
        isTrue,
      );
    });

    test('the master toggle suppresses everything', () {
      expect(
        NotificationService.notificationAllowed(
          masterEnabled: false,
          channelEnabled: true,
        ),
        isFalse,
      );
    });

    test('a muted channel is suppressed even with the master on', () {
      expect(
        NotificationService.notificationAllowed(
          masterEnabled: true,
          channelEnabled: false,
        ),
        isFalse,
      );
    });

    test('the admin kill switch suppresses everything', () {
      expect(
        NotificationService.notificationAllowed(
          masterEnabled: true,
          channelEnabled: true,
          featureHidden: true,
        ),
        isFalse,
      );
    });

    test('the kill switch beats a muted channel that is already off', () {
      expect(
        NotificationService.notificationAllowed(
          masterEnabled: false,
          channelEnabled: false,
          featureHidden: true,
        ),
        isFalse,
      );
    });
  });

  group('posting', () {
    test('a notification with no preferences set is posted', () async {
      await NotificationService.showNotification(
        title: 'Hello',
        body: 'World',
      );

      expect(posted, hasLength(1));
      expect(posted.single.title, 'Hello');
      expect(posted.single.body, 'World');
    });

    test('the channel id defaults to the general channel', () async {
      await NotificationService.showNotification(
        title: 'Hello',
        body: 'World',
      );

      expect(posted.single.channelId, 'general_notifications');
    });

    test('the channel id and payload are passed through', () async {
      await NotificationService.showNotification(
        title: 'Budget',
        body: 'You have overspent',
        channelId: 'budget_alerts',
        channelName: 'Budget Alerts',
        payload: 'budget',
      );

      expect(posted.single.channelId, 'budget_alerts');
      expect(posted.single.payload, 'budget');
    });

    test('the master toggle off suppresses the notification', () async {
      SharedPreferences.setMockInitialValues({
        notificationsMasterEnabledKey: false,
      });

      await NotificationService.showNotification(
        title: 'Hello',
        body: 'World',
      );

      expect(posted, isEmpty, reason: 'the master toggle is off');
    });

    test('the master toggle on does not suppress the notification', () async {
      SharedPreferences.setMockInitialValues({
        notificationsMasterEnabledKey: true,
      });

      await NotificationService.showNotification(
        title: 'Hello',
        body: 'World',
      );

      expect(posted, hasLength(1));
    });

    test('a muted channel suppresses only that channel', () async {
      SharedPreferences.setMockInitialValues({
        notificationChannelEnabledKey('budget_alerts'): false,
      });

      await NotificationService.showNotification(
        title: 'Budget',
        body: 'Overspent',
        channelId: 'budget_alerts',
      );
      expect(posted, isEmpty, reason: 'this channel is muted');

      await NotificationService.showNotification(
        title: 'Reminder',
        body: 'Check in',
        channelId: 'reminders',
      );
      expect(
        posted,
        hasLength(1),
        reason: 'another channel must still get through',
      );
      expect(posted.single.channelId, 'reminders');
    });

    test('the channel key is derived from the channel id', () {
      expect(
        notificationChannelEnabledKey('budget_alerts'),
        '${notificationChannelEnabledKeyPrefix}budget_alerts',
      );
    });

    test('the master toggle off beats a channel that is on', () async {
      SharedPreferences.setMockInitialValues({
        notificationsMasterEnabledKey: false,
        notificationChannelEnabledKey('general_notifications'): true,
      });

      await NotificationService.showNotification(
        title: 'Hello',
        body: 'World',
      );

      expect(posted, isEmpty);
    });

    test('a failing post never escapes into the caller', () async {
      // Many callers fire notifications WITHOUT awaiting them. A throw would
      // surface as an unhandled async error in whatever unrelated code
      // happened to be running.
      NotificationService.postOverride = ({
        required String title,
        required String body,
        required String channelId,
        String? payload,
      }) async {
        throw Exception('plugin not registered');
      };

      await expectLater(
        NotificationService.showNotification(
          title: 'Hello',
          body: 'World',
        ),
        completes,
      );
    });
  });
}
