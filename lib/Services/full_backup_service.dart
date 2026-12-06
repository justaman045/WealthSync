// lib/Services/full_backup_service.dart

import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:money_control/Models/backup_archive.dart';
import 'package:money_control/Services/app_analytics.dart';
import 'package:money_control/Services/backup_cipher.dart';
import 'package:money_control/Services/cache_service.dart';
import 'package:money_control/Services/user_service.dart';
import 'package:money_control/Utils/storage_name.dart';
import 'package:path_provider/path_provider.dart';
import 'package:universal_io/io.dart';

/// Result of [FullBackupService.download].
///
/// On web `FilePicker.saveFile()` returns `null` even when the browser
/// successfully downloaded the file, so `saved` is true whenever the picker
/// did not report an explicit cancellation: a non-null path on mobile/desktop,
/// or any result on web.
class DownloadResult {
  /// True when the archive was handed to the platform for saving.
  final bool saved;

  /// The saved file path (mobile/desktop), or null on web / cancellation.
  final String? path;

  const DownloadResult({required this.saved, required this.path});
}

/// Complete account backup: capture every collection, hand the user a file, and
/// rebuild the account from that file.
///
/// Why this exists, in one paragraph: on 2026-10-21 the integration harness
/// deleted 34 subcollections (791 transactions, 23 categories, 13 goals, all
/// budgets and wealth) from a live account. Nothing was recoverable — the only
/// "backup" in the app is `LocalBackupService`, which mirrors transactions to a
/// device-local file that *it overwrites on every launch*, and the GDPR export
/// is a read-only dump with no import path. Firestore PITR was unavailable
/// (paid tier). A user who can download a complete archive they physically hold
/// can always get back to where they were.
///
/// Scope: `UserService.subcollections` (41 collections — the same list the
/// account-deletion flow uses, so backup and delete can never drift), plus the
/// `users/{email}` profile document and the `wealth/portfolio` summary.
class FullBackupService {
  FullBackupService._();

  /// Firestore batches cap at 500 writes.
  static const int _batchSize = 400;

  /// Error codes that mean "the server refused this document", as opposed to
  /// "the request never got through".
  ///
  /// Only the first kind is worth retrying document by document. A batch that
  /// failed because the network dropped would fail the same way 400 times
  /// over, so the retry is reserved for a batch the rules actually rejected.
  static const Set<String> _documentRejectionCodes = {
    'permission-denied',
    'invalid-argument',
    'failed-precondition',
    'out-of-range',
  };

  /// Whether [error] means a document was refused, so the batch can be
  /// retried one document at a time.
  static bool _isDocumentRejection(Object error) {
    if (error is FirebaseException) {
      return _documentRejectionCodes.contains(error.code);
    }
    // Anything else (a test seam, an unexpected SDK error) is treated as a
    // rejection so the per-document path is still exercised rather than
    // silently dropping the chunk.
    return true;
  }

  /// `file_picker` refuses very large buffers on some platforms and the
  /// share/intent path is worse; warn rather than fail so the user still gets
  /// their data.
  static const int largeArchiveWarningBytes = 20 * 1024 * 1024;

  // ============================
  // TEST SEAMS
  // ============================

  /// Replaces the collection read so capture is testable without a backend.
  /// Signature: (email, collectionName) -> documents (each with [BackupArchive.idField]).
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function(String, String)?
  fetchCollectionOverride;

  /// Replaces the profile read.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String)? fetchProfileOverride;

  /// Replaces the portfolio read.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String)? fetchPortfolioOverride;

  /// Replaces the write of one document. Signature: (path, data).
  @visibleForTesting
  static Future<void> Function(String, Map<String, dynamic>)? writeOverride;

  /// Replaces the *batch* write used for subcollection restores. Signature:
  /// (email, collection, docs), where each doc is
  /// `{'_docId': String, '_data': Map<String, dynamic>}`.
  ///
  /// The real path commits a Firestore batch, which is atomic. A test uses
  /// this seam to capture the calls, and to make the batch fail so the
  /// per-document fallback can be exercised.
  @visibleForTesting
  static Future<void> Function(
    String email,
    String collection,
    List<Map<String, dynamic>> docs,
  )? batchWriteOverride;

  /// Replaces the single-document write used by the per-document fallback
  /// that runs when a batch is rejected. Signature: (email, collection,
  /// docId, data).
  @visibleForTesting
  static Future<void> Function(
    String email,
    String collection,
    String docId,
    Map<String, dynamic> data,
  )? docWriteOverride;

  /// Replaces the signed-in account lookup, so a restore can be tested
  /// without a Firebase app. Null means "read it from FirebaseAuth".
  @visibleForTesting
  static String? signedInEmailOverride;

  /// Replaces the "list collections" source. Defaults to
  /// `UserService.subcollections`.
  @visibleForTesting
  static List<String>? collectionsOverride;

  /// Replaces cache invalidation after a restore. The real path needs an
  /// initialized `LocalCacheService` (SharedPreferences + package info), which
  /// a pure unit test has no reason to stand up.
  @visibleForTesting
  static Future<void> Function(String key)? cacheInvalidateOverride;

  /// Replaces the directory the automatic snapshot is stored in. The real
  /// path needs `path_provider`, which a pure unit test has no reason to
  /// stand up; a test points this at a temp directory instead.
  @visibleForTesting
  static Future<Directory> Function()? snapshotDirOverride;

