import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_control/Services/update_checker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The update checker compares the running build against the ANDROID release
/// tag and offers the published `.apk`.
///
/// The web build is served from GitHub Pages: it has no APK to install, and
/// an `.apk` cannot update a web page. Comparing the deployed web version
/// against the Android release tag made every web user see "New Update
/// Available!" and "Download & Install", and tapping it downloaded a file
/// that could not do anything for them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Uri> requests;

  setUp(() {
    requests = [];
    SharedPreferences.setMockInitialValues({});
    UpdateChecker.httpClientFactory = () => MockClient((request) async {
          requests.add(request.url);
          return http.Response('{}', 200);
        });
  });

  tearDown(() {
    UpdateChecker.httpClientFactory = null;
    UpdateChecker.supportsInAppUpdateOverride = null;
  });

  group('a build that cannot install an APK', () {
    setUp(() {
      // What `kIsWeb` resolves to on the web build.
      UpdateChecker.supportsInAppUpdateOverride = false;
    });

    test('the automatic check asks the network nothing', () async {
      await UpdateChecker.checkForUpdate();

      expect(
        requests,
        isEmpty,
        reason: 'the web build must not go looking for an APK release',
      );
    });

    test('the manual check reports no APK update', () async {
      final result = await UpdateChecker.checkForUpdateManual();

      expect(result, isFalse);
      expect(requests, isEmpty);
    });

    test('the daily throttle is not stamped either', () async {
      await UpdateChecker.checkForUpdate();

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(UpdateChecker.lastDialogKey),
        isNull,
        reason: 'a check that never ran must not suppress a later one',
      );
    });
  });

  group('a build that can install an APK', () {
    test('the automatic check does ask the network', () async {
      UpdateChecker.supportsInAppUpdateOverride = true;

      await UpdateChecker.checkForUpdate();

      expect(
        requests,
        isNotEmpty,
        reason: 'the release check must still run on a build that can install '
            'the update',
      );
    });
  });
}
