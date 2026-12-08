import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Utils/asset_entry_validation.dart';

void main() {
  AssetEntryField field(
    String label, {
    bool required = true,
    bool filled = true,
  }) {
    return AssetEntryField(
      label: label,
      required: required,
      filled: filled,
    );
  }

  group('validateAssetEntry()', () {
    test('accepts a complete entry', () {
      expect(
        validateAssetEntry(
          fields: [field('Bank / NBFC'), field('Principal amount')],
          amountValid: true,
        ),
        isNull,
      );
    });

    // The sheet used to validate with a bare `return`: it stayed open and
    // NOTHING happened, so the user could not tell a missing field from a
    // dead Save button. The rejection has to name the offending field.
    test('rejects an empty required field and names it', () {
      final rejection = validateAssetEntry(
        fields: [field('Bank / NBFC', filled: false), field('Principal amount')],
        amountValid: true,
      );
      expect(rejection, isNotNull);
      expect(rejection!.error, AssetEntryError.missingRequiredField);
      expect(rejection.fieldLabel, 'Bank / NBFC');
    });

    test('an optional empty field is fine', () {
      expect(
        validateAssetEntry(
          fields: [
            field('Bank / NBFC'),
            field('Interest rate (%)', required: false, filled: false),
          ],
          amountValid: true,
        ),
        isNull,
      );
    });

    test('rejects a zero or unparseable amount', () {
      final rejection = validateAssetEntry(
        fields: [field('Bank / NBFC')],
        amountValid: false,
      );
      expect(rejection, isNotNull);
      expect(rejection!.error, AssetEntryError.invalidAmount);
      expect(rejection.fieldLabel, isNull);
    });

    // The order is part of the contract: the user is pointed at the first
    // thing they still have to fix, and a missing field is more specific
    // than a bad amount.
    test('a missing required field is reported before a bad amount', () {
      final rejection = validateAssetEntry(
        fields: [field('Bank / NBFC', filled: false)],
        amountValid: false,
      );
      expect(rejection!.error, AssetEntryError.missingRequiredField);
      expect(rejection.fieldLabel, 'Bank / NBFC');
    });

    test('the first missing field is the one reported', () {
      final rejection = validateAssetEntry(
        fields: [
          field('Bank / NBFC', filled: false),
          field('Principal amount', filled: false),
        ],
        amountValid: true,
      );
      expect(rejection!.fieldLabel, 'Bank / NBFC');
    });
  });
}
