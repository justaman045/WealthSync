import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Utils/controller_session_guard.dart';

/// A stand-in for a signed-in `User`.
class _FakeUser implements User {
  _FakeUser(this.uid, this.email);

  @override
  final String uid;

  @override
  final String? email;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The session guard is the app's defence against cross-account cache
/// contamination.
///
/// The scenario it exists for: the user signs out and signs in as somebody
/// else while a request from the FIRST account is still in flight. When that
/// request resolves, it must NOT write the first account's data into the
/// second account's caches — that is another person's balances, goals and
/// transaction history.
/// Uses the REAL [SessionGuardMixin] — the mixin reads the same overridden
/// current user, so the production logic is what runs here.
class _GuardHost with SessionGuardMixin {}

void main() {
  User? current;

  setUp(() {
    current = null;
    currentUserOverride = () => current;
  });

  tearDown(() {
    currentUserOverride = null;
  });

  group('SessionGuard', () {
    test('a guard captured while signed in is valid while signed in', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();

      expect(guard.uid, 'uid-a');
      expect(guard.email, 'a@example.com');
      expect(guard.isValid, isTrue);
    });

    test('a guard captured for account A is invalid for account B', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();

      // The user signs out and signs in as somebody else while the request
      // from account A is still in flight.
      current = _FakeUser('uid-b', 'b@example.com');

      expect(
        guard.isValid,
        isFalse,
        reason: 'the result of account A\'s request must not be written into '
            'account B\'s caches',
      );
    });

    test('a guard captured for account A is invalid once signed out', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();

      current = null;

      expect(guard.isValid, isFalse);
    });

    test('a guard captured while signed out is valid while signed out', () {
      current = null;
      final guard = SessionGuard();

      expect(guard.uid, isNull);
      expect(guard.email, isNull);
      expect(guard.isValid, isTrue);
    });

    test('a guard captured while signed out is invalid once signed in', () {
      current = null;
      final guard = SessionGuard();

      current = _FakeUser('uid-a', 'a@example.com');

      expect(
        guard.isValid,
        isFalse,
        reason: 'a request that started signed out must not write into the '
            'account that just signed in',
      );
    });

    test('a guard captured while signed out is invalid for a DIFFERENT '
        'signed-in account', () {
      current = null;
      final guard = SessionGuard();

      current = _FakeUser('uid-b', 'b@example.com');

      expect(guard.isValid, isFalse);
    });

    test('the action runs while the session is current', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();
      var ran = false;

      guard.assertOrDiscard(() => ran = true);

      expect(ran, isTrue);
    });

    test('the action is DISCARDED once the session changed', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();
      current = _FakeUser('uid-b', 'b@example.com');
      var ran = false;

      guard.assertOrDiscard(() => ran = true);

      expect(
        ran,
        isFalse,
        reason: 'the stale result must be dropped, not applied to the new '
            'account',
      );
    });

    test('the action is discarded once the user signed out', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final guard = SessionGuard();
      current = null;
      var ran = false;

      guard.assertOrDiscard(() => ran = true);

      expect(ran, isFalse);
    });
  });

  group('SessionGuardMixin', () {
    test('a captured session is current while signed in', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final host = _GuardHost();

      host.captureSession();

      expect(host.isSessionCurrent(), isTrue);
    });

    test('a captured session is stale after an account switch', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final host = _GuardHost();
      host.captureSession();

      current = _FakeUser('uid-b', 'b@example.com');

      expect(host.isSessionCurrent(), isFalse);
    });

    test('a captured session is stale after a sign-out', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final host = _GuardHost();
      host.captureSession();

      current = null;

      expect(host.isSessionCurrent(), isFalse);
    });

    test('a session captured while signed out is current while signed out',
        () {
      current = null;
      final host = _GuardHost();
      host.captureSession();

      expect(host.isSessionCurrent(), isTrue);
    });

    test('a session captured while signed out is stale once signed in', () {
      current = null;
      final host = _GuardHost();
      host.captureSession();

      current = _FakeUser('uid-a', 'a@example.com');

      expect(host.isSessionCurrent(), isFalse);
    });

    test('recapturing the session makes it current again', () {
      current = _FakeUser('uid-a', 'a@example.com');
      final host = _GuardHost();
      host.captureSession();
      current = _FakeUser('uid-b', 'b@example.com');
      expect(host.isSessionCurrent(), isFalse);

      host.captureSession();

      expect(host.isSessionCurrent(), isTrue);
    });
  });
}
