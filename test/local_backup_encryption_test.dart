import 'dart:convert';
import 'dart:io';


import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/backup_cipher.dart';
import 'package:money_control/Services/local_backup_service.dart';

/// The on-device mirror is a complete copy of the user's transaction history and
/// used to sit in the app sandbox as plain JSON while the privacy policy
/// promised encryption. `test/backup_cipher_test.dart` covers the envelope
/// itself; these tests cover the *wiring*, which is the part that silently
/// regresses: that the mirror — and the preserved pre-deletion slot beside it —
/// really go through it on the way to disk, and that the read path still hands
/// the user's documents back.
///
/// The three existing seams (`fetchOverride`/`writeOverride`/`readOverride`)
/// all short-circuit *before* the cipher, which is why this group uses
/// `backupDirOverride` and the real file path instead. A test built on the
/// write seam would stay green if the seal were dropped.
void main() {
  late Directory tempDir;

  Map<String, dynamic> tx(
    String id, {
    double amount = -100,
    String note = 'Coffee',
    String senderId = 'uid-a',
  }) =>
      {
        'id': id,
        'amount': amount,
        'note': note,
        // The real `_fetchAll` converts Firestore types to JSON-safe values
        // before this point, so the mirror only ever holds encodable data.
        'date': '2026-01-02T00:00:00.000Z',
        // The owner's uid: it is what proves a legacy slot belongs to this
        // account (the legacy storage name is not unique per address).
        'senderId': senderId,
      };

  Future<File> slot(String name) async => File('${tempDir.path}/$name');

  /// The live mirror's file name, taken from the service so the test cannot
  /// drift from the storage naming (which carries a digest of the address).
  String mirrorName(String email) =>
      LocalBackupService.debugTransactionsFileName(email);

  /// The preserved pre-deletion slot's file name.
  String preservedName(String email) =>
      LocalBackupService.debugPreservedFileName(email);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wealthsync_mirror_test');
    LocalBackupService.resetSchedulingForTest();
    LocalBackupService.backupDirOverride = () async => tempDir;
    // No keystore on a test host: pin a known key so the seal/open pair is
    // exercised for real instead of falling back to plaintext.
    BackupCipher.useKeyForTest(List<int>.filled(32, 7));
  });

  tearDown(() async {
    LocalBackupService.resetSchedulingForTest();
    BackupCipher.resetForTest();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('the on-device mirror is sealed', () {
    test('the file on disk is an envelope, not the user\'s JSON', () async {
      LocalBackupService.fetchOverride = (_) async => [tx('t1'), tx('t2')];

      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      final raw = await (await slot(mirrorName('a@b.com'))).readAsString();
      expect(
        BackupCipher.isSealed(raw),
        isTrue,
        reason: 'the mirror sat in the sandbox as plain JSON — the whole point '
            'of BackupCipher is that it does not',
      );
      expect(raw.contains('Coffee'), isFalse);
      expect(raw.contains('"amount"'), isFalse);
    });

    test('a sealed mirror still reads back as the same documents', () async {
      LocalBackupService.fetchOverride =
          (_) async => [tx('t1'), tx('t2', note: 'Bus')];

      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      final restored =
          await LocalBackupService.readUserTransactionsBackup('a@b.com');
      expect(restored, hasLength(2));
      expect(
        restored.map((e) => e['note']),
        containsAll(<String>['Coffee', 'Bus']),
      );
      expect(await LocalBackupService.hasUserBackup('a@b.com'), isTrue);
    });

    test('the preserved pre-deletion slot is sealed too', () async {
      LocalBackupService.fetchOverride =
          (_) async => [tx('a'), tx('b'), tx('c')];
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      // A mass deletion: the next run holds fewer documents, so the previous
      // snapshot moves into the preserved slot.
      LocalBackupService.fetchOverride = (_) async => [tx('a')];
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      final preserved =
          await (await slot(preservedName('a@b.com'))).readAsString();
      expect(
        BackupCipher.isSealed(preserved),
        isTrue,
        reason: 'a second plaintext full copy would defeat the first seal',
      );
      expect(preserved.contains('Coffee'), isFalse);

      // …and it is still the copy the restore path picks, i.e. sealing did not
      // cost the recovery path its data.
      final best = await LocalBackupService.bestAvailableBackup('a@b.com');
      expect(best, hasLength(3));
    });

    test('a payload this install cannot open reads as "no backup"', () async {
      // A file written by another install (different keystore key), or one
      // corrupted on disk. It must not throw and must not present the user with
      // a decode error they cannot act on.
      await (await slot(mirrorName('a@b.com'))).writeAsString(
        '${BackupCipher.prefix}${base64Encode(List<int>.filled(48, 9))}',
      );

      expect(
        await LocalBackupService.readUserTransactionsBackup('a@b.com'),
        isEmpty,
      );
      expect(await LocalBackupService.hasUserBackup('a@b.com'), isFalse);
    });

    test('a legacy plaintext mirror still restores and is re-sealed', () async {
      // The pre-encryption file must keep working: "an unreadable backup is the
      // failure this whole area exists to prevent" applies to old files too.
      await (await slot(mirrorName('a@b.com')))
          .writeAsString(jsonEncode([tx('old', note: 'Legacy')]));

      final read =
          await LocalBackupService.readUserTransactionsBackup('a@b.com');
      expect(read, hasLength(1));
      expect(read.single['note'], 'Legacy');

      LocalBackupService.fetchOverride = (_) async => [tx('old'), tx('new')];
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      final raw = await (await slot(mirrorName('a@b.com'))).readAsString();
      expect(BackupCipher.isSealed(raw), isTrue);
    });

    test('a mirror that cannot be sealed leaves the previous copy untouched',
        () async {
      // The keystore is unavailable (a device restore, a broken keystore). The
      // mirror is a complete copy of the user's history, so the write fails
      // closed — and the PREVIOUS sealed copy must survive: it is the only
      // local copy of the history.
      LocalBackupService.fetchOverride = (_) async => [tx('t1'), tx('t2')];
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );
      final before = await (await slot(mirrorName('a@b.com'))).readAsString();
      expect(BackupCipher.isSealed(before), isTrue);

      BackupCipher.setKeyUnavailableForTest(true);
      LocalBackupService.fetchOverride = (_) async => [tx('t3')];
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
        force: true,
      );

      final after = await (await slot(mirrorName('a@b.com'))).readAsString();
      expect(
        after,
        before,
        reason: 'the mirror must not be replaced by a payload that could not '
            'be sealed',
      );
    });

    test('a backup that could not be sealed is not recorded as a success',
        () async {
      // The throttle keeps the automatic backup from running after every
      // write. A run that wrote NOTHING must not count as a success, or the
      // next backup would be held back for the whole interval while the
      // mirror stayed stale.
      LocalBackupService.minInterval = const Duration(hours: 1);
      BackupCipher.setKeyUnavailableForTest(true);

      var fetches = 0;
      LocalBackupService.fetchOverride = (_) async {
        fetches += 1;
        return [tx('t1')];
      };

      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
      );
      await LocalBackupService.backupUserTransactions(
        'a@b.com',
        reportErrors: false,
      );

      expect(
        fetches,
        2,
        reason: 'the second run was throttled as if the first one had '
            'succeeded',
      );
    });

    test('a mirror written before the collision fix is still found', () async {
      // The pre-collision-fix file name is the readable address alone. An
      // install that wrote one before the fix must still find it — the
      // preserved pre-deletion snapshot has no automatic rebuild from the
      // cloud, so an orphaned file would be the only copy of the history a
      // mass deletion removed.
      //
      // It is only claimed when this account can PROVE it owns it: the legacy
      // name is not unique per address, so the file may hold another
      // account's mirror (see local_backup_collision_test.dart).
      LocalBackupService.ownerUidOverride = (email) => 'uid-a';
      final legacy = File('${tempDir.path}/tx_a_b_com.json');
      await legacy.writeAsString(jsonEncode([tx('old', note: 'Legacy')]));

      final read =
          await LocalBackupService.readUserTransactionsBackup('a@b.com');
      expect(read, hasLength(1));
      expect(read.single['note'], 'Legacy');
      expect(await LocalBackupService.hasUserBackup('a@b.com'), isTrue);
    });
  });
}
