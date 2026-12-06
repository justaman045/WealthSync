// lib/Services/local_backup_service.dart

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:money_control/Services/backup_cipher.dart';
import 'package:money_control/Services/error_handler.dart';
import 'package:money_control/Utils/storage_name.dart';
import 'package:money_control/Utils/transaction_identity.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_io/io.dart';

class LocalBackupService {
  LocalBackupService._();

  static const String _prefsPrefix = 'backup_';

  // ============================
  // BACKUP SCHEDULING
  //
  // A backup is a full server-side read of the whole `transactions`
  // collection, and the write paths call it after every add/edit/delete. Left
  // unthrottled that is one full read per write — O(n^2) reads per session and
  // a large download on the UI isolate during app start. So: one in-flight run
  // per account, a minimum gap between successful runs, and a dirty flag so a
  // write that lands inside either window is still flushed by a trailing run.
  // ============================

  /// Minimum gap between two successful automatic backups of one account.
  /// Mutable only so tests can shorten it.
  static Duration minInterval = const Duration(seconds: 30);

  static final Map<String, Future<void>> _inFlight = {};
  static final Map<String, bool> _dirty = {};
  static final Map<String, DateTime> _lastSuccess = {};
  static final Map<String, Timer> _trailing = {};

  /// Replaces the Firestore read so the scheduling policy is testable without
  /// a live backend (same pattern as `FeatureFlagService.adminOverride`).
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function(String email)? fetchOverride;

  /// Replaces the on-disk write for the same reason.
  @visibleForTesting
  static Future<void> Function(String key, String data)? writeOverride;

  /// Replaces the on-disk *read*, so a test can assert on what a backup run
  /// preserved. The key is the same one [writeOverride] receives:
  /// `backup_<safe-email>` for the live mirror and `backup prev_<safe-email>`
  /// for the preserved pre-deletion snapshot.
  @visibleForTesting
  static Future<String?> Function(String key)? readOverride;

  /// Replaces the backup directory. Unlike the three seams above this one keeps
  /// the *real* read/write path — which is the only way to assert that what
  /// [BackupCipher] produces is what actually lands on disk.
  @visibleForTesting
  static Future<Directory> Function()? backupDirOverride;

  /// Resolves the Firebase uid that owns [email].
  ///
  /// The legacy (pre-collision-fix) storage name is not injective, so a legacy
  /// slot may hold ANOTHER account's data. Ownership of a mirror is proven by
  /// the owner's uid appearing in its rows, and that uid can only come from
  /// the signed-in session — hence this seam.
  @visibleForTesting
  static String? Function(String email)? ownerUidOverride;

  @visibleForTesting
  static void resetSchedulingForTest() {
    for (final t in _trailing.values) {
      t.cancel();
    }
    _inFlight.clear();
    _dirty.clear();
    _lastSuccess.clear();
    _trailing.clear();
    fetchOverride = null;
    writeOverride = null;
    readOverride = null;
    backupDirOverride = null;
    ownerUidOverride = null;
    minInterval = const Duration(seconds: 30);
  }

  /// Clears scheduling state for the given email on sign-out, so a trailing
  /// timer or in-flight backup cannot fire against the previous account.
  static void resetScheduling(String email) {
    final key = _safeName(email);
    _trailing[key]?.cancel();
    _trailing.remove(key);
    _inFlight.remove(key);
    _dirty.remove(key);
    _lastSuccess.remove(key);
  }

  // ============================
  // PUBLIC API
  // ============================

  static Future<int> restoreUserTransactions(String email) async {
    // Restore the *best* snapshot available, not just the current mirror: a
    // mass deletion empties the mirror but leaves the preserved
    // pre-deletion copy behind, and that copy is the one worth writing back.
    final transactions = await bestAvailableBackup(email);
    if (transactions.isEmpty) return 0;
    return _writeTransactions(email, transactions);
  }

  /// Writes [transactions] back into the user's transaction collection.
  ///
  /// Firestore batches are capped at 500 writes — chunk large restores so a
  /// big backup does not fail wholesale.
  static Future<int> _writeTransactions(
    String email,
    List<Map<String, dynamic>> transactions,
  ) async {
    final col = FirebaseFirestore.instance
        .collection('users')
        .doc(email)
        .collection('transactions');
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final currentEmail = email;

    var restored = 0;
    const chunkSize = 499;
    for (var i = 0; i < transactions.length; i += chunkSize) {
      final chunk = transactions.skip(i).take(chunkSize);
      final batch = FirebaseFirestore.instance.batch();
      for (var data in chunk) {
        if (data.containsKey('id')) {
          final docRef = col.doc(data['id']);
          final Map<String, dynamic> writeData = Map.from(data)..remove('id');
          _remapTransactionIdentity(writeData, currentEmail: currentEmail, currentUid: currentUid);
          _restoreDates(writeData);
          batch.set(docRef, writeData, SetOptions(merge: true));
          restored++;
        }
      }
      await batch.commit();
    }
    return restored;
  }

