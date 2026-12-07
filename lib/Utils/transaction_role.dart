import 'package:money_control/Models/transaction.dart';

/// Which side of a transaction the user is on.
///
/// This is the ONE resolver for "did this row move money in or out of the
/// user's accounts?". It exists because the question had been answered
/// differently in four places, and two of them disagreed:
///
///  * `home_math.dart` (the Home card) and `analytics_controller.dart` (the
///    Forecast screen) skipped a row the user is on BOTH sides of — a
///    self-transfer — so it was neither income nor spending;
///  * `Screens/analytics.dart` (the Analytics screen) and `tax_summary.dart`
///    (the tax report behind the PDF export) used two independent `if`s, so a
///    self-transfer was counted as income AND as spending at the same time.
///
/// The two answers cannot both be right. The Home card's rule is the one the
/// codebase documents and tests ("a transaction where the user is both sender
/// and recipient is neither income nor spending"), and it is the one that
/// agrees with the bank balance: a self-transfer moves money between the
/// user's own accounts, so nothing was earned and nothing was spent.
///
/// Note this is deliberately NOT the same question as "does this row affect
/// the balance?". `WealthService.calculateBankBalance` counts a self-transfer
/// ONCE, as an outflow, because the app models one combined balance and the
/// money left one of the user's accounts. That behaviour is pinned by
/// `test/wealth_service_test.dart` and is left alone.
enum TransactionRole {
  /// The user is neither the sender nor the recipient — a foreign document
  /// that happens to be in the stream.
  none,

  /// The user is the recipient: money came in.
  income,

  /// The user is the sender: money went out.
  expense,

  /// The user is BOTH the sender and the recipient: a self-transfer. Money
  /// moved between the user's own accounts, so it is neither income nor
  /// spending.
  selfTransfer,
}

/// Resolves the user's role in [tx].
///
/// [uid] is the signed-in user's id. A row the user is not part of at all is
/// [TransactionRole.none] — it is ignored by every report.
TransactionRole resolveTransactionRole(TransactionModel tx, String uid) =>
    resolveTransactionRoleByIds(
      senderId: tx.senderId,
      recipientId: tx.recipientId,
      uid: uid,
    );

/// The user's role in a row identified only by its sender/recipient ids.
///
/// The background worker reads raw Firestore maps, not [TransactionModel]s,
/// so the rule needs an id-only entry point — otherwise the worker would
/// carry its own second copy of it.
TransactionRole resolveTransactionRoleByIds({
  required Object? senderId,
  required Object? recipientId,
  required String uid,
}) {
  // An empty uid means "there is no signed-in user". It must NOT be treated
  // as a real id: the model stores an absent id as '', so every INCOME row
  // carries `senderId == ''` and would be classified as the user's own
  // expense — the screen would report the salary as spending. Callers that
  // can run without a session (`export_service.dart` uses
  // `currentUser?.uid ?? ''`) depend on this.
  if (uid.isEmpty) return TransactionRole.none;
  final isSender = senderId == uid;
  final isRecipient = recipientId == uid;
  if (isSender && isRecipient) return TransactionRole.selfTransfer;
  if (isSender) return TransactionRole.expense;
  if (isRecipient) return TransactionRole.income;
  return TransactionRole.none;
}

/// True when [tx] is money the user earned or received — not a self-transfer
/// and not a foreign row.
///
/// "Received" is not the same as "counted as income": a refund or a transfer
/// carries the same shape as a salary credit and is excluded by the
/// category rules (see `isNonIncomeCategory`), not here.
bool isIncomeForUser(TransactionModel tx, String uid) =>
    resolveTransactionRole(tx, uid) == TransactionRole.income;

/// True when [tx] is money the user spent — not a self-transfer and not a
/// foreign row.
bool isExpenseForUser(TransactionModel tx, String uid) =>
    resolveTransactionRole(tx, uid) == TransactionRole.expense;
