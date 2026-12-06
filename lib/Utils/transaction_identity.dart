import 'package:money_control/Models/transaction.dart';

/// Rewrites the owner-identity fields of a restored transaction so they name
/// the account being restored into.
///
/// The local device mirror carries no record of the uid it was taken under, so
/// the owner can only be recognised by the shape of the row: a transaction
/// whose *other* side is empty (or the `External` sentinel) is a single-party
/// row and therefore owned by the account that produced it. Anything else
/// names a real counterparty — a friend in a split bill — and is left alone,
/// because rewriting it would credit the wrong person.
///
/// Mutates [data] in place and returns it.
Map<String, dynamic> remapTransactionIdentity(
  Map<String, dynamic> data, {
  required String currentEmail,
  required String currentUid,
}) {
  final replacement = currentUid.isNotEmpty ? currentUid : currentEmail;
  if (replacement.isEmpty) return data;

  /// The replacement for [value] when it names the account being restored
  /// into, else null.
  String? remap(Object? value) {
    if (value is! String || value.isEmpty) return null;
    if (value == currentUid || value == currentEmail) return replacement;
    return null;
  }

  /// Whether [value] names a real counterparty (somebody else in the app).
  bool hasRealCounterparty(Object? value) {
    final text = value?.toString() ?? '';
    return text.isNotEmpty && text != kExternalCounterparty;
  }

  for (final field in const ['uid', 'senderId', 'recipientId']) {
    if (!data.containsKey(field)) continue;
    final mapped = remap(data[field]);
    if (mapped != null) {
      data[field] = mapped;
    } else if (field == 'uid') {
      // `uid` on a document inside the account's own tree is the owner by
      // definition, so it always tracks the signed-in account.
      data[field] = replacement;
    } else if (field == 'senderId' &&
        !hasRealCounterparty(data['recipientId'])) {
      // Expense owned by the account that produced the backup.
      data[field] = replacement;
    } else if (field == 'recipientId' &&
        !hasRealCounterparty(data['senderId'])) {
      // Income owned by the account that produced the backup.
      data[field] = replacement;
    }
  }
  return data;
}
