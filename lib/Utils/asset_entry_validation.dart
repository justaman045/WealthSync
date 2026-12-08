/// Validation for the generic wealth-asset entry sheet.
///
/// The sheet used to validate with bare `return`s inside the widget:
///
/// ```dart
/// if (_controllers[f.key]?.text.trim().isEmpty ?? true) return;
/// ```
///
/// The sheet stayed open and NOTHING happened — no message, no field
/// highlight. A user who missed a required field (or typed 0 into the amount)
/// had no way to tell a missing field from a dead Save button.
///
/// The rules live here, as a pure function, so they can be pinned by a unit
/// test instead of only being reachable through the widget tree.
library;

/// Why an asset entry could not be saved.
enum AssetEntryError {
  /// A required field was left empty.
  missingRequiredField,

  /// The amount field held zero, a negative number, or something that is not
  /// a number at all.
  invalidAmount,
}

/// The outcome of validating an asset sheet.
///
/// [fieldLabel] names the offending field for [AssetEntryError.missingRequiredField]
/// and is null for [AssetEntryError.invalidAmount].
class AssetEntryRejection {
  final AssetEntryError error;
  final String? fieldLabel;

  const AssetEntryRejection(this.error, [this.fieldLabel]);
}

/// One field of an asset sheet, reduced to what validation needs.
///
/// The screen owns the real field definitions (they live next to the asset
/// config); this is the projection the validator works on.
class AssetEntryField {
  /// The label shown to the user — used to name the offending field.
  final String label;

  /// Whether the field must be filled in.
  final bool required;

  /// Whether the field currently holds a value.
  final bool filled;

  const AssetEntryField({
    required this.label,
    required this.required,
    required this.filled,
  });
}

/// Validates an asset sheet. Returns null when the entry can be saved.
///
/// The order matters and is part of the contract: a missing required field is
/// reported before an invalid amount, so the user is pointed at the first
/// thing they still have to fix.
AssetEntryRejection? validateAssetEntry({
  required List<AssetEntryField> fields,
  required bool amountValid,
}) {
  for (final f in fields) {
    if (!f.required) continue;
    if (!f.filled) {
      return AssetEntryRejection(
        AssetEntryError.missingRequiredField,
        f.label,
      );
    }
  }
  if (!amountValid) {
    return const AssetEntryRejection(AssetEntryError.invalidAmount);
  }
  return null;
}
