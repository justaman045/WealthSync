import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Strips the `//` line comments from [source].
///
/// A source scan must not match a pattern that only appears in a COMMENT:
/// the screens here explain the traps they used to have, and those
/// explanations read like the code they replaced.
String _stripComments(String source) {
  return source
      .split('\n')
      .map((line) {
        final index = line.indexOf('//');
        return index < 0 ? line : line.substring(0, index);
      })
      .join('\n');
}

/// The typed wealth-asset sheets must VALIDATE before they save, and must
/// not close when the entry is rejected.
///
/// The bug this pins, three times over:
///
/// * `real_estate_detail_screen.dart` — the host's `onSave` validated with a
///   bare `if (name.isEmpty || currentValue <= 0) return;`. The host
///   returned NORMALLY, so the sheet popped as if the property had been
///   created — and NOTHING was written. The user watched their property
///   vanish with no message at all.
/// * `vehicle_detail_screen.dart` — the same, for a vehicle.
/// * `insurance_policy_screen.dart` — the same, for a policy.
///
/// The generic asset sheet (`asset_detail_screen.dart`) had the bug in the
/// other shape: it stayed open and NOTHING happened, so a missing field
/// looked exactly like a dead Save button. All four now go through the same
/// pure validator (`validateAssetEntry`) and REPORT the rejection.
///
/// The rules themselves are pinned behaviourally by
/// `test/asset_entry_validation_test.dart`; this file pins the WIRING — the
/// part that can only be checked by reading the screen.
void main() {
  const screens = <String, List<String>>{
    // The label of the required text field and the label of the amount field.
    'lib/Screens/real_estate_detail_screen.dart': [
      'Property name / description',
      'Current market value',
    ],
    'lib/Screens/vehicle_detail_screen.dart': [
      'Make (e.g. Maruti, Honda)',
      'Current market value',
    ],
    'lib/Screens/insurance_policy_screen.dart': [
      'Policy name / insurer',
      'Sum assured / corpus',
    ],
  };

  for (final entry in screens.entries) {
    final path = entry.key;
    final requiredLabel = entry.value[0];
    final amountLabel = entry.value[1];

    group(path, () {
      late String source;

      setUpAll(() {
        expect(File(path).existsSync(), isTrue, reason: '$path is missing');
        source = File(path).readAsStringSync();
      });

      test('the required field and the amount field are marked', () {
        // The pattern is whitespace-insensitive on purpose: `dart format` is
        // free to re-wrap the `_FieldDef` calls, and a source scan that
        // breaks on a re-wrap would be pinned to the formatting rather than
        // to the behaviour.
        final requiredPattern = RegExp(
          '_FieldDef\\(\\s*"${RegExp.escape(requiredLabel)}",\\s*'
          r'TextInputType\.text,\s*required:\s*true',
          multiLine: true,
        );
        expect(
          requiredPattern.hasMatch(source),
          isTrue,
          reason: 'The "$requiredLabel" field must be marked required, or '
              'the validator never rejects an empty one.',
        );
        final amountPattern = RegExp(
          '_FieldDef\\(\\s*"${RegExp.escape(amountLabel)}",\\s*'
          r'TextInputType\.number,\s*required:\s*true,\s*isAmount:\s*true',
          multiLine: true,
        );
        expect(
          amountPattern.hasMatch(source),
          isTrue,
          reason: 'The "$amountLabel" field must be the sheet\'s amount '
              'field, or the zero-value check never applies to it.',
        );
      });

      test('the sheet validates BEFORE it saves', () {
        final validateIndex = source.indexOf('validateAssetEntry(');
        final saveIndex = source.indexOf('await widget.onSave(');
        expect(
          validateIndex,
          isNonNegative,
          reason: 'The sheet must go through the shared validator.',
        );
        expect(saveIndex, isNonNegative);
        expect(
          validateIndex,
          lessThan(saveIndex),
          reason: 'The validation has to run BEFORE the save: a rejection '
              'after the write is useless.',
        );
      });

      test('a rejected entry does NOT close the sheet', () {
        final validateIndex = source.indexOf('validateAssetEntry(');
        final popIndex = source.indexOf('Navigator.pop(context)');
        expect(popIndex, isNonNegative);
        // Between the validation and the pop there must be a `return` that
        // leaves the sheet open — the rejection path.
        final between = source.substring(validateIndex, popIndex);
        expect(
          between,
          contains('return;'),
          reason: 'A rejected entry must leave the sheet OPEN so the user '
              'can fix it. A pop before the rejection is handled closes the '
              'sheet as if the entry had been saved.',
        );
        expect(
          between,
          contains('setState(() => _error'),
          reason: 'The rejection must be REPORTED: the sheet has to show the '
              'reason, not close silently.',
        );
      });

      test('the rejection reason is shown to the user', () {
        expect(
          source,
          contains('AppStrings.assetEntryMissingField'),
          reason: 'The missing field has to be named.',
        );
        expect(
          source,
          contains('AppStrings.assetEntryInvalidAmount'),
        );
        expect(
          source,
          contains('_sheet_error'),
          reason: 'The error needs a stable key so an E2E test can find it.',
        );
      });

      test('the host has no silent-rejection path of its own', () {
        // The host must NOT validate. A guard here would be a SILENT
        // rejection: the host returns normally, the sheet pops as if the
        // entry had been created, and NOTHING is written. The sheet's
        // validator is the single decision point.
        final hostSaveIndex = source.indexOf('onSave: (values');
        expect(hostSaveIndex, isNonNegative);
        final hostGuard = RegExp(
          r'if \([^)]*isEmpty[^)]*\)\s*return;',
        ).firstMatch(source.substring(hostSaveIndex));
        expect(
          hostGuard,
          isNull,
          reason: 'The host must not reject an entry with a bare `return` — '
              'the sheet validates first and refuses to close.',
        );
      });
    });
  }

  test('no other wealth-asset sheet validates with a bare return', () {
    // The same bug class in a screen nobody looked at yet would ship the
    // same way. These are the sheets that write a wealth asset.
    const assetSheets = <String>[
      'lib/Screens/asset_detail_screen.dart',
      'lib/Screens/credit_card_detail_screen.dart',
      'lib/Screens/real_estate_detail_screen.dart',
      'lib/Screens/vehicle_detail_screen.dart',
      'lib/Screens/insurance_policy_screen.dart',
    ];
    for (final path in assetSheets) {
      final file = File(path);
      if (!file.existsSync()) continue;
      final source = file.readAsStringSync();
      // A bare `return` inside an `onSave` callback is the silent-rejection
      // shape: the host returns normally and the sheet pops.
      final onSaveIndex = source.indexOf('onSave:');
      if (onSaveIndex < 0) continue;
      final guardPattern = RegExp(
        r'if \([^)]*isEmpty[^)]*\)\s*return;',
      );
      for (final match in guardPattern.allMatches(source.substring(onSaveIndex))) {
        fail('$path still rejects an entry with a bare `return`: '
            '${match.group(0)}');
      }
    }
  });

  group('a failed write is REPORTED', () {
    // A write that FAILS used to leave the spinner running (or close the
    // sheet as if the entry had been created), so a failed save was
    // indistinguishable from a dead Save button.
    const sheets = <String>[
      'lib/Screens/asset_detail_screen.dart',
      'lib/Screens/credit_card_detail_screen.dart',
      'lib/Screens/real_estate_detail_screen.dart',
      'lib/Screens/vehicle_detail_screen.dart',
      'lib/Screens/insurance_policy_screen.dart',
    ];

    for (final path in sheets) {
      test(path, () {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: '$path is missing');
        final source = file.readAsStringSync();
        expect(
          source,
          contains('catch (e)'),
          reason: '$path must catch a failed write: an unhandled exception '
              'leaves the sheet spinning with no explanation.',
        );
        expect(
          source.contains('assetEntrySaveFailed') ||
              source.contains('CreditCardEntryError.saveFailed'),
          isTrue,
          reason: '$path must name the failure so the user is told why '
              'nothing was saved.',
        );
      });
    }
  });

  test('the generic asset host has no silent-drop guard of its own', () {
    // `if (!mounted) return;` in the host's `onSave` is a SILENT drop: the
    // host returns normally, the sheet pops as if the entry had been
    // created, and NOTHING is written. The user watches their asset vanish
    // with no message at all.
    final source =
        File('lib/Screens/asset_detail_screen.dart').readAsStringSync();
    final hostSaveIndex = source.indexOf('onSave: (data) async {');
    expect(hostSaveIndex, isNonNegative);
    // Only the host's own callback — a `mounted` guard in `_delete` (a
    // different method) is fine.
    final hostEnd = source.indexOf('},\n        ),', hostSaveIndex);
    expect(hostEnd, greaterThan(hostSaveIndex));
    // The comments are stripped first: the source explains WHY there is no
    // `mounted` guard, and that explanation must not read as one.
    final hostBody = _stripComments(source.substring(hostSaveIndex, hostEnd));
    final guard = RegExp(
      r'if \(!mounted\) return;',
    ).firstMatch(hostBody);
    expect(
      guard,
      isNull,
      reason: 'The host must not drop the write: a guard there makes the '
          'sheet close as if the entry had been created while nothing was '
          'written.',
    );
    expect(
      hostBody,
      contains('if (mounted) setState(() => _saving = true);'),
      reason: 'Only the setState calls need the mounted guard.',
    );
  });
}
