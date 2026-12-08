import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A form that can reject an input must REPORT the rejection.
///
/// The bug class this pins, four more times over:
///
/// * `category_management.dart` — the category dialog validated the name
///   with a bare `if (_nameController.text.trim().isEmpty) return;`. The
///   dialog stayed open and NOTHING happened, so an empty name was
///   indistinguishable from a dead Save button.
/// * `auto_tag_rules_screen.dart` — the "add keyword" dialog and the "new
///   category" dialog did the same with an empty keyword / category name.
/// * `edit_transaction.dart` — the "new category" dialog did the same with
///   an empty name.
/// * `savings_challenges_screen.dart` — the custom-challenge sheet did the
///   same with an empty challenge name.
///
/// The four wealth-asset sheets had the same bug in a different shape and
/// are pinned by `test/asset_sheet_validation_test.dart`.
///
/// A rejection that is not reported is indistinguishable from a broken
/// button: the user has no way to tell a missing field from a dead Save.
void main() {
  group('the category dialog', () {
    late String source;

    setUpAll(() {
      source =
          File('lib/Screens/category_management.dart').readAsStringSync();
    });

    test('does not swallow an empty name', () {
      expect(
        source,
        isNot(contains('if (_nameController.text.trim().isEmpty) return;')),
        reason: 'A bare `return` rejects the entry SILENTLY.',
      );
    });

    test('reports the rejection on the field', () {
      expect(
        source,
        contains('errorText: _error'),
        reason: 'The reason has to be visible on the field the user typed in.',
      );
      expect(
        source,
        contains('setState(() => _error ='),
        reason: 'The rejection has to be recorded so it can be shown.',
      );
    });
  });

  group('the auto-tag rule dialogs', () {
    late String source;

    setUpAll(() {
      source =
          File('lib/Screens/auto_tag_rules_screen.dart').readAsStringSync();
    });

    test('does not swallow an empty keyword or category name', () {
      expect(
        source,
        isNot(contains('if (kw.isEmpty) return;')),
        reason: 'A bare `return` rejects the keyword SILENTLY.',
      );
      expect(
        source,
        isNot(contains('if (name.isEmpty) return;')),
        reason: 'A bare `return` rejects the category name SILENTLY.',
      );
    });

    test('reports the rejection in the dialog', () {
      expect(
        source,
        contains('errorText'),
        reason: 'The reason has to be visible in the dialog.',
      );
      expect(
        source,
        contains('setDialogState'),
        reason: 'A dialog is not a StatefulWidget by itself — the error '
            'state needs a StatefulBuilder to be shown.',
      );
    });
  });

  group('the new-category dialog in the transaction editor', () {
    late String source;

    setUpAll(() {
      source = File('lib/Screens/edit_transaction.dart').readAsStringSync();
    });

    test('does not swallow an empty name', () {
      expect(
        source,
        isNot(contains('if (text.isEmpty) return;')),
        reason: 'A bare `return` rejects the category SILENTLY.',
      );
    });

    test('reports the rejection in the dialog', () {
      expect(
        source,
        contains('errorText'),
        reason: 'The reason has to be visible in the dialog.',
      );
      expect(
        source,
        contains('setDialogState'),
        reason: 'A dialog is not a StatefulWidget by itself — the error '
            'state needs a StatefulBuilder to be shown.',
      );
    });
  });

  group('the custom savings-challenge sheet', () {
    late String source;

    setUpAll(() {
      source =
          File('lib/Screens/savings_challenges_screen.dart').readAsStringSync();
    });

    test('does not swallow an empty name', () {
      expect(
        source,
        isNot(contains('if (_nameCtrl.text.trim().isEmpty) return;')),
        reason: 'A bare `return` rejects the challenge SILENTLY.',
      );
    });

    test('reports the rejection in the sheet', () {
      expect(
        source,
        contains('errorMessage: _error'),
        reason: 'The sheet has to show the reason it refused to submit.',
      );
      expect(
        source,
        contains('setState(() => _error ='),
      );
      expect(
        source,
        contains("ValueKey('challenge_sheet_error')"),
        reason: 'The error needs a stable key so an E2E test can find it.',
      );
    });
  });

  test('no other form rejects an input with a bare return', () {
    // A sweep over the screens, with an explicit allow-list for the guards
    // that are NOT rejections (a no-op helper, a clipboard copy, a guard
    // that already reported the problem).
    const screens = <String>[
      'lib/Screens/category_management.dart',
      'lib/Screens/auto_tag_rules_screen.dart',
      'lib/Screens/edit_transaction.dart',
      'lib/Screens/savings_challenges_screen.dart',
      'lib/Screens/asset_detail_screen.dart',
      'lib/Screens/credit_card_detail_screen.dart',
      'lib/Screens/real_estate_detail_screen.dart',
      'lib/Screens/vehicle_detail_screen.dart',
      'lib/Screens/insurance_policy_screen.dart',
    ];
    final pattern = RegExp(r'if \([^)]*\.isEmpty[^)]*\)\s*return;');
    for (final path in screens) {
      final file = File(path);
      if (!file.existsSync()) continue;
      final source = file.readAsStringSync();
      final match = pattern.firstMatch(source);
      expect(
        match,
        isNull,
        reason: '$path still rejects an input with a bare `return`: '
            '${match?.group(0)}. A rejection that is not REPORTED looks '
            'exactly like a dead button.',
      );
    }
  });
}