  @visibleForTesting
  static void resetForTest() {
    fetchCollectionOverride = null;
    fetchProfileOverride = null;
    fetchPortfolioOverride = null;
    writeOverride = null;
    batchWriteOverride = null;
    docWriteOverride = null;
    signedInEmailOverride = null;
    collectionsOverride = null;
    cacheInvalidateOverride = null;
    snapshotDirOverride = null;
  }

  static List<String> get _collections =>
      collectionsOverride ?? UserService.subcollections;

  // ============================
  // CAPTURE
  // ============================

  /// Reads every collection for [email] and returns an in-memory archive.
  ///
  /// One failed collection read is recorded in the returned archive as an empty
  /// list *and* surfaced through [onCollectionError] rather than aborting the
  /// whole backup: a partial backup the user knows about beats no backup. The
  /// caller decides whether to warn.
  static Future<BackupArchive> capture(
    String email, {
    void Function(String collection, Object error)? onCollectionError,
    String appVersion = '',
  }) async {
    final collections = <String, List<Map<String, dynamic>>>{};

    for (final name in _collections) {
      try {
        collections[name] = await _fetchCollection(email, name);
      } catch (e, s) {
        debugPrint('[FullBackupService] collection "$name" failed: $e');
        AppAnalytics.recordError(
          e,
          s,
          reason: 'full_backup_collection_failed',
          context: {'collection': name},
        );
        collections[name] = const [];
        onCollectionError?.call(name, e);
      }
    }

    Map<String, dynamic>? profile;
    try {
      // Redacted here rather than inside the fetch, so the redaction also
      // covers the test seam and any future read path: no purchase
      // credential can reach the downloaded file.
      final fetched = await _fetchProfile(email);
      profile = fetched == null
          ? null
          : BackupArchive.redactProfileForArchive(fetched);
    } catch (e, s) {
      debugPrint('[FullBackupService] profile read failed: $e');
      AppAnalytics.recordError(e, s, reason: 'full_backup_profile_failed');
      onCollectionError?.call('profile', e);
    }

    Map<String, dynamic>? portfolio;
    try {
      portfolio = await _fetchPortfolio(email);
    } catch (e, s) {
      debugPrint('[FullBackupService] wealth portfolio read failed: $e');
      AppAnalytics.recordError(e, s, reason: 'full_backup_portfolio_failed');
      onCollectionError?.call('wealth_portfolio', e);
    }

    return BackupArchive(
      formatVersion: BackupArchive.currentFormatVersion,
      createdAt: DateTime.now().toUtc(),
      email: email,
      profile: profile,
      wealthPortfolio: portfolio,
      collections: collections,
      uid: _currentUserUid(),
      appVersion: appVersion,
    );
  }

  /// Suggested filename, timestamped so several downloads never collide and the
  /// user can tell them apart in their Downloads folder.
  static String suggestedFileName(DateTime createdAt) {
    final d = createdAt.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'WealthSync_backup_${d.year}${two(d.month)}${two(d.day)}_'
        '${two(d.hour)}${two(d.minute)}${two(d.second)}.json';
  }

  /// Writes [archive] to a user-chosen file via the platform picker.
  ///
  /// Returns a [DownloadResult]. On web `FilePicker.saveFile()` returns `null`
  /// even when the browser successfully downloaded the file, so `saved` is
  /// true whenever the platform accepted the bytes: a non-null path on
  /// mobile/desktop, or any result on web. `saved` is false only when the
  /// user cancelled the picker.
  ///
  /// Passing `bytes:` (not a path) is required: on Android
  /// `FilePicker.saveFile()` hands back a `content://` URI that cannot be
  /// opened with `dart:io`.
  static Future<DownloadResult> download(
    BackupArchive archive, {
    String? fileName,
  }) async {
    final name = fileName ?? suggestedFileName(archive.createdAt);
    final bytes = Uint8List.fromList(utf8.encode(archive.toJson()));

    // Warn when the archive is large enough that file_picker may refuse it
    // on some platforms, rather than failing silently.
    if (bytes.length >= largeArchiveWarningBytes) {
      debugPrint(
          '[FullBackupService] archive is ${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MB, '
          'above the large-archive warning threshold');
    }

    final path = await FilePicker.platform.saveFile(
      fileName: name,
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: bytes,
    );

    // On web the picker always returns null on success (browser handles the
    // download via blob URL), so treat any web result as saved. On other
    // platforms a null path means the user cancelled.
    final saved = kIsWeb || path != null;
    return DownloadResult(saved: saved, path: path);
  }