  /// Rewrites senderId/recipientId to the currently signed-in account when
  /// restoring a local mirror taken under a different account/session. Only
  /// fields that look like the owner are rewritten (never guess) so we don't
  /// corrupt split-bill partner ids.
  static void _remapTransactionIdentity(
    Map<String, dynamic> data, {
    required String currentEmail,
    required String currentUid,
  }) {
    remapTransactionIdentity(
      data,
      currentEmail: currentEmail,
      currentUid: currentUid,
    );
  }

  /// Mirrors every call into [email]'s on-device backup.
  ///
  /// [reportErrors] is `true` only for the explicit Settings action, where a
  /// failure is the user's problem and worth a SnackBar. Automatic callers pass
  /// `false`: the write they follow already succeeded, so a red "Backup failed"
  /// banner (which also clears the confirmation SnackBar via
  /// `ErrorHandler._show`) reads as "my transaction did not save".
  ///
  /// [force] skips the throttle window. The explicit Settings action must not
  /// report success for a read that never happened, and it can cancel a pending
  /// trailing run because this read supersedes it.
  static Future<void> backupUserTransactions(
    String userEmail, {
    bool reportErrors = true,
    bool force = false,
  }) {
    if (userEmail.isEmpty) return Future<void>.value();
    final key = _safeName(userEmail);

    // Every caller means "there may be something new to save".
    _dirty[key] = true;

    final active = _inFlight[key];
    if (active != null) return active;

    if (force) {
      _trailing.remove(key)?.cancel();
    } else {
      final elapsed = _sinceLastSuccess(key);
      if (elapsed != null && elapsed < minInterval) {
        // Inside the throttle window: don't read now, flush once it closes.
        _scheduleTrailing(key, userEmail, reportErrors, minInterval - elapsed);
        return Future<void>.value();
      }
    }

    final run = _drain(userEmail, reportErrors: reportErrors, force: force);
    _inFlight[key] = run;
    unawaited(run.whenComplete(() => _inFlight.remove(key)));
    return run;
  }

  /// Runs backups until nothing is dirty. Re-checks [_dirty] after every read
  /// so a write that landed mid-read is never silently dropped.
  static Future<void> _drain(
    String userEmail, {
    required bool reportErrors,
    bool force = false,
  }) async {
    final key = _safeName(userEmail);
    // A forced call reads straight away, but only its first read bypasses the
    // window — the trailing passes stay throttled so it cannot spin.
    var bypassThrottle = force;
    while (_dirty[key] == true) {
      if (!bypassThrottle) {
        final elapsed = _sinceLastSuccess(key);
        if (elapsed != null && elapsed < minInterval) {
          _scheduleTrailing(
            key,
            userEmail,
            reportErrors,
            minInterval - elapsed,
          );
          return;
        }
      }
      bypassThrottle = false;
      _dirty[key] = false;
      final ok = await _attemptBackup(userEmail, reportErrors: reportErrors);
      if (ok) _lastSuccess[key] = DateTime.now();
      // A failed read already burned its retries; stop rather than spin.
      if (!ok) return;
    }
  }

  static void _scheduleTrailing(
    String key,
    String userEmail,
    bool reportErrors,
    Duration delay,
  ) {
    if (_trailing.containsKey(key)) return;
    if (delay <= Duration.zero) delay = const Duration(milliseconds: 1);
    _trailing[key] = Timer(delay, () {
      _trailing.remove(key);
      unawaited(backupUserTransactions(userEmail, reportErrors: reportErrors));
    });
  }

  static Duration? _sinceLastSuccess(String key) {
    final last = _lastSuccess[key];
    if (last == null) return null;
    return DateTime.now().difference(last);
  }

