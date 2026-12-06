import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Config/feature_flags.dart';

/// Feature-coverage contract.
///
/// `test/feature_flags_test.dart` proves that every registered flag is wired
/// into `lib/` — but it says nothing about the TESTS. A feature can be fully
/// gated, fully implemented and completely untested: `emergency_fund`,
/// `ai_other_items` and `full_backup` were exactly that for months (the
/// admin could break any of them and the whole suite stayed green).
///
/// This file closes that gap structurally: every key in the registry must be
/// referenced by at least one unit or E2E test file. Adding a flag therefore
/// forces a decision about its coverage instead of leaving it to chance.
///
/// The reference must be a real one: comments are stripped before the scan,
/// so documenting a flag does not count as testing it.
void main() {
  /// Strips Dart comments so a flag that is only *mentioned* in a comment
  /// does not count as covered.
  String stripComments(String source) {
    return source
        .replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '')
        .split('\n')
        .map((line) {
          final index = line.indexOf('//');
          return index == -1 ? line : line.substring(0, index);
        })
        .join('\n');
  }

  /// Every `.dart` file under [dir], excluding [exclude].
  List<File> dartFilesIn(String dir, {Set<String> exclude = const {}}) {
    final root = Directory(dir);
    if (!root.existsSync()) return const [];
    final out = <File>[];
    for (final entity in root.listSync(recursive: true)) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.dart')) continue;
      if (exclude.any((path) => entity.path.endsWith(path))) continue;
      out.add(entity);
    }
    out.sort((a, b) => a.path.compareTo(b.path));
    return out;
  }

  group('feature flag coverage', () {
    test('every registered flag is referenced by a unit or E2E test', () {
      // `feature_flags_test.dart` is EXCLUDED: its `const keys = [...]` list
      // only asserts that a key is still registered — it is a registry check,
      // not a test of the feature's behaviour. Counting it would let a flag
      // with no coverage at all pass this contract.
      //
      // This file is excluded too: it reads the keys from the registry, so it
      // never names one, but excluding it keeps the rule honest if the
      // implementation ever changes.
      final sources = <String, String>{
        for (final file in [
          ...dartFilesIn(
            'test',
            exclude: {'feature_coverage_test.dart', 'feature_flags_test.dart'},
          ),
          ...dartFilesIn('integration_test'),
        ])
          file.path: stripComments(file.readAsStringSync()),
      };
      expect(sources, isNotEmpty, reason: 'no test files were found');

      final uncovered = <String>[];
      for (final flag in FeatureFlag.all) {
        final pattern = RegExp(
          "['\"]${RegExp.escape(flag.key)}['\"]",
        );
        final covered = sources.entries.any(
          (entry) => pattern.hasMatch(entry.value),
        );
        if (!covered) uncovered.add(flag.key);
      }

      expect(
        uncovered,
        isEmpty,
        reason:
            'These registered features are not referenced by ANY unit or E2E '
            'test, so nothing would notice if they broke:\n'
            '  ${uncovered.join('\n  ')}\n'
            'Add a behavioural test for each, or (if a flag genuinely has no '
            'user-facing behaviour) remove it from the registry.',
      );
    });

    test('every registered flag is also reachable in the app code', () {
      // The mirror image of the coverage check: a flag that only exists in
      // the registry and in a test is a feature nobody can reach.
      final sources = <String, String>{
        for (final file in dartFilesIn('lib'))
          file.path: stripComments(file.readAsStringSync()),
      };
      final unreachable = <String>[];
      for (final flag in FeatureFlag.all) {
        final pattern = RegExp(
          "['\"]${RegExp.escape(flag.key)}['\"]",
        );
        final inApp = sources.entries.any((entry) {
          if (entry.key.endsWith('Config/feature_flags.dart')) return false;
          return pattern.hasMatch(entry.value);
        });
        if (!inApp) unreachable.add(flag.key);
      }

      expect(
        unreachable,
        isEmpty,
        reason:
            'These registered features are never mentioned in lib/ outside the '
            'registry, so the flag controls nothing:\n'
            '  ${unreachable.join('\n  ')}',
      );
    });
  });
}
