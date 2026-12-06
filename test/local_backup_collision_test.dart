import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/backup_archive.dart';
import 'package:money_control/Services/backup_cipher.dart';
import 'package:money_control/Services/full_backup_service.dart';
import 'package:money_control/Services/local_backup_service.dart';

/// The pre-collision-fix storage names were a lossy sanitisation of the
/// address, and that sanitisation is NOT injective: `a.b@c.com` and
/// `a_b@c.com` both became `a_b_c_com`. Two accounts on one device therefore
/// shared ONE mirror file and ONE snapshot file.
///
/// The legacy slots are still read as a fallback (an install that wrote one
/// before the fix must not lose its only copy of the history a mass deletion
/// removed), so the fallback has to answer a question the file name cannot:
/// whose data is this?
///
///  * the mirror rows carry the owner's Firebase uid, so ownership is proven
///    when the signed-in account's uid appears in the payload;
///  * the full snapshot records the address it was taken from, so ownership is
///    a field comparison.
///
/// And the delete path must be just as careful: an unclaimed legacy slot may
/// be the OTHER account's only copy, and deleting it would destroy data that
/// has nowhere else to live.
void main() {
  // Both addresses sanitise to the same legacy name.
  const dotted = 'a.b@c.com';
  const underscored = 'a_b@c.com';
  const dottedUid = 'uid-dotted';
  const underscoredUid = 'uid-underscored';

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wealthsync_collision');
    LocalBackupService.resetSchedulingForTest();
    LocalBackupService.backupDirOverride = () async => tempDir;
    FullBackupService.snapshotDirOverride = () async => tempDir;
    BackupCipher.useKeyForTest(List<int>.filled(32, 7));
  });

  tearDown(() async {
    LocalBackupService.resetSchedulingForTest();
    FullBackupService.resetForTest();
    BackupCipher.resetForTest();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// The legacy (pre-collision-fix) mirror file both addresses share.
  File legacyMirror() => File('${tempDir.path}/tx_a_b_c_com.json');

  /// The legacy (pre-collision-fix) snapshot file both addresses share.
  File legacySnapshot() => File('${tempDir.path}/full_a_b_c_com.json');

  Map<String, dynamic> row(String uid, String note) => {
        'id': 'tx-$uid',
        'amount': -100,
        'note': note,
        'date': '2026-01-02T00:00:00.000Z',
        'senderId': uid,
        'recipientId': '',
      };

  BackupArchive archiveOf(String email) => BackupArchive(
        formatVersion: BackupArchive.currentFormatVersion,
        createdAt: DateTime.utc(2026),
        email: email,
        profile: null,
        wealthPortfolio: null,
        collections: {
          'transactions': [
            {BackupArchive.idField: 't0', 'note': email},
          ],
        },
      );

  group('the transaction mirror', () {
    test('a colliding address cannot read the other account\'s mirror',
        () async {
      // The shared legacy file holds the underscored account's rows.
      await legacyMirror().writeAsString(
        jsonEncode([row(underscoredUid, 'Underscored secret')]),
      );

      LocalBackupService.ownerUidOverride = (email) =>
          email == dotted ? dottedUid : underscoredUid;

      final read = await LocalBackupService.readUserTransactionsBackup(dotted);
      expect(
        read,
        isEmpty,
        reason: 'the mirror rows belong to the other account',
      );
      expect(await LocalBackupService.hasUserBackup(dotted), isFalse);

      // The account that owns it still finds it.
      final own = await LocalBackupService.readUserTransactionsBackup(underscored);
      expect(own, hasLength(1));
      expect(own.single['note'], 'Underscored secret');
    });

    test('a colliding address cannot delete the other account\'s mirror',
        () async {
      await legacyMirror().writeAsString(
        jsonEncode([row(underscoredUid, 'Underscored secret')]),
      );

      LocalBackupService.ownerUidOverride = (email) =>
          email == dotted ? dottedUid : underscoredUid;

      await LocalBackupService.clearUserBackup(dotted);

      expect(
        await legacyMirror().exists(),
        isTrue,
        reason: 'the shared legacy slot is the other account\'s only copy',
      );

      // The owner deletes it.
      await LocalBackupService.clearUserBackup(underscored);
      expect(await legacyMirror().exists(), isFalse);
    });

    test('a payload with no owner uid is not claimed by anyone', () async {
      // A mirror written before the rows carried ids cannot be attributed, so
      // it is not handed to whichever account happens to read first.
      await legacyMirror().writeAsString(
        jsonEncode([
          {'id': 'old', 'amount': -10, 'note': 'Attributable?'},
        ]),
      );

      LocalBackupService.ownerUidOverride = (email) => dottedUid;

      expect(
        await LocalBackupService.readUserTransactionsBackup(dotted),
        isEmpty,
      );
      expect(
        await LocalBackupService.readUserTransactionsBackup(underscored),
        isEmpty,
      );
    });
  });

  group('the full snapshot', () {
    test('a colliding address cannot read the other account\'s snapshot',
        () async {
      await legacySnapshot().writeAsString(archiveOf(underscored).toJson());

      expect(
        await FullBackupService.readLocalSnapshot(dotted),
        isNull,
        reason: 'the snapshot records the address it was taken from',
      );

      final own = await FullBackupService.readLocalSnapshot(underscored);
      expect(own, isNotNull);
      expect(own!.email, underscored);
    });

    test('a colliding address cannot delete the other account\'s snapshot',
        () async {
      await legacySnapshot().writeAsString(archiveOf(underscored).toJson());

      await FullBackupService.clearLocalSnapshot(dotted);

      expect(
        await legacySnapshot().exists(),
        isTrue,
        reason: 'the shared legacy slot is the other account\'s only copy',
      );

      await FullBackupService.clearLocalSnapshot(underscored);
      expect(await legacySnapshot().exists(), isFalse);
    });
  });
}