  /// One read + encode + atomic write, with the historical 3-attempt backoff.
  /// Returns whether the backup is now on disk.
  static Future<bool> _attemptBackup(
    String userEmail, {
    required bool reportErrors,
  }) async {
    const maxRetries = 3;
    for (int attempt = 0; attempt < maxRetries; attempt++) {
      try {
        final list = await _fetchAll(userEmail);
        final preserved = await _preserveIfShrunk(userEmail, list);
        if (!preserved) {
          // The previous snapshot could not be SEALED, so the mirror write
          // would fail for the same reason. Abandon this run rather than
          // overwrite the mirror with a snapshot whose history could not be
          // preserved.
          debugPrint(
            '[LocalBackupService] keeping the current mirror: the previous '
            'snapshot could not be preserved',
          );
          return false;
        }
        final written = await _writeData(
          userEmail,
          jsonEncode(list),
          reportErrors: reportErrors,
        );
        if (!written) {
          // The keystore is unavailable, so the mirror could not be sealed and
          // nothing was written. Failing fast — a retry cannot conjure the
          // key — and reporting the failure, so the throttle does NOT record
          // a success (it would then skip the next backups for a minute).
          debugPrint(
            '[LocalBackupService] backup not written: the mirror could not be '
            'sealed',
          );
          return false;
        }
        debugPrint(
          '[LocalBackupService] Backup success: ${list.length} items for $userEmail',
        );
        return true;
      } catch (e) {
        debugPrint('[LocalBackupService] Backup attempt ${attempt + 1} failed: $e');
        if (attempt < maxRetries - 1) {
          await Future.delayed(Duration(seconds: 2 * (attempt + 1)));
        }
      }
    }
    debugPrint('[LocalBackupService] All backup attempts failed for $userEmail');
    if (reportErrors) {
      ErrorHandler.showError('Backup failed. Data is safe in the cloud.', title: 'Backup');
    }
    return false;
  }

  // ============================
  // PRE-DELETION PRESERVATION
  //
  // The automatic backup runs after every write and *overwrites* the only copy
  // it keeps. That is harmless while the data only grows — but it is exactly
  // wrong after a mass deletion: the very next write replaces the pre-deletion
  // history with the emptied one, and the recovery path is gone. On
  // 2026-10-21 that is the sequence that destroyed 791 transactions: the
  // account was wiped, the next write fired the automatic backup, and the
  // only local copy was overwritten with the empty collection.
  //
  // So a shrinking backup preserves the previous snapshot in a second slot
  // instead of destroying it. The preserved copy is only replaced by a
  // *larger* one, so the most complete history always survives.
  // ============================

  /// Keeps the previous snapshot when the new backup would LOSE documents.
  ///
  /// The comparison is by document identity, not by count. A count-only guard
  /// missed the case that actually destroys history: a mass deletion
  /// immediately followed by an equal number of new rows leaves the count
  /// unchanged, so the guard saw "not smaller" and overwrote the only complete
  /// copy of the pre-deletion history. "Shrunk" now means "a document that was
  /// in the previous snapshot is missing from the new one".
  ///
  /// The preserved slot is only replaced when the live mirror holds everything
  /// the preserved slot holds (plus more). The preserved slot is by
  /// construction the OLDER, more complete copy — replacing it with a subset
  /// would throw away exactly the rows it was kept for.
  ///
  /// Returns whether the live mirror may be overwritten: false when the
  /// preserve could not be SEALED (the keystore is unavailable), because the
  /// mirror write would fail for the same reason and the previous snapshot
  /// must not be overwritten by a snapshot that cannot be preserved.
  ///
  /// A plain write error does NOT block the backup: the guard is best-effort,
  /// and a broken guard must not cost the user their backup.
  ///
  /// Best-effort: a failure here must never fail the backup itself, so every
  /// error is swallowed after being logged.
  static Future<bool> _preserveIfShrunk(
    String email,
    List<Map<String, dynamic>> next,
  ) async {
    try {
      final currentRaw = await _readData(email);
      if (currentRaw == null) return true;

      final currentIds = _documentKeys(currentRaw);
      final nextIds = next.map(_documentKeyOf).toSet();
      // Not a shrink — every document of the previous snapshot is still there.
      if (currentIds.every(nextIds.contains)) return true;

      final preservedRaw = await _readPreservedData(email);
      if (preservedRaw != null) {
        final preservedIds = _documentKeys(preservedRaw);
        // The preserved slot already holds documents the live mirror has
        // lost — keep it.
        if (!preservedIds.every(currentIds.contains)) return true;
      }

      final written = await _writePreservedData(email, currentRaw);
      if (!written) {
        debugPrint(
          '[LocalBackupService] the previous snapshot could not be preserved '
          '(keystore unavailable)',
        );
        return false;
      }
      debugPrint(
        '[LocalBackupService] Preserved pre-deletion backup '
        '(${currentIds.length} items, now ${nextIds.length}) for $email',
      );
      return true;
    } catch (e) {
      debugPrint('[LocalBackupService] preserve-on-shrink failed: $e');
      return true;
    }
  }

