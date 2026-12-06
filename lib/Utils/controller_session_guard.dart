import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// The signed-in user the guards read.
///
/// `null` = the real `FirebaseAuth.instance.currentUser`. Set it to drive a
/// guard without a Firebase app — `FirebaseAuth.instance` throws "No Firebase
/// App '[DEFAULT]' has been created" in a unit test, which made this whole
/// class untestable.
User? _currentUser() => currentUserOverride?.call();

/// Test seam: the signed-in user the session guards read.
///
/// `null` = the real one. Set it to a function returning the user (or null)
/// to simulate a sign-out or an account switch.
@visibleForTesting
User? Function()? currentUserOverride;

/// Captures the authenticated session at the moment an async operation
/// starts and verifies it is still current before mutating state or caches.
/// Prevents cross-account cache contamination when a user signs out/signs
/// in quickly or a request from account A resolves after switching to B.
class SessionGuard {
  SessionGuard() {
    final user = _currentUser();
    email = user?.email;
    uid = user?.uid;
  }

  String? email;
  String? uid;

  bool get isValid {
    final user = _currentUser();
    if (email == null && uid == null) return user == null;
    if (user == null) return false;
    if (uid != null && user.uid == uid) return true;
    if (email != null && user.email == email) return true;
    return false;
  }

  void assertOrDiscard(void Function() action) {
    if (!isValid) {
      debugPrint('[SessionGuard] Discarding result for stale session');
      return;
    }
    action();
  }
}

mixin SessionGuardMixin {
  String? _sessionEmail;
  String? _sessionUid;

  void captureSession() {
    final user = _currentUser();
    _sessionEmail = user?.email;
    _sessionUid = user?.uid;
  }

  bool isSessionCurrent() {
    final user = _currentUser();
    if (_sessionEmail == null && _sessionUid == null) return user == null;
    if (user == null) return false;
    if (_sessionUid != null && user.uid == _sessionUid) return true;
    if (_sessionEmail != null && user.email == _sessionEmail) return true;
    return false;
  }
}