  /// Opens a file picker and parses the chosen file as an archive.
  ///
  /// Throws [BackupFormatException] when the file is not a readable backup, so
  /// the UI can show the reason instead of "restored 0 documents".
  static Future<BackupArchive?> pickAndParse() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;

    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) {
      throw const BackupFormatException(
        'Could not read the selected file. Try downloading it again.',
      );
    }
    return BackupArchive.fromJson(utf8.decode(bytes));
  }

  // ============================
  // RESTORE
  // ============================

  /// Rebuilds the account from [archive].
  ///
  /// Documents are written with `merge: true` and their original ids, so the
  /// operation is idempotent: restoring the same archive twice does not
  /// duplicate, and restoring an *older* archive does not delete anything the
  /// user created after it. That asymmetry is deliberate — a restore must never
  /// be able to lose data that is currently present.
  ///
  /// Returns a per-collection count of documents written, so the UI can report
  /// exactly what came back.
  static Future<BackupRestoreResult> restore(BackupArchive archive) async {
    // The restore writes into the account that is signed in NOW, not the one
    // the archive was taken from.
    final signedInEmail = _currentUserEmail();
    final signedInUid = _currentUserUid();
    final email = signedInEmail.isNotEmpty ? signedInEmail : archive.email;
    final uid = signedInUid;
    if (email.isEmpty) {
      throw Exception('No signed-in account to restore into.');
    }
    final archivedEmail = archive.email;
    if (archivedEmail.isNotEmpty && archivedEmail != email) {
      debugPrint(
        '[FullBackupService] restoring a backup taken by $archivedEmail '
        'into $email - remapping identity fields',
      );
    }
    // The uid the archive was taken from. Every owner identity field in the
    // restored documents (`uid`, and a transaction's `senderId`/`recipientId`
    // when it names the owner) is rewritten onto the account signed in now —
    // otherwise the restored history is invisible to every uid-filtered query.
    // Empty means "unknown owner": ids are then left untouched rather than
    // guessed (see remapIdentityForRestore).
    final archivedUid =
        archive.uid.isNotEmpty ? archive.uid : (archive.profile?['uid']?.toString() ?? '');

    final written = <String, int>{};
    final failed = <String, Object>{};
    final skipped = <String>[];

    // Profile first: it carries the personal details that make a rebuilt
    // account usable.
    //
    // The entitlement and identity fields are stripped first. The rules
    // reject most of them on an owner write, which would fail the *whole*
    // write and cost the user their name and phone; and where the rules do
    // allow it, restoring them would let a stale backup strip a paying
    // user's Pro status. The live values survive because the write is a
    // merge.
    if (archive.profile != null && archive.profile!.isNotEmpty) {
      try {
        var data = BackupArchive.stripServerAuthoritativeFields(
          _revive(archive.profile!),
        );
        data = remapIdentityForRestore(
          data,
          currentEmail: email,
          currentUid: uid,
          archivedEmail: archivedEmail,
          archivedUid: archivedUid,
        );
        if (uid.isNotEmpty) data['uid'] = uid;
        if (email.isNotEmpty) data['email'] = email;
        await _writeDoc('users/$email', data);
        written['profile'] = 1;
      } catch (e, s) {
        debugPrint('[FullBackupService] profile restore failed: $e');
        AppAnalytics.recordError(e, s, reason: 'full_backup_restore_profile');
        failed['profile'] = e;
      }
    }

    if (archive.wealthPortfolio != null && archive.wealthPortfolio!.isNotEmpty) {
      try {
        var data = _revive(archive.wealthPortfolio!);
        data = remapIdentityForRestore(
          data,
          currentEmail: email,
          currentUid: uid,
          archivedEmail: archivedEmail,
          archivedUid: archivedUid,
        );
        await _writeDoc('users/$email/wealth/portfolio', data);
        written['wealth_portfolio'] = 1;
      } catch (e, s) {
        debugPrint('[FullBackupService] portfolio restore failed: $e');
        AppAnalytics.recordError(e, s, reason: 'full_backup_restore_portfolio');
        failed['wealth_portfolio'] = e;
      }
    }

    for (final entry in archive.collections.entries) {
      final collection = entry.key;
      final docs = entry.value;
      if (docs.isEmpty) continue;

      // Only restore collections this build actually knows about. An archive
      // written by a newer release may name a collection whose rules/ruleset
      // this binary cannot write; skipping keeps the restore from half-failing.
      if (!_collections.contains(collection)) {
        debugPrint(
          '[FullBackupService] skipping unknown collection "$collection" '
          '(${docs.length} docs)',
        );
        skipped.add(collection);
        continue;
      }

      var committed = 0;
      final rejected = <String>[];
      try {
        final pending = <Map<String, dynamic>>[];
        for (final raw in docs) {
          final data = Map<String, dynamic>.from(raw);
          final id = data.remove(BackupArchive.idField)?.toString();
          final docId = (id == null || id.isEmpty)
              ? FirebaseFirestore.instance.collection('_').doc().id
              : id;
          try {
            var revived = _revive(data);
            revived = remapIdentityForRestore(
              revived,
              currentEmail: email,
              currentUid: uid,
              archivedEmail: archivedEmail,
              archivedUid: archivedUid,
            );
            pending.add({'_docId': docId, '_data': revived});
          } catch (e, s) {
            // One unreadable document must not cost the whole collection.
            rejected.add(docId);
            AppAnalytics.recordError(
              e,
              s,
              reason: 'full_backup_restore_doc_revive_failed',
              context: {'collection': collection, 'docId': docId},
            );
          }
        }

        for (var i = 0; i < pending.length; i += _batchSize) {
          final chunk = pending.skip(i).take(_batchSize).toList();
          try {
            await _commitChunk(email, collection, chunk);
            committed += chunk.length;
          } catch (e, s) {
            // A Firestore batch is atomic: ONE document the rules reject
            // fails every document in it. A recovery tool cannot afford
            // that — 399 good transactions must not be lost to one bad
            // one — so the chunk is retried one document at a time and
            // only the document the server actually rejects is lost.
            //
            // A transient failure (the network dropped) is NOT retried that
            // way: the same request would fail 400 times over, so the chunk
            // is reported as failed and the restore moves on.
            AppAnalytics.recordError(
              e,
              s,
              reason: 'full_backup_restore_batch_failed',
              context: {'collection': collection, 'chunkSize': chunk.length},
            );
            if (!_isDocumentRejection(e)) {
              failed[collection] = e;
              continue;
            }
            for (final item in chunk) {
              final docId = item['_docId'] as String;
              final data = item['_data'] as Map<String, dynamic>;
              try {
                await _writeCollectionDoc(email, collection, docId, data);
                committed++;
              } catch (docError) {
                rejected.add(docId);
                AppAnalytics.recordError(
                  docError,
                  s,
                  reason: 'full_backup_restore_doc_failed',
                  context: {'collection': collection, 'docId': docId},
                );
              }
            }
          }
        }
        // Only documents the server actually accepted are counted. Reporting
        // a batch that failed as "restored" is exactly the false success this
        // feature exists to prevent.
        written[collection] = committed;
        if (rejected.isNotEmpty) {
          failed[collection] =
              '${rejected.length} of ${docs.length} document(s) were rejected '
              'by the server';
        }
      } catch (e, s) {
        debugPrint('[FullBackupService] restore of "$collection" failed: $e');
        AppAnalytics.recordError(
          e,
          s,
          reason: 'full_backup_restore_collection',
          context: {
            'collection': collection,
            'restoredBeforeFailure': committed,
          },
        );
        failed[collection] = e;
        if (committed > 0) written[collection] = committed;
      }
    }

    // The restore rewrote Firestore; drop the cold-load caches so a reload
    // inside the TTL cannot surface the pre-restore state (mirrors the
    // transactions-only restore and import_screen).
    for (final key in _cacheKeysFor(email)) {
      final override = cacheInvalidateOverride;
      if (override != null) {
        await override(key);
        continue;
      }
      try {
        await LocalCacheService.invalidate(key);
      } catch (e) {
        // A cache that was never initialized (or a platform without prefs)
        // must not fail an otherwise-successful restore.
        debugPrint('[FullBackupService] cache invalidate "$key" skipped: $e');
      }
    }

    return BackupRestoreResult(
        written: written, failed: failed, skippedCollections: skipped);
  }

  /// The signed-in account's email, or '' when there is none.
  ///
  /// Reading `FirebaseAuth.instance` needs an initialized Firebase app, so a
  /// pure unit test has no way to answer this. The seam keeps the lookup
  /// testable without the restore depending on a live session.
  static String _currentUserEmail() {
    final override = signedInEmailOverride;
    if (override != null) return override;
    try {
      return FirebaseAuth.instance.currentUser?.email ?? '';
    } catch (_) {
      // No Firebase app in this context. The caller falls back to the
      // archive's own address.
      return '';
    }
  }

  static String _currentUserUid() {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Rewrites the identity fields of a restored document from the archive's
  /// account onto the account signed in now.
  ///
  /// Only values *known to be the archive owner's* are rewritten: [archivedUid]
  /// (the uid the file was taken from) and [archivedEmail]. A transaction's
  /// `senderId`/`recipientId` can legitimately name the other side of a split
  /// bill, so anything else is preserved — rewriting a friend's uid onto the
  /// restoring account would credit the wrong person.
  ///
  /// Leaving the owner's stale uid behind is the other failure: every
  /// uid-filtered query (sent/received, analytics, the split-bill list) skips
  /// the restored history, which defeats restoring into a rebuilt account. So a
  /// known-owner id always becomes [currentUid] (falling back to the email when
  /// there is no auth session).
  ///
  /// An archive that carries no uid at all (format 1 without a profile) leaves
  /// the id fields alone: guessing which of two ids was the owner is how a
  /// restore corrupts data.
  static Map<String, dynamic> remapIdentityForRestore(
    Map<String, dynamic> data, {
    required String currentEmail,
    required String currentUid,
    required String archivedEmail,
    required String archivedUid,
  }) {
    final out = Map<String, dynamic>.from(data);
    final replacementId = currentUid.isNotEmpty ? currentUid : currentEmail;
    final archivedMail = archivedEmail.trim().toLowerCase();
    final currentMail = currentEmail.trim().toLowerCase();

    /// The replacement for [value] when it names the archive owner, else null.
    String? ownerReplacement(Object? value) {
      if (value is! String || value.isEmpty) return null;
      if (archivedUid.isNotEmpty && value == archivedUid) {
        return replacementId.isEmpty ? null : replacementId;
      }
      if (archivedMail.isNotEmpty &&
          value.trim().toLowerCase() == archivedMail &&
          currentMail.isNotEmpty) {
        return currentEmail;
      }
      return null;
    }

    for (final field in const ['uid', 'senderId', 'recipientId']) {
      if (!out.containsKey(field)) continue;
      final mapped = ownerReplacement(out[field]);
      if (mapped != null) {
        out[field] = mapped;
      } else if (field == 'uid' && replacementId.isNotEmpty) {
        // `uid` on a document inside a user's own tree is the owner by
        // definition, so it always tracks the signed-in account.
        out[field] = replacementId;
      }
    }

    if (out.containsKey('email')) {
      final mapped = ownerReplacement(out['email']);
      if (mapped != null) out['email'] = mapped;
    }
    return out;
  }

  /// Cache keys keyed by user email, matching the controllers' `_cacheKey`
  /// getters (`'<name>_<email>'`).
  static List<String> _cacheKeysFor(String email) => [
    'transactions_$email',
    'categories_$email',
    'budgets_$email',
    'goals_$email',
    'loans_$email',
    'lent_money_$email',
    'recurring_$email',
    'profile_$email',
    'challenges_$email',
  ];

  // ============================
  // LOCAL SNAPSHOT
  //
  // A user-downloaded archive is the real safety net, but it only exists if
  // the user remembers to take one. The local snapshot is the automatic
  // counterpart: a full copy of the whole account, refreshed on a daily
  // cadence and kept on the device. It is what makes "this cannot happen
  // again" true even for a user who never opens the backup screen.
  // ============================

  /// Where the automatic snapshot is kept on the device.
  static Future<File> _snapshotFile(String email) async {
    final dir = await _snapshotDir();
    return File('${dir.path}/${debugSnapshotFileName(email)}');
  }

  /// The snapshot's file before the collision fix.
  static Future<File> _legacySnapshotFile(String email) async {
    final dir = await _snapshotDir();
    return File('${dir.path}/full_${_legacySafeName(email)}.json');
  }

  /// How long a dated safety copy is kept before it is pruned.
  ///
  /// One copy is enough: it holds the snapshot that [writeLocalSnapshot] was
  /// about to replace, so a live file that is corrupt, unauthentic, or
  /// implausibly *larger* (a bad restore that duplicated every document) still
  /// leaves a version from within the last week. Keeping more would multiply
  /// the on-device footprint of a whole-account copy for no extra reach.
  static const Duration safetyCopyTtl = Duration(days: 7);

  static Future<File> _safetyCopyFile(String email, DateTime day) async {
    final dir = await _snapshotDir();
    return File('${dir.path}/${debugSafetyCopyFileName(email, day)}');
  }

  /// The file name of the live snapshot for [email].
  ///
  /// The storage name carries a digest of the full address, so it cannot be
  /// hardcoded in a test without the test drifting from the service.
  @visibleForTesting
  static String debugSnapshotFileName(String email) =>
      'full_${_safeName(email)}.json';

  /// The file name of the dated safety copy for [email] taken on [day].
  @visibleForTesting
  static String debugSafetyCopyFileName(String email, DateTime day) {
    final stamp = '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    return 'full_${_safeName(email)}_$stamp.json';
  }

  /// The readable, filesystem-safe part of a storage name.
  ///
  /// NOT injective on its own: `a.b@c.com` and `a_b@c.com` both become
  /// `a_b_c_com`. It is only ever used together with the digest below.
  static String _legacySafeName(String email) =>
      email.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');

  /// The collision-free storage name for [email].
  ///
  /// The readable part alone collapsed distinct accounts onto one file, so
  /// one account's snapshot overwrote the other's. The digest of the full
  /// address makes the name unique per account, and the separator (`~`) is
  /// outside the readable alphabet so one account's file prefix can never
  /// match another account's files.
  static String _safeName(String email) =>
      uniqueStorageName(_legacySafeName(email), email);

  static Future<Directory> _snapshotDir() async {
    final override = snapshotDirOverride;
    if (override != null) return override();
    final dir = await getApplicationDocumentsDirectory();
    final backupDir = Directory('${dir.path}/backups');
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    return backupDir;
  }

  /// Dated safety copies for [email], newest first.
  ///
  /// Both the current and the pre-collision-fix naming are matched, so the
  /// safety copies an older install wrote are still found.
  ///
  /// The match is on the WHOLE file name — prefix + the ISO date + the
  /// extension — not on the prefix alone. The legacy prefix was not unique:
  /// the account `a@b.com` used the prefix `full_a_b_com_`, which is also
  /// the prefix of the account `a@b.com_xyz`'s legacy copies
  /// (`full_a_b_com_xyz_2026-01-01.json`). Requiring the date right after
  /// the prefix keeps the two apart.
  static Future<List<File>> _safetyCopies(String email) async {
    final dir = await _snapshotDir();
    final patterns = <RegExp>[
      RegExp('^${RegExp.escape('full_${_safeName(email)}_')}'
          r'\d{4}-\d{2}-\d{2}\.json$'),
      RegExp('^${RegExp.escape('full_${_legacySafeName(email)}_')}'
          r'\d{4}-\d{2}-\d{2}\.json$'),
    ];
    final files = <File>[];
    try {
      if (!await dir.exists()) return files;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.endsWith('.json')) continue;
        if (patterns.any((p) => p.hasMatch(name))) files.add(entity);
      }
    } catch (e) {
      debugPrint('[FullBackupService] safety copy listing failed: $e');
      return files;
    }
    // The name ends with the ISO date, so a reverse name sort is newest first.
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Copies the payload being replaced into today's safety slot and prunes the
  /// expired ones.
  ///
  /// The copy is a byte copy of the existing file, so it keeps whatever
  /// envelope ([BackupCipher]) the live file had — no re-encryption, and no
  /// chance of writing a plaintext copy of an encrypted snapshot.
  static Future<void> _rotateSafetyCopy(
    String email,
    String existingPayload, {
    required DateTime now,
  }) async {
    try {
      final today = await _safetyCopyFile(email, now);
      if (!await today.exists()) {
        final tmp = File('${today.path}.tmp');
        await tmp.writeAsString(existingPayload);
        await tmp.rename(today.path);
      }
      final ttl = safetyCopyTtl;
      for (final file in await _safetyCopies(email)) {
        final name = file.uri.pathSegments.last;
        final stamp = name.substring(
          name.lastIndexOf('_') + 1,
          name.length - '.json'.length,
        );
        final day = DateTime.tryParse(stamp);
        if (day == null) continue;
        if (now.difference(day) > ttl) {
          await file.delete();
        }
      }
    } catch (e) {
      // A safety copy is an extra net, never a precondition for the backup that
      // is about to be written.
      debugPrint('[FullBackupService] safety copy rotation failed: $e');
    }
  }

  /// Writes the automatic snapshot for [email], keeping the *more complete* of
  /// the new and the stored snapshot.
  ///
  /// A snapshot that is missing documents the stored one still has means
  /// something was deleted. Overwriting then would destroy the only complete
  /// copy — the same trap the local transaction mirror fell into — so the
  /// stored snapshot wins. The comparison is by document identity, not by
  /// count: a mass deletion immediately followed by an equal number of new
  /// rows leaves the count unchanged, and a count-only guard then overwrote
  /// the only complete copy.
  ///
  /// The payload is sealed with [BackupCipher] before it is written: this file
  /// is a copy of *every* collection, which makes it the most sensitive
  /// artifact on the device. A missing keystore FAILS CLOSED — the plaintext
  /// write is refused and the previous sealed snapshot is kept.
  static Future<bool> writeLocalSnapshot(BackupArchive archive) async {
    final email = archive.email;
    if (email.isEmpty) return false;

    final payload = archive.toJson();
    try {
      final file = await _snapshotFile(email);
      final raw = await file.exists() ? await file.readAsString() : null;
      final existing = raw == null ? null : await BackupCipher.open(raw);

      if (existing != null) {
        final existingKeys = _archiveDocumentKeys(existing);
        final nextKeys = _archiveDocumentKeysOf(archive);
        // The stored snapshot holds documents the new one is missing —
        // something was deleted, so the stored snapshot is the more complete
        // copy and is kept.
        if (!existingKeys.every(nextKeys.contains)) {
          return false;
        }
      }

      if (raw != null) {
        // Keep the snapshot we are about to replace, for a week.
        await _rotateSafetyCopy(email, raw, now: DateTime.now());
      }

      final stored = await BackupCipher.seal(payload);
      if (stored == null) {
        debugPrint(
            '[FullBackupService] refusing to write unencrypted snapshot (keystore unavailable)');
        AppAnalytics.recordError(
          Exception('backup_encryption_unavailable'),
          StackTrace.current,
          reason: 'full_backup_snapshot_unencrypted_blocked',
        );
        return false;
      }
      // Write-then-rename, so a kill mid-write cannot leave a truncated
      // snapshot that parses as a valid-but-empty backup.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(stored);
      await tmp.rename(file.path);
      return true;
    } catch (e, s) {
      debugPrint('[FullBackupService] local snapshot write failed: $e');
      AppAnalytics.recordError(e, s, reason: 'full_backup_snapshot_write');
      return false;
    }
  }

  /// Reads the automatic snapshot for [email], or null when there is none.
  ///
  /// A sealed payload this install cannot authenticate (a corrupted file, or a
  /// keystore key that no longer exists) reads as "no snapshot" rather than
  /// throwing — the Firestore copy is the authoritative one. When the live file
  /// is unreadable, the newest dated safety copy is used instead, so one bad
  /// write cannot hide a week of good snapshots behind it.
  ///
  /// The pre-collision-fix locations (the legacy snapshot file and the legacy
  /// safety copies) are only used when the archive SAYS it belongs to this
  /// account. Their storage name is not unique per account — `a.b@c.com` and
  /// `a_b@c.com` both became `a_b_c_com` — so one account's snapshot can sit
  /// under another account's name. The archive records the address it was
  /// taken from, so ownership is a field comparison.
  static Future<BackupArchive?> readLocalSnapshot(String email) async {
    try {
      final live = await _readArchiveFile(await _snapshotFile(email));
      if (live != null) return live;
      // A snapshot written before the collision fix lives under the old name.
      final legacy = await _readArchiveFile(await _legacySnapshotFile(email));
      if (legacy != null && _archiveBelongsTo(legacy, email)) return legacy;
      for (final file in await _safetyCopies(email)) {
        final archive = await _readArchiveFile(file);
        if (archive == null) continue;
        if (_isLegacySnapshotName(email, _fileName(file)) &&
            !_archiveBelongsTo(archive, email)) {
          continue;
        }
        return archive;
      }
      return null;
    } catch (e) {
      debugPrint('[FullBackupService] local snapshot read failed: $e');
      return null;
    }
  }

  /// Whether [archive] was taken from [email].
  ///
  /// The archive records the address it was taken from. An archive with no
  /// recorded address cannot be attributed, so it is not claimed either — an
  /// unattributable file is exactly the file that might belong to a colliding
  /// address.
  static bool _archiveBelongsTo(BackupArchive archive, String email) =>
      archive.email.isNotEmpty && archive.email == email;

  /// The file name of [file].
  static String _fileName(File file) => file.uri.pathSegments.last;

  /// Whether [name] uses the pre-collision-fix naming for [email].
  ///
  /// The legacy name is not unique per account, so a file under it may hold
  /// another account's snapshot and must be proven to belong to this one
  /// before it is used or deleted.
  static bool _isLegacySnapshotName(String email, String name) {
    final currentPrefix = 'full_${_safeName(email)}_';
    if (name.startsWith(currentPrefix)) return false;
    return name.startsWith('full_${_legacySafeName(email)}_');
  }

  static Future<BackupArchive?> _readArchiveFile(File file) async {
    if (!await file.exists()) return null;
    final payload = await BackupCipher.open(await file.readAsString());
    if (payload == null) return null;
    try {
      return BackupArchive.fromJson(payload);
    } catch (e) {
      debugPrint('[FullBackupService] unreadable snapshot ${file.path}: $e');
      return null;
    }
  }

  /// Deletes the automatic snapshot for [email] and every safety copy.
  ///
  /// Called from the account-deletion and data-erase flows: a full copy of
  /// every collection surviving "delete all my data" would defeat the whole
  /// request. Best-effort — the account is already gone at that point.
  ///
  /// The pre-collision-fix locations are only deleted when the archive says it
  /// belongs to this account. Their name is not unique per account, so an
  /// unclaimed legacy file may be another account's only snapshot, and
  /// deleting it would destroy data that has nowhere else to live.
  static Future<void> clearLocalSnapshot(String email) async {
    if (email.isEmpty || kIsWeb) return;
    try {
      final file = await _snapshotFile(email);
      if (await file.exists()) await file.delete();
      final legacy = await _legacySnapshotFile(email);
      if (await legacy.exists()) {
        final archive = await _readArchiveFile(legacy);
        if (archive != null && _archiveBelongsTo(archive, email)) {
          await legacy.delete();
        }
      }
      for (final copy in await _safetyCopies(email)) {
        if (_isLegacySnapshotName(email, _fileName(copy))) {
          final archive = await _readArchiveFile(copy);
          if (archive == null || !_archiveBelongsTo(archive, email)) continue;
        }
        await copy.delete();
      }
    } catch (e) {
      debugPrint('[FullBackupService] local snapshot delete failed: $e');
    }
  }

  /// Whether an automatic snapshot exists for [email].
  static Future<bool> hasLocalSnapshot(String email) async {
    final snapshot = await readLocalSnapshot(email);
    return snapshot != null && snapshot.documentCount > 0;
  }

  /// The identity of every document in a serialized archive: collection name
  /// plus document id.
  ///
  /// Empty when the payload cannot be parsed — an unreadable snapshot is not
  /// evidence of anything and must not block a fresh write.
  static Set<String> _archiveDocumentKeys(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return <String>{};
      final collections = decoded['collections'];
      if (collections is! Map) return <String>{};
      final keys = <String>{};
      collections.forEach((name, value) {
        if (value is! List) return;
        for (final item in value) {
          if (item is! Map) continue;
          keys.add(
            _archiveDocumentKey(name.toString(), Map<String, dynamic>.from(item)),
          );
        }
      });
      return keys;
    } catch (_) {
      return <String>{};
    }
  }

  /// The identity of every document in an archive object.
  static Set<String> _archiveDocumentKeysOf(BackupArchive archive) {
    final keys = <String>{};
    archive.collections.forEach((name, docs) {
      for (final doc in docs) {
        keys.add(_archiveDocumentKey(name, doc));
      }
    });
    return keys;
  }

  /// The identity of one archived document: collection + Firestore id, or the
  /// document's own content when the id is missing (a hand-edited file).
  static String _archiveDocumentKey(
    String collection,
    Map<String, dynamic> doc,
  ) {
    final id = doc[BackupArchive.idField]?.toString() ?? '';
    if (id.isNotEmpty) return '$collection/$id';
    return '$collection/!${doc.toString()}';
  }

  // ============================
  // READ HELPERS
  // ============================

  static Future<List<Map<String, dynamic>>> _fetchCollection(
    String email,
    String collection,
  ) async {
    final override = fetchCollectionOverride;
    if (override != null) return override(email, collection);

    // Un-ordered and server-sourced on purpose: the same reasoning as
    // LocalBackupService._fetchAll. An `orderBy('createdAt')` drops documents
    // missing that field (SMS imports, older rows), and this is the one path
    // that must not lose anything.
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(email)
        .collection(collection)
        .get(const GetOptions(source: Source.server));

    return snap.docs.map((d) {
      return {
        BackupArchive.idField: d.id,
        ..._jsonSafe(d.data()),
      };
    }).toList();
  }

  static Future<Map<String, dynamic>?> _fetchProfile(String email) async {
    final override = fetchProfileOverride;
    if (override != null) return override(email);

    final snap = await FirebaseFirestore.instance
        .doc('users/$email')
        .get(const GetOptions(source: Source.server));
    if (!snap.exists) return null;
    return _jsonSafe(snap.data() ?? const {});
  }

  static Future<Map<String, dynamic>?> _fetchPortfolio(String email) async {
    final override = fetchPortfolioOverride;
    if (override != null) return override(email);

    final snap = await FirebaseFirestore.instance
        .doc('users/$email/wealth/portfolio')
        .get(const GetOptions(source: Source.server));
    if (!snap.exists) return null;
    return _jsonSafe(snap.data() ?? const {});
  }

  static Future<void> _writeDoc(String path, Map<String, dynamic> data) async {
    final override = writeOverride;
    if (override != null) return override(path, data);
    await FirebaseFirestore.instance
        .doc(path)
        .set(data, SetOptions(merge: true));
  }

  /// Commits one chunk of documents as a single Firestore batch.
  ///
  /// Atomic by construction: the whole chunk lands or none of it does. That
  /// is why the caller falls back to per-document writes when it fails.
  static Future<void> _commitChunk(
    String email,
    String collection,
    List<Map<String, dynamic>> chunk,
  ) async {
    final override = batchWriteOverride;
    if (override != null) {
      await override(email, collection, chunk);
      return;
    }
    final batch = FirebaseFirestore.instance.batch();
    for (final item in chunk) {
      final ref = _collectionRef(
        email,
        collection,
        item['_docId'] as String,
      );
      batch.set(
        ref,
        item['_data'] as Map<String, dynamic>,
        SetOptions(merge: true),
      );
    }
    await batch.commit();
  }

  /// Writes one document on its own — the fallback for a rejected batch.
  static Future<void> _writeCollectionDoc(
    String email,
    String collection,
    String docId,
    Map<String, dynamic> data,
  ) async {
    final override = docWriteOverride;
    if (override != null) {
      await override(email, collection, docId, data);
      return;
    }
    await _collectionRef(email, collection, docId).set(
          data,
          SetOptions(merge: true),
        );
  }

  static DocumentReference<Map<String, dynamic>> _collectionRef(
    String email,
    String collection,
    String docId,
  ) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(email)
          .collection(collection)
          .doc(docId);

  // ============================
  // SERIALIZATION
  // ============================

  /// Converts Firestore-specific types to JSON-safe values, recursively.
  ///
  /// [GeoPoint] and [DocumentReference] are preserved with a tagged envelope so
  /// they can be revived exactly; without this a location-based asset would
  /// come back as an unusable `"GeoPoint(lat, lng)"` string.
  ///
  /// The implementation lives on [BackupArchive] so the archive and the
  /// capture path cannot drift into two different envelope formats.
  static Map<String, dynamic> _jsonSafe(Map<String, dynamic> data) =>
      BackupArchive.jsonSafeMap(data);

  /// Inverse of [_jsonSafe]. Also normalizes bare ISO strings in *date-named*
  /// fields to Timestamps so an archive produced by an older build (or by the
  /// GDPR export) still restores correctly.
  ///
  /// The date-name gate is inherited from `LocalBackupService` on purpose: a
  /// blanket "any ISO-looking string" rule destroyed free text such as a note
  /// reading "2026-01-15T10:00 was the party".
  static Map<String, dynamic> _revive(Map<String, dynamic> data) {
    final out = <String, dynamic>{};
    data.forEach((k, v) => out[k] = _reviveValue(v, k));
    return out;
  }

  static Object? _reviveValue(Object? value, String fieldName) {
    if (value is String) {
      if (_isDateField(fieldName) && _looksLikeIsoDate(value)) {
        final parsed = DateTime.tryParse(value);
        if (parsed != null) return Timestamp.fromDate(parsed.toUtc());
      }
      return value;
    }
    if (value is Map) {
      final m = Map<String, dynamic>.from(value);
      final ts = m['__ts__'];
      if (ts is String) {
        final parsed = DateTime.tryParse(ts);
        if (parsed != null) return Timestamp.fromDate(parsed.toUtc());
      }
      final geo = m['__geo__'];
      if (geo is Map) {
        final lat = (geo['lat'] as num?)?.toDouble();
        final lng = (geo['lng'] as num?)?.toDouble();
        if (lat != null && lng != null) return GeoPoint(lat, lng);
      }
      final ref = m['__ref__'];
      if (ref is String) return FirebaseFirestore.instance.doc(ref);

      final out = <String, dynamic>{};
      m.forEach((k, v) => out[k] = _reviveValue(v, k));
      return out;
    }
    if (value is List) {
      return value.map((v) => _reviveValue(v, fieldName)).toList();
    }
    return value;
  }

  /// The date-name gate. Mirrors `LocalBackupService._isDateField`, plus the
  /// `__ts__` envelope which is unambiguous.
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

  /// Field names that hold free text, so an ISO-looking value must NOT be
  /// converted. A note reading "2026-01-15T10:00 was the party" shipped as a
  /// corrupted Timestamp once already.
  static const Set<String> _freeTextFields = {
    'note',
    'notes',
    'description',
    'title',
    'remark',
    'remarks',
    'comment',
    'comments',
    'name',
    'recipientname',
    'sendername',
    'merchant',
    'address',
    'text',
    'label',
  };

  static bool _isDateField(String key) {
    final k = key.toLowerCase();
    if (_freeTextFields.contains(k)) return false;
    if (_dateFieldNames.contains(k)) return true;
    return k.endsWith('date') || k.endsWith('dates') || k.endsWith('timestamp');
  }

  static bool _looksLikeIsoDate(String s) =>
      RegExp(r'\d{4}-\d{2}-\d{2}T').hasMatch(s);

  @visibleForTesting
  static Map<String, dynamic> debugRevive(Map<String, dynamic> data) =>
      _revive(data);

  @visibleForTesting
  static Map<String, dynamic> debugJsonSafe(Map<String, dynamic> data) =>
      _jsonSafe(data);

  @visibleForTesting
  static bool debugIsDateField(String key) => _isDateField(key);

  @visibleForTesting
  static List<String> debugCacheKeys(String email) => _cacheKeysFor(email);
}

/// Outcome of a restore. [failed] is keyed the same way as [written] so the UI
/// can name exactly what did not come back — a restore that reports "1000
/// transactions restored" while one collection silently failed is the failure
/// mode this class exists to prevent.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.written,
    required this.failed,
    this.skippedCollections = const <String>[],
  });

  final Map<String, int> written;
  final Map<String, Object> failed;
  final List<String> skippedCollections;

  int get totalWritten =>
      written.values.fold(0, (total, n) => total + n);

  bool get hasFailures => failed.isNotEmpty;
  bool get hasSkippedCollections => skippedCollections.isNotEmpty;

  /// Collections that were present in the archive with a non-zero document
  /// count, for a human-readable summary.
  List<MapEntry<String, int>> get summary {
    final entries = written.entries.where((e) => e.value > 0).toList();
    entries.sort((a, b) => b.value.compareTo(a.value));
    return entries;
  }
}
