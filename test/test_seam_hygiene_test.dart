import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A global test seam: a static field a test can assign to take over a
/// dependency.
class _Seam {
  const _Seam({
    required this.file,
    required this.owner,
    required this.field,
    required this.resets,
  });

  /// The lib file that declares it.
  final String file;

  /// The class that owns it — empty for a top-level variable.
  final String owner;

  /// The field name.
  final String field;

  /// How a test file may put it back. Any one of these is enough.
  final List<String> resets;

  /// The qualified name a test file assigns through.
  String get qualified => owner.isEmpty ? field : '$owner.$field';
}

/// Every mutable static seam in the app.
///
/// A seam is global state. If a test sets one and never puts it back, the
/// NEXT test in the same file inherits it — and the failure lands on a test
/// that has nothing to do with the seam. That is the classic order-dependent
/// flake: it passes on a clean run, fails on a re-run, and points at the
/// wrong line.
const List<_Seam> _seams = [
  _Seam(
    file: 'lib/Utils/controller_session_guard.dart',
    owner: '',
    field: 'currentUserOverride',
    resets: ['currentUserOverride = null'],
  ),
  _Seam(
    file: 'lib/Controllers/subscription_controller.dart',
    owner: 'SubscriptionController',
    field: 'readUpgradeRequestOverride',
    resets: ['SubscriptionController.resetForTest'],
  ),
  _Seam(
    file: 'lib/Controllers/subscription_controller.dart',
    owner: 'SubscriptionController',
    field: 'writeUpgradeOverride',
    resets: ['SubscriptionController.resetForTest'],
  ),
  _Seam(
    file: 'lib/Repositories/transaction_repository.dart',
    owner: 'TransactionRepository',
    field: 'authOverride',
    resets: ['TransactionRepository.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/app_analytics.dart',
    owner: 'AppAnalytics',
    field: 'debugLogHook',
    resets: ['AppAnalytics.debugLogHook = null'],
  ),
  _Seam(
    file: 'lib/Services/emergency_fund_service.dart',
    owner: 'EmergencyFundService',
    field: 'uidOverride',
    resets: ['EmergencyFundService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/notification_service.dart',
    owner: 'NotificationService',
    field: 'postOverride',
    resets: ['NotificationService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/offline_queue.dart',
    owner: 'OfflineQueueService',
    field: 'storageOverride',
    resets: ['OfflineQueueService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/local_backup_service.dart',
    owner: 'LocalBackupService',
    field: 'fetchOverride',
    resets: ['LocalBackupService.resetSchedulingForTest'],
  ),
  _Seam(
    file: 'lib/Services/local_backup_service.dart',
    owner: 'LocalBackupService',
    field: 'writeOverride',
    resets: ['LocalBackupService.resetSchedulingForTest'],
  ),
  _Seam(
    file: 'lib/Services/local_backup_service.dart',
    owner: 'LocalBackupService',
    field: 'readOverride',
    resets: ['LocalBackupService.resetSchedulingForTest'],
  ),
  _Seam(
    file: 'lib/Services/local_backup_service.dart',
    owner: 'LocalBackupService',
    field: 'backupDirOverride',
    resets: ['LocalBackupService.resetSchedulingForTest'],
  ),
  _Seam(
    file: 'lib/Services/local_backup_service.dart',
    owner: 'LocalBackupService',
    field: 'ownerUidOverride',
    resets: ['LocalBackupService.resetSchedulingForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'fetchCollectionOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'fetchProfileOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'fetchPortfolioOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'writeOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'batchWriteOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'docWriteOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'signedInEmailOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'collectionsOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'cacheInvalidateOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/full_backup_service.dart',
    owner: 'FullBackupService',
    field: 'snapshotDirOverride',
    resets: ['FullBackupService.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/update_checker.dart',
    owner: 'UpdateChecker',
    field: 'httpClientFactory',
    resets: ['UpdateChecker.httpClientFactory = null'],
  ),
  _Seam(
    file: 'lib/Services/update_checker.dart',
    owner: 'UpdateChecker',
    field: 'temporaryDirectoryOverride',
    resets: ['UpdateChecker.temporaryDirectoryOverride = null'],
  ),
  _Seam(
    file: 'lib/Services/update_checker.dart',
    owner: 'UpdateChecker',
    field: 'installOverride',
    resets: ['UpdateChecker.installOverride = null'],
  ),
  _Seam(
    file: 'lib/Services/update_checker.dart',
    owner: 'UpdateChecker',
    field: 'retryDelay',
    resets: ['UpdateChecker.retryDelay ='],
  ),
  _Seam(
    file: 'lib/Services/update_checker.dart',
    owner: 'UpdateChecker',
    field: 'supportsInAppUpdateOverride',
    resets: ['UpdateChecker.supportsInAppUpdateOverride = null'],
  ),
  // The cipher's key is state too — it is reached through a setter method
  // rather than a public field, so it is listed by hand.
  _Seam(
    file: 'lib/Services/backup_cipher.dart',
    owner: 'BackupCipher',
    field: '_cachedKey',
    resets: ['BackupCipher.resetForTest'],
  ),
  _Seam(
    file: 'lib/Services/backup_cipher.dart',
    owner: 'BackupCipher',
    field: '_keyUnavailableForTest',
    resets: ['BackupCipher.resetForTest'],
  ),
];

/// Finds the mutable static fields annotated `@visibleForTesting`.
///
/// The scan is deliberately conservative: it looks for an annotation on its
/// own line, then reads the declaration that follows it.
List<String> scanStaticSeams(String source) {
  final lines = source.split('\n');
  final found = <String>[];

  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim() != '@visibleForTesting') continue;

    final buffer = StringBuffer();
    for (var j = i + 1; j < lines.length && j < i + 15; j++) {
      final line = lines[j];
      buffer.write(line);
      buffer.write('\n');

      final trimmed = line.trim();
      if (trimmed.startsWith('//')) continue;

      // A function TYPE may contain braces (named parameters); a method
      // body starts with one too. Only a brace that is not part of a
      // `Function(` type ends the declaration.
      if (line.contains('{') && !line.contains('Function(')) break;
      if (line.contains(';')) break;
    }

    final declaration = buffer.toString();

    final staticField = RegExp(
      r'^\s*static\s+([^;]+?)\s+(\w+)\s*[;=]',
      multiLine: true,
      dotAll: true,
    ).firstMatch(declaration);
    if (staticField != null) {
      final decl = staticField.group(1)!.trim();
      // A getter or a setter is not state.
      if (!decl.endsWith(' get') && !decl.endsWith(' set')) {
        found.add(staticField.group(2)!);
      }
      continue;
    }

    // A top-level variable is implicitly static.
    final topLevel = RegExp(
      r'^([A-Za-z_][^;=]*?)\s+(\w+)\s*;',
      multiLine: true,
      dotAll: true,
    ).firstMatch(declaration);
    if (topLevel != null) {
      final decl = topLevel.group(1)!.trim();
      if (!decl.endsWith(' get') && !decl.endsWith(' set')) {
        found.add(topLevel.group(2)!);
      }
    }
  }

  return found;
}

void main() {
  late List<File> testFiles;

  setUpAll(() {
    testFiles = Directory('test')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('_test.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  });

  group('the seam inventory', () {
    test('every seam still exists where the list says it does', () {
      for (final seam in _seams) {
        final file = File(seam.file);
        expect(
          file.existsSync(),
          isTrue,
          reason: '${seam.file} does not exist — the seam list needs '
              'updating',
        );

        final source = file.readAsStringSync();
        expect(
          source.contains(seam.field),
          isTrue,
          reason: '${seam.qualified} no longer exists in ${seam.file} — the '
              'seam list needs updating',
        );
      }
    });

    test('every seam the app declares is on the list', () {
      // A new seam that is not on the list would not be checked for leaks,
      // so a leak could land unnoticed.
      final libFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      final declared = <String, String>{};
      for (final file in libFiles) {
        for (final name in scanStaticSeams(file.readAsStringSync())) {
          declared[name] = file.path;
        }
      }

      for (final entry in declared.entries) {
        final known = _seams.any((s) => s.field == entry.key);
        expect(
          known,
          isTrue,
          reason: '${entry.key} is a new static test seam in ${entry.value} — '
              'add it to the list so it is checked for leaks',
        );
      }
    });

    test('the list has no duplicates', () {
      final names = _seams.map((s) => '${s.file}#${s.field}').toList();

      expect(names.toSet(), hasLength(names.length));
    });
  });

  group('the tests that use a seam', () {
    for (final seam in _seams) {
      test('${seam.qualified} is put back by every test file that sets it',
          () {
        final assignment = RegExp(
          '${RegExp.escape(seam.qualified)}\\s*=(?!=)',
        );

        for (final file in testFiles) {
          final source = file.readAsStringSync();
          if (!assignment.hasMatch(source)) continue;

          final resets = seam.resets.any((r) => source.contains(r));
          expect(
            resets,
            isTrue,
            reason: '${file.path} assigns ${seam.qualified} but never puts it '
                'back — the next test in the file inherits it',
          );
        }
      });
    }

    test('no test file assigns a seam that is not on the list', () {
      final known = _seams.map((s) => s.qualified).toSet();

      // Every `Owner.field =` assignment in a test file, where `Owner` is a
      // class that owns a seam, has to be a seam we know about.
      for (final file in testFiles) {
        final source = file.readAsStringSync();
        for (final seam in _seams) {
          if (known.contains(seam.qualified)) continue;
          expect(
            source.contains('${seam.qualified} ='),
            isFalse,
            reason: '${file.path} assigns ${seam.qualified}',
          );
        }
      }
    });
  });
}