  /// The identity of every document in a stored snapshot payload.
  ///
  /// Empty when the payload cannot be parsed: an unreadable snapshot is not
  /// evidence of anything, so it must not trigger a preserve.
  static Set<String> _documentKeys(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded
          .whereType<Map>()
          .map((d) => _documentKeyOf(Map<String, dynamic>.from(d)))
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  /// The identity of one stored document.
  ///
  /// The Firestore id when the row has one, and the row's own content
  /// otherwise — a legacy payload written before ids were recorded still has
  /// to be comparable, and two different rows must not collapse onto one key.
  static String _documentKeyOf(Map<String, dynamic> doc) {
    final id = doc['id'];
    if (id is String && id.isNotEmpty) return 'id:$id';
    try {
      return 'raw:${jsonEncode(doc)}';
    } catch (_) {
      return 'raw:${doc.toString()}';
    }
  }

  /// The authoritative read: raw documents straight from the server.
  ///
  /// Deliberately not derived from `TransactionController.transactions` and not
  /// given the listener's `orderBy('createdAt')` — docs missing that field
  /// (SMS imports, older rows) would drop out of an ordered query, and this is
  /// the recovery path. Cost is bounded by [minInterval] instead.
  static Future<List<Map<String, dynamic>>> _fetchAll(String userEmail) async {
    final override = fetchOverride;
    if (override != null) return override(userEmail);

    final col = FirebaseFirestore.instance
        .collection('users')
        .doc(userEmail)
        .collection('transactions');
    final snap = await col.get(const GetOptions(source: Source.server));
    return snap.docs
        .map((d) => {'id': d.id, ..._convertFirestoreTypes(d.data())})
        .toList();
  }

  static Future<List<Map<String, dynamic>>> readUserTransactionsBackup(
    String email,
  ) async {
    try {
      final raw = await _readData(email);
      if (raw == null) return [];
      final data = jsonDecode(raw);
      if (data is! List) return [];
      return List<Map<String, dynamic>>.from(data);
    } catch (e) {
      debugPrint("[LocalBackupService] read error: $e");
      ErrorHandler.showError('Could not read local backup. Please try again.', title: 'Restore');
      return [];
    }
  }

  /// Whether a non-empty backup exists for this email on this device. Lets the
  /// UI tell "no backup yet" apart from a successful-but-empty restore.
  ///
  /// Checks the preserved pre-deletion snapshot too: after a mass deletion the
  /// current mirror is empty but the preserved copy still holds the history,
  /// and reporting "no backup found" there would send the user away from the
  /// one thing that can bring their data back.
  static Future<bool> hasUserBackup(String email) async {
    final transactions = await bestAvailableBackup(email);
    return transactions.isNotEmpty;
  }

  /// The preserved (pre-deletion) snapshot for this email, if any.
  static Future<List<Map<String, dynamic>>> readPreservedBackup(
    String email,
  ) async {
    try {
      final raw = await _readPreservedData(email);
      if (raw == null) return [];
      final data = jsonDecode(raw);
      if (data is! List) return [];
      return List<Map<String, dynamic>>.from(data);
    } catch (e) {
      debugPrint("[LocalBackupService] preserved read error: $e");
      return [];
    }
  }

  /// Whether a preserved pre-deletion snapshot is available.
  static Future<bool> hasPreservedBackup(String email) async {
    final list = await readPreservedBackup(email);
    return list.isNotEmpty;
  }

  /// The most complete on-device snapshot: the current mirror, unless the
  /// preserved pre-deletion copy holds more documents.
  ///
  /// This is what the restore path uses. After a mass deletion the mirror is
  /// empty and the preserved copy holds the pre-deletion history, so a plain
  /// "restore the mirror" would report "0 transactions restored" while the
  /// data was sitting right there.
  ///
  /// "More documents" is decided by IDENTITY, not by count: a mass deletion
  /// followed by an equal number of new rows leaves both snapshots with the
  /// same number of documents and completely different contents, and a
  /// count-only comparison then picked the mirror — dropping the pre-deletion
  /// history from the restore. The preserved copy wins whenever it holds a
  /// document the mirror does not; the mirror wins when it holds one the
  /// preserved copy does not.
  static Future<List<Map<String, dynamic>>> bestAvailableBackup(
    String email,
  ) async {
    final current = await readUserTransactionsBackup(email);
    final preserved = await readPreservedBackup(email);
    if (preserved.isEmpty) return current;
    if (current.isEmpty) return preserved;
    final currentKeys = current.map(_documentKeyOf).toSet();
    final preservedKeys = preserved.map(_documentKeyOf).toSet();
    if (preservedKeys.difference(currentKeys).isNotEmpty) return preserved;
    if (currentKeys.difference(preservedKeys).isNotEmpty) return current;
    return preserved.length > current.length ? preserved : current;
  }

  /// Deletes every on-device copy of [userEmail]'s transactions.
  ///
  /// The legacy (pre-collision-fix) slots are only deleted when this account
  /// can prove it owns them. Their storage name is not unique per account, so
  /// an unclaimed legacy slot may hold ANOTHER account's only copy of its
  /// history — deleting it would destroy data that has nowhere else to live.
  /// The account-deletion and data-erase flows run while the account is still
  /// signed in, so their own legacy slot IS provable and is removed.
  static Future<void> clearUserBackup(String userEmail) async {
    final ownsLegacyMirror =
        await _legacySlotIsOwned(userEmail, preserved: false);
    final ownsLegacyPreserved =
        await _legacySlotIsOwned(userEmail, preserved: true);
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey(userEmail));
      await prefs.remove(_preservedPrefsKey(userEmail));
      if (ownsLegacyMirror) {
        await prefs.remove(_legacyPrefsKey(userEmail));
      }
      if (ownsLegacyPreserved) {
        await prefs.remove(_legacyPreservedPrefsKey(userEmail));
      }
      return;
    }
    for (final file in [
      await _transactionsFile(userEmail),
      await _preservedFile(userEmail),
    ]) {
      if (await file.exists()) await file.delete();
    }
    if (ownsLegacyMirror) {
      final legacy = await _legacyTransactionsFile(userEmail);
      if (await legacy.exists()) await legacy.delete();
    }
    if (ownsLegacyPreserved) {
      final legacy = await _legacyPreservedFile(userEmail);
      if (await legacy.exists()) await legacy.delete();
    }
  }

  /// Whether the legacy slot for [email] holds a payload this account owns.
  static Future<bool> _legacySlotIsOwned(
    String email, {
    required bool preserved,
  }) async {
    final raw = await _readLegacyRaw(email, preserved: preserved);
    if (raw == null) return false;
    final payload = await BackupCipher.open(raw);
    if (payload == null) return false;
    return _legacyMirrorBelongsTo(email, payload);
  }

  // ============================
  // HELPERS
  // ============================

  static String _prefsKey(String email) => '$_prefsPrefix${_safeName(email)}';

  /// The key an install written before the collision fix used.
  ///
  /// Kept so an existing backup is still found: the live mirror is rebuilt
  /// from the cloud on the next write, but the PRESERVED pre-deletion
  /// snapshot is not — orphaning it would throw away the one copy of the
  /// history a mass deletion removed.
  static String _legacyPrefsKey(String email) =>
      '$_prefsPrefix${_legacySafeName(email)}';

  /// Key of the preserved pre-deletion snapshot. Deliberately a *different*
  /// key from [_prefsKey] so it maps to a different preference on web and a
  /// different file on disk.
  ///
  /// The space in the marker is load-bearing: a sanitized email contains only
  /// `[A-Za-z0-9_~]`, so a key holding a space can never collide with the key
  /// of a real account whose name happens to start with "preserved". Without
  /// it, an account called `preserved_a@b.com` would share a key with the
  /// preserved snapshot of `a@b.com` and the two would overwrite each other.
  static String _preservedPrefsKey(String email) =>
      '$_prefsPrefix preserved ${_safeName(email)}';

  /// The preserved snapshot's key before the collision fix.
  static String _legacyPreservedPrefsKey(String email) =>
      '$_prefsPrefix preserved ${_legacySafeName(email)}';

  /// The preserved snapshot's file. Kept separate from [_transactionsFile] so
  /// the two snapshots can never overwrite each other.
  static Future<File> _preservedFile(String email) async {
    final dir = await _backupDir();
    return File('${dir.path}/${debugPreservedFileName(email)}');
  }

  /// The preserved snapshot's file before the collision fix.
  static Future<File> _legacyPreservedFile(String email) async {
    final dir = await _backupDir();
    return File('${dir.path}/txprev_${_legacySafeName(email)}.json');
  }

  /// The storage key of the live mirror. Exposed so a test can assert on the
  /// two slots without hardcoding the key format.
  @visibleForTesting
  static String debugCurrentKey(String email) => _prefsKey(email);

  /// The storage key of the preserved pre-deletion snapshot.
  @visibleForTesting
  static String debugPreservedKey(String email) => _preservedPrefsKey(email);

  /// The file name of the live mirror for [email].
  ///
  /// The storage name carries a digest of the full address, so it cannot be
  /// hardcoded in a test without the test drifting from the service.
  @visibleForTesting
  static String debugTransactionsFileName(String email) =>
      'tx_${_safeName(email)}.json';

  /// The file name of the preserved pre-deletion snapshot for [email].
  @visibleForTesting
  static String debugPreservedFileName(String email) =>
      'txprev_${_safeName(email)}.json';

  /// Reads the preserved snapshot.
  ///
  /// It does not go through [_readData]: that helper reconstructs the email
  /// from the key, and the "prev" marker would end up baked into the file
  /// name — so the preserved file would be written as `txprev_prev_…` while
  /// [clearUserBackup] deleted `txprev_…`, and the copy would survive
  /// deletion.
  ///
  /// The pre-collision-fix location is read as a fallback, so a backup that
  /// was written before the fix is still found — but only when this account
  /// can prove it owns it (see [_readSlot]).
  static Future<String?> _readPreservedData(String email) async {
    return _readSlot(email, preserved: true);
  }

  /// Writes the preserved snapshot. Routed through the same test seam as
  /// [_writeData] so a test can observe both slots.
  ///
  /// Returns whether the snapshot reached the disk: a keystore failure means
  /// nothing was written, and the caller must not overwrite the live mirror
  /// then (the preserved slot is the only copy of the pre-deletion history).
  static Future<bool> _writePreservedData(
    String email,
    String data,
  ) async {
    final override = writeOverride;
    if (override != null) {
      await override(_preservedPrefsKey(email), data);
      return true;
    }
    final payload = await BackupCipher.seal(data);
    if (payload == null) {
      debugPrint(
          '[LocalBackupService] refusing to write unencrypted preserved backup (keystore unavailable)');
      return false;
    }
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_preservedPrefsKey(email), payload);
      return true;
    }
    final file = await _preservedFile(email);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(payload);
    await tmp.rename(file.path);
    return true;
  }

  /// Reads the live mirror for [email].
  ///
  /// The pre-collision-fix location is read as a fallback, so a backup that
  /// was written before the fix is still found. The live mirror is rebuilt
  /// from the cloud on the next write, so the fallback only matters until
  /// then — but the PRESERVED snapshot has no such automatic rebuild, which
  /// is why it has its own fallback in [_readPreservedData].
  static Future<String?> _readData(String email) async {
    return _readSlot(email, preserved: false);
  }

  /// Reads one storage slot for [email]: the collision-free name first, and
  /// the legacy name only as a fallback.
  ///
  /// The legacy name is NOT injective — `a.b@c.com` and `a_b@c.com` both
  /// became `a_b_c_com` — so a legacy slot can hold ANOTHER account's mirror.
  /// Reading it unconditionally would hand one account another account's
  /// financial history on a shared device; deleting it unconditionally (see
  /// [clearUserBackup]) would destroy that account's only copy of its own
  /// history.
  ///
  /// So the legacy slot is only used when this account can PROVE it owns it:
  /// a mirror row names the owner's Firebase uid (`senderId` for an expense,
  /// `recipientId` for an income), so a payload that names the signed-in
  /// account's uid is that account's. A payload that names only another
  /// account's uid — or no uid at all — cannot be attributed and is treated
  /// as "there is nothing there".
  static Future<String?> _readSlot(
    String email, {
    required bool preserved,
  }) async {
    final override = readOverride;
    final currentKey =
        preserved ? _preservedPrefsKey(email) : _prefsKey(email);

    String? raw;
    var legacy = false;
    if (override != null) {
      raw = await override(currentKey);
      if (raw == null) {
        raw = await _readLegacyRaw(email, preserved: preserved);
        legacy = raw != null;
      }
    } else if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(currentKey);
      if (raw == null) {
        raw = await _readLegacyRaw(email, preserved: preserved);
        legacy = raw != null;
      }
    } else {
      final file =
          preserved ? await _preservedFile(email) : await _transactionsFile(email);
      if (await file.exists()) {
        raw = await file.readAsString();
      } else {
        raw = await _readLegacyRaw(email, preserved: preserved);
        if (raw == null) return null;
        legacy = true;
      }
    }
    if (raw == null) return null;
    // Everything above this line is storage; the caller must never see the
    // envelope. Legacy plaintext payloads pass straight through.
    final payload = await BackupCipher.open(raw);
    if (payload == null) return null;
    if (legacy && !_legacyMirrorBelongsTo(email, payload)) {
      debugPrint(
        '[LocalBackupService] ignoring a legacy backup slot that $email does '
        'not own (the legacy storage name is not unique per account)',
      );
      return null;
    }
    return payload;
  }

  /// The raw contents of the legacy (pre-collision-fix) slot for [email].
  static Future<String?> _readLegacyRaw(
    String email, {
    required bool preserved,
  }) async {
    final override = readOverride;
    if (override != null) {
      return override(
        preserved ? _legacyPreservedPrefsKey(email) : _legacyPrefsKey(email),
      );
    }
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(
        preserved ? _legacyPreservedPrefsKey(email) : _legacyPrefsKey(email),
      );
    }
    final file = preserved
        ? await _legacyPreservedFile(email)
        : await _legacyTransactionsFile(email);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// Whether a legacy mirror payload belongs to [email].
  ///
  /// Ownership is proven by the owner's uid appearing in a row: an expense
  /// carries it as `senderId`, an income as `recipientId`. A payload that
  /// names no uid at all (a mirror written before ids were recorded) cannot
  /// be attributed, so it is not claimed either — an unattributable file is
  /// exactly the file that might belong to a colliding address.
  static bool _legacyMirrorBelongsTo(String email, String raw) {
    final uid = _ownerUid(email);
    if (uid == null || uid.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      for (final item in decoded) {
        if (item is! Map) continue;
        if (item['senderId'] == uid || item['recipientId'] == uid) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// The Firebase uid that owns [email], or null when [email] is not the
  /// signed-in account.
  static String? _ownerUid(String email) {
    final override = ownerUidOverride;
    if (override != null) return override(email);
    try {
      final user = FirebaseAuth.instance.currentUser;
      final current = user?.email;
      if (user == null || current == null) return null;
      if (current.toLowerCase() != email.toLowerCase()) return null;
      return user.uid;
    } catch (_) {
      return null;
    }
  }

  /// Writes the live mirror.
  ///
  /// Returns whether the mirror reached the disk. A keystore failure means
  /// nothing was written: the caller must report the failure instead of
  /// recording a successful backup (the throttle would then skip the next
  /// backups for a minute, leaving the mirror silently stale).
  ///
  /// [reportErrors] decides whether the user is told: the automatic backup
  /// runs after every transaction write, so a permanently unavailable
  /// keystore must not pop an error on each one.
  static Future<bool> _writeData(
    String email,
    String data, {
    required bool reportErrors,
  }) async {
    final override = writeOverride;
    if (override != null) {
      await override(_prefsKey(email), data);
      return true;
    }
    // Sealed before it touches the disk: the mirror is a full copy of the
    // user's history and must not sit in the sandbox in the clear. Fail closed
    // if the keystore is unavailable rather than writing plaintext financial data.
    final payload = await BackupCipher.seal(data);
    if (payload == null) {
      debugPrint(
          '[LocalBackupService] refusing to write unencrypted transaction mirror (keystore unavailable)');
      if (reportErrors) {
        ErrorHandler.showError(
          'Unable to secure backup. Transaction backup disabled.',
          title: 'Backup');
      }
      return false;
    }
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey(email), payload);
      return true;
    }
    final file = await _transactionsFile(email);
    // Write-then-rename: a kill (or a concurrent run) mid-write can no longer
    // leave a half-written backup behind for the restore path to read.
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(payload);
    await tmp.rename(file.path);
    return true;
  }

  /// Converts all Firestore-specific types into JSON-safe values
  static Map<String, dynamic> _convertFirestoreTypes(
    Map<String, dynamic> data,
  ) {
    final result = <String, dynamic>{};

    data.forEach((key, value) {
      if (value is Timestamp) {
        result[key] = value.toDate().toIso8601String();
      } else if (value is DateTime) {
        result[key] = value.toIso8601String();
      } else if (value is Map) {
        result[key] = _convertFirestoreTypes(
          Map<String, dynamic>.from(value),
        );
      } else if (value is List) {
        result[key] = value.map((item) {
          if (item is Map) return _convertFirestoreTypes(Map<String, dynamic>.from(item));
          if (item is Timestamp) return item.toDate().toIso8601String();
          if (item is DateTime) return item.toIso8601String();
          return item;
        }).toList();
      } else {
        result[key] = value;
      }
    });

    return result;
  }

  /// Field names that hold a real date, so an ISO string in them must come back
  /// as a Timestamp. Grounded in the `lib/Models` field names: a blanket
  /// "any ISO-looking string" rule silently rewrote free text, so a note like
  /// "2026-01-15T10:00 was the party" was replaced by a Timestamp on restore.
  static const Set<String> _dateFieldNames = {
    'date',
    'datelent',
    'duedate',
    'enddate',
    'startdate',
    'nextduedate',
    'laststreakdate',
    'lastpaymentdate',
    'maturitydate',
    'targetdate',
    'expirydate',
    'expiresat',
    'expiredat',
    'cancelledat',
    'trialenddate',
    'createdat',
    'updatedat',
    'lastupdated',
    'timestamp',
  };

  /// Free-text fields win over the suffix rules, so a field ever named
  /// `...Date` that actually stores prose still restores as prose.
  static const Set<String> _freeTextFields = {
    'note',
    'notes',
    'title',
    'description',
    'name',
    'merchant',
    'reason',
    'comment',
    'message',
    'body',
    'text',
    'label',
  };

  static bool _isDateField(String key) {
    final k = key.toLowerCase();
    if (_freeTextFields.contains(k)) return false;
    if (_dateFieldNames.contains(k)) return true;
    return k.endsWith('date') || k.endsWith('dates') || k.endsWith('timestamp');
  }

  /// Assigns a restored Timestamp, tolerating a container whose element type
  /// is pinned to [String]. Dart infers a string-literal map as
  /// `Map<String, String>`, which still passes an `is Map<String, dynamic>`
  /// test but throws on write.
  static void _assignRestored(Object target, Object key, Object value) {
    try {
      if (target is Map) {
        target[key] = value;
      } else if (target is List) {
        target[key as int] = value;
      }
    } catch (e) {
      debugPrint('Skipped date restore for "$key": $e');
    }
  }

  /// Converts ISO8601 strings back to Timestamp values, recursing into nested
  /// maps and lists.
  ///
  /// Every conversion is gated on the *owning* field name matching
  /// [_isDateField] — a blanket "any ISO-looking string" rule used to destroy
  /// free text such as a note reading "2026-01-15T10:00 was the party". List
  /// items have no key of their own, so they inherit the name of the field
  /// holding the list: a bare ISO string in a list is far more likely to be a
  /// note than a date, and a missed conversion only leaves a readable string.
  static void _restoreDates(Map<dynamic, dynamic> data) {
    data.forEach((key, value) {
      final name = key is String ? key : '$key';
      if (value is String) {
        if (_isDateField(name) && _looksLikeIsoDate(value)) {
          _assignRestored(data, key, Timestamp.fromDate(DateTime.parse(value)));
        }
      } else if (value is Map) {
        _restoreDates(value);
      } else if (value is List) {
        final dateList = _isDateField(name);
        // Converted on a copy and reassigned: a string-literal list is inferred
        // as List<String>, which cannot hold a Timestamp in place.
        final copy = List<dynamic>.of(value);
        for (var i = 0; i < copy.length; i++) {
          final item = copy[i];
          if (item is String) {
            if (dateList && _looksLikeIsoDate(item)) {
              copy[i] = Timestamp.fromDate(DateTime.parse(item));
            }
          } else if (item is Map) {
            _restoreDates(item);
          }
        }
        _assignRestored(data, key, copy);
      }
    });
  }

  /// Test seam for [_restoreDates].
  @visibleForTesting
  static void debugRestoreDates(Map<dynamic, dynamic> data) => _restoreDates(data);

  static bool _looksLikeIsoDate(String s) {
    return RegExp(r'\d{4}-\d{2}-\d{2}T').hasMatch(s);
  }

  /// Mobile-only: the two backup slots are files in the app documents
  /// directory. Web keeps its mirror in SharedPreferences and never reaches
  /// this method.
  static Future<Directory> _backupDir() async {
    final override = backupDirOverride;
    if (override != null) return override();
    final baseDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${baseDir.path}/money_control_backups');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// The readable, filesystem-safe part of a storage name — the name an
  /// install BEFORE the collision fix used.
  ///
  /// NOT injective on its own: `a.b@c.com` and `a_b@c.com` both become
  /// `a_b_c_com`. It is only ever used together with the digest below, and
  /// for the legacy read fallbacks — where it MUST stay exactly as it was,
  /// or a file an older install wrote would no longer be found.
  static String _legacySafeName(String email) =>
      email.replaceAll('.', '_').replaceAll('@', '_');

  /// The readable part of a storage name.
  ///
  /// Strictly `[A-Za-z0-9_]`, so it can never contain the `~` separator the
  /// digest is joined with. The legacy name above is looser (it only replaced
  /// `.` and `@`), which is why the two can differ for an address with other
  /// punctuation — the legacy name is only ever used to FIND an old file.
  static String _readableName(String email) =>
      email.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');

  /// The collision-free storage name for [email].
  ///
  /// The readable part alone collapsed distinct accounts onto one file, so
  /// one account's mirror overwrote the other's and a restore could copy
  /// another account's transactions into the signed-in account. The digest
  /// of the full address makes the name unique per account.
  static String _safeName(String email) =>
      uniqueStorageName(_readableName(email), email);

  static Future<File> _transactionsFile(String email) async {
    final dir = await _backupDir();
    return File('${dir.path}/${debugTransactionsFileName(email)}');
  }

  /// The live mirror's file before the collision fix.
  static Future<File> _legacyTransactionsFile(String email) async {
    final dir = await _backupDir();
    return File('${dir.path}/tx_${_legacySafeName(email)}.json');
  }
}
