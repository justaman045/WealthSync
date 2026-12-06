import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/data/challenge_presets.dart';

/// The built-in savings-challenge library. Starting a preset writes a
/// Firestore challenge that carries the preset's `id`, `trackingType` and
/// `trackedCategory`, and the controller computes the progress from those
/// three fields.
///
/// The failure this file guards against is a preset that is *listed* but
/// cannot work:
///
///   * a duplicate id — the "started" check (`c.presetId != null`) then hides
///     BOTH presets the moment the user starts one of them;
///   * a `no_spend_category` preset with no `trackedCategory` — the progress
///     is computed against a null category and the challenge can never move
///     off zero, so it can never be completed;
///   * a missing name, emoji or description — an empty card.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final presets = challengePresets;

  group('the preset library', () {
    test('it is not empty', () {
      expect(presets, isNotEmpty);
    });

    test('every preset id is unique', () {
      final ids = presets.map((p) => p.id).toList();
      final duplicates = ids.toSet().where(
            (id) => ids.where((x) => x == id).length > 1,
          );

      expect(
        duplicates,
        isEmpty,
        reason: 'the "already started" check matches on presetId — a '
            'duplicate id hides both presets at once',
      );
    });

    test('no preset id is empty or padded', () {
      for (final p in presets) {
        expect(p.id, isNotEmpty, reason: '${p.name} has no id');
        expect(p.id.trim(), p.id, reason: '${p.name} has a padded id');
      }
    });

    test('every preset has a name, an emoji and a description', () {
      for (final p in presets) {
        expect(p.name, isNotEmpty, reason: '${p.id} has no name');
        expect(p.name.trim(), p.name, reason: '${p.id} has a padded name');
        expect(p.emoji, isNotEmpty, reason: '${p.id} has no emoji');
        expect(
          p.description,
          isNotEmpty,
          reason: '${p.id} has no description',
        );
      }
    });

    test('every preset has a known tracking type', () {
      for (final p in presets) {
        expect(
          p.trackingType,
          anyOf('savings', 'no_spend_category'),
          reason: '${p.id} has an unknown tracking type '
              '"${p.trackingType}" — the controller only knows these two',
        );
      }
    });

    test('the target amount is never negative', () {
      for (final p in presets) {
        expect(
          p.targetAmount,
          greaterThanOrEqualTo(0),
          reason: '${p.id} has a negative target',
        );
      }
    });

    test('the duration is never negative', () {
      for (final p in presets) {
        expect(
          p.durationDays,
          greaterThanOrEqualTo(0),
          reason: '${p.id} has a negative duration',
        );
      }
    });

    test('a duration is either zero (user picks) or a sane number of days',
        () {
      for (final p in presets) {
        if (p.durationDays == 0) continue;
        expect(
          p.durationDays,
          lessThanOrEqualTo(730),
          reason: '${p.id} runs for ${p.durationDays} days — the date picker '
              'only offers up to 730',
        );
        expect(p.durationDays, greaterThanOrEqualTo(1));
      }
    });
  });

  group('the no-spend presets', () {
    final noSpend = presets
        .where((p) => p.trackingType == 'no_spend_category')
        .toList();

    test('there is at least one of them', () {
      expect(noSpend, isNotEmpty);
    });

    test('every one of them carries the category it forbids', () {
      for (final p in noSpend) {
        expect(
          p.trackedCategory,
          isNotNull,
          reason: '${p.id} tracks a category but names none — its progress '
              'would be computed against null and could never move',
        );
        expect(p.trackedCategory, isNotEmpty);
        expect(p.trackedCategory!.trim(), p.trackedCategory);
      }
    });

    test('a savings preset carries no category', () {
      // A savings challenge has no category to track. A leftover category on
      // a savings preset is dead data that misleads the next reader.
      for (final p in presets) {
        if (p.trackingType == 'no_spend_category') continue;
        expect(
          p.trackedCategory,
          isNull,
          reason: '${p.id} is a savings challenge but names a category',
        );
      }
    });

    test('a no-spend preset has no target amount', () {
      // The target of a no-spend challenge is "spend nothing" — the sheet
      // hides the target field for these, so a preset target would never be
      // used and would only confuse.
      for (final p in noSpend) {
        expect(p.targetAmount, 0, reason: p.id);
      }
    });
  });

  group('the savings presets', () {
    final savings = presets
        .where((p) => p.trackingType == 'savings')
        .toList();

    test('there is at least one of them', () {
      expect(savings, isNotEmpty);
    });

    test('a preset with a target has a positive one', () {
      for (final p in savings) {
        if (p.targetAmount == 0) continue;
        expect(p.targetAmount, greaterThan(0), reason: p.id);
      }
    });
  });

  group('the presets that carry numbers', () {
    test('the 52-week target is the sum of 100..5200', () {
      // Week 1 is 100 and week 52 is 5,200, stepping up by 100 each week:
      // 100 * (52 * 53 / 2) = 137,800.
      final preset = presets.firstWhere((p) => p.id == '52week');

      var sum = 0.0;
      for (var week = 1; week <= 52; week++) {
        sum += week * 100;
      }

      expect(preset.targetAmount, 137800);
      expect(preset.targetAmount, sum);
      expect(
        preset.durationDays,
        365,
        reason: '52 weeks is 364 days; the preset rounds up to a year',
      );
    });

    test('the 10K challenge targets 10,000 over 30 days', () {
      final preset = presets.firstWhere((p) => p.id == 'save10k');

      expect(preset.targetAmount, 10000);
      expect(preset.durationDays, 30);
    });

    test('the emergency-fund preset leaves the target to the user', () {
      // The target is computed from the user's own spending when the
      // challenge starts, so the preset must not hard-code one.
      final preset = presets.firstWhere((p) => p.id == 'emergency');

      expect(preset.targetAmount, 0);
    });
  });
}
