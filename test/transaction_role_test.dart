import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Services/audit_service.dart';
import 'package:money_control/Services/wealth_service.dart';
import 'package:money_control/Utils/insights_math.dart';
import 'package:money_control/Utils/spending_filter.dart';
import 'package:money_control/Utils/transaction_role.dart';
import 'package:money_control/Utils/wealth_math.dart';

/// Expense convention: `amount < 0`, `senderId == uid`.
/// Income convention: `amount > 0`, `recipientId == uid`.
TransactionModel _tx({
  required double amount,
  String senderId = 'me',
  String recipientId = '',
  double tax = 0,
  String? category,
  DateTime? date,
  String name = 'x',
}) {
  final when = date ?? DateTime(2026, 3, 15);
  return TransactionModel(
    id: 'tx-${when.millisecondsSinceEpoch}-$amount-$senderId-$recipientId',
    senderId: senderId,
    recipientId: recipientId,
    recipientName: name,
    amount: amount,
    currency: 'INR',
    tax: tax,
    category: category,
    date: when,
    createdAt: when,
  );
}

/// A row between the user's own accounts: the user is BOTH the sender and
/// the recipient.
TransactionModel _selfTransfer({
  double amount = -5000,
  String? category,
  DateTime? date,
}) =>
    _tx(
      amount: amount,
      senderId: 'me',
      recipientId: 'me',
      category: category,
      date: date,
    );

/// The surfaces that report money IN or money OUT to the user.
///
/// Every one of them classifies a row with the shared resolver, so they can
/// never disagree about what counts as income and what counts as spending.
const _reportingSurfaces = <String, String>{
  'lib/Utils/home_math.dart': 'the Home card',
  'lib/Controllers/analytics_controller.dart': 'the Forecast screen',
  'lib/Screens/analytics.dart': 'the Analytics screen',
  'lib/Utils/tax_summary.dart': 'the tax summary behind the PDF export',
  'lib/Services/export_service.dart': 'the PDF export',
  'lib/Services/background_worker.dart': 'the daily-insight notification',
  'lib/Services/wealth_service.dart': 'the smart insights / asset targets',
  'lib/Controllers/challenges_controller.dart': 'the savings challenges',
  'lib/Screens/analytics_trends.dart': 'the Analytics trends screen',
  'lib/Screens/cateogaries_history.dart': 'the category history screen',
  'lib/Screens/transaction_history.dart': 'the transaction history tabs',
  'lib/Services/audit_service.dart': 'the Audit screen',
  'lib/Utils/insights_math.dart': 'the smart daily limit',
  'lib/Utils/spending_filter.dart': 'the daily-limit split',
  'lib/Screens/analysis.dart': 'the Analysis screen',
  'lib/Utils/wealth_math.dart': 'the expected-income planner',
};

void main() {
  group('resolveTransactionRole', () {
    test('a row the user sent is an expense', () {
      expect(
        resolveTransactionRole(_tx(amount: -100), 'me'),
        TransactionRole.expense,
      );
    });

    test('a row the user received is income', () {
      expect(
        resolveTransactionRole(
          _tx(amount: 500, senderId: '', recipientId: 'me'),
          'me',
        ),
        TransactionRole.income,
      );
    });

    test('a row between the user\'s own accounts is a self-transfer', () {
      // The user is BOTH the sender and the recipient: money moved between
      // their own accounts, so nothing was earned and nothing was spent.
      expect(
        resolveTransactionRole(
          _tx(amount: -5000, senderId: 'me', recipientId: 'me'),
          'me',
        ),
        TransactionRole.selfTransfer,
      );
    });

    test('a row belonging to someone else is none', () {
      expect(
        resolveTransactionRole(
          _tx(amount: -100, senderId: 'someone-else'),
          'me',
        ),
        TransactionRole.none,
      );
      expect(
        resolveTransactionRole(
          _tx(amount: 100, senderId: '', recipientId: 'someone-else'),
          'me',
        ),
        TransactionRole.none,
      );
    });

    test('the role does not depend on the amount sign', () {
      // The Audit screen detects rows stored with the wrong sign and offers
      // to fix them, so a mis-signed row still has to be classified by WHO
      // sent it, not by the sign. A mis-signed income is still income.
      expect(
        resolveTransactionRole(
          _tx(amount: -500, senderId: '', recipientId: 'me'),
          'me',
        ),
        TransactionRole.income,
      );
      expect(
        resolveTransactionRole(
          _tx(amount: 500, senderId: 'me', recipientId: ''),
          'me',
        ),
        TransactionRole.expense,
      );
    });

    test('the helpers agree with the resolver', () {
      final selfTransfer = _tx(amount: -5000, senderId: 'me', recipientId: 'me');
      final income =
          _tx(amount: 500, senderId: '', recipientId: 'me');
      final expense = _tx(amount: -100);

      expect(isIncomeForUser(selfTransfer, 'me'), isFalse);
      expect(isExpenseForUser(selfTransfer, 'me'), isFalse);
      expect(isIncomeForUser(income, 'me'), isTrue);
      expect(isExpenseForUser(income, 'me'), isFalse);
      expect(isIncomeForUser(expense, 'me'), isFalse);
      expect(isExpenseForUser(expense, 'me'), isTrue);
    });

    test('the id-only entry point agrees with the model entry point', () {
      // The background worker reads raw Firestore maps, not TransactionModels,
      // so it needs the id-only form. The two must never diverge.
      expect(
        resolveTransactionRoleByIds(
          senderId: 'me',
          recipientId: 'me',
          uid: 'me',
        ),
        resolveTransactionRole(_selfTransfer(), 'me'),
      );
      expect(
        resolveTransactionRoleByIds(senderId: 'me', recipientId: '', uid: 'me'),
        resolveTransactionRole(_tx(amount: -100), 'me'),
      );
      expect(
        resolveTransactionRoleByIds(senderId: '', recipientId: 'me', uid: 'me'),
        resolveTransactionRole(
          _tx(amount: 500, senderId: '', recipientId: 'me'),
          'me',
        ),
      );
    });

    test('an empty uid means "no signed-in user", not "the empty id"', () {
      // The model stores an absent id as '', so EVERY income row carries
      // `senderId == ''`. A caller without a session (`export_service.dart`
      // uses `currentUser?.uid ?? ''`) would otherwise have the salary
      // classified as the user's own spending.
      expect(
        resolveTransactionRoleByIds(
          senderId: '',
          recipientId: 'someone',
          uid: '',
        ),
        TransactionRole.none,
      );
      expect(
        resolveTransactionRoleByIds(
          senderId: '',
          recipientId: '',
          uid: '',
        ),
        TransactionRole.none,
      );
      expect(
        resolveTransactionRole(_tx(amount: 500, senderId: '', recipientId: 'x'), ''),
        TransactionRole.none,
      );
    });
  });

  group('the reports themselves exclude a self-transfer', () {
    // A self-transfer is only reachable through externally written data —
    // every write path in the app sets senderId/recipientId exclusively —
    // but the reports must still agree with each other when one shows up.

    test('the Audit screen does not flag a self-transfer as mis-signed', () {
      // The bug: `senderId == uid` matched first, so a self-transfer stored
      // with a negative amount was reported as "income with the wrong sign"
      // and the screen offered to "fix" it into a positive income — which
      // then read as a self-transfer with the wrong sign again.
      final errors = AuditService.detectSignErrors(
        [
          _selfTransfer(amount: -5000),
          _selfTransfer(amount: 5000),
        ],
        'me',
      );
      expect(errors, isEmpty);
    });

    test('a self-transfer is exempt from the zero-amount rule too', () {
      // A self-transfer has no sign convention of its own, so none of the
      // amount rules apply to it. The exemption must be a real early exit,
      // not a side effect of the income/expense branches.
      final errors = AuditService.detectSignErrors(
        [_selfTransfer(amount: 0)],
        'me',
      );
      expect(errors, isEmpty);
    });

    test('the Audit screen still flags a genuinely mis-signed row', () {
      final errors = AuditService.detectSignErrors(
        [
          _tx(amount: 500, senderId: 'me'), // expense stored positive
          _tx(amount: -500, senderId: '', recipientId: 'me'), // income negative
        ],
        'me',
      );
      expect(errors.length, 2);
    });

    test('the average monthly income ignores a self-transfer', () {
      final now = DateTime(2026, 3, 15);
      final average = WealthService.calculateAverageMonthlyIncome(
        [
          _tx(
            amount: 10000,
            senderId: '',
            recipientId: 'me',
            date: DateTime(2026, 3, 5),
          ),
          _selfTransfer(amount: 10000, date: DateTime(2026, 3, 6)),
        ],
        uid: 'me',
        now: now,
      );
      expect(average, 10000);
    });

    test('the daily-limit split ignores a self-transfer', () {
      final now = DateTime(2026, 3, 15);
      final split = splitMonthlyExpenses(
        [
          _tx(amount: -500, category: 'Food', date: DateTime(2026, 3, 5)),
          _selfTransfer(
            amount: -900,
            category: 'Food',
            date: DateTime(2026, 3, 6),
          ),
        ],
        uid: 'me',
        month: DateTime(2026, 3, 1),
        now: now,
      );
      final all = [
        ...split.discretionary,
        ...split.fixed,
        ...split.ignored,
      ];
      expect(all.length, 1);
      expect(all.single.amount, -500);
    });

    test('the expected-income planner ignores a self-transfer', () {
      final now = DateTime(2026, 3, 15);
      final buckets = incomeByMonth(
        [
          _tx(
            amount: 10000,
            senderId: '',
            recipientId: 'me',
            date: DateTime(2026, 3, 5),
          ),
          _selfTransfer(amount: 10000, date: DateTime(2026, 3, 6)),
        ],
        'me',
        now,
      );
      expect(buckets[202603], 10000);
    });

    test('the smart daily limit ignores a self-transfer', () {
      // The spend buckets live in `buildMonthInsights`. A self-transfer must
      // not consume the daily limit, and must not appear as a category spend.
      final now = DateTime(2026, 3, 15);
      final insights = buildMonthInsights(
        transactions: [
          _tx(amount: -500, category: 'Food', date: DateTime(2026, 3, 5)),
          _selfTransfer(
            amount: -900,
            category: 'Food',
            date: DateTime(2026, 3, 6),
          ),
        ],
        categories: const [],
        recurring: const [],
        uid: 'me',
        incomeMode: IncomeMode.autoBlend,
        manualIncome: 0,
        now: now,
      );
      final food = insights.categories
          .where((c) => c.key == 'food')
          .toList();
      expect(food.length, 1);
      expect(food.single.spentThisMonth, 500);
    });
  });

  group('every income/spend report uses the one resolver', () {
    // The rule "a self-transfer is neither income nor spending" had been
    // implemented in the Home card and the Forecast screen, but NOT in the
    // Analytics screen or the tax summary — which used two independent `if`s
    // and therefore counted a self-transfer as income AND as spending at the
    // same time.
    //
    // These source checks pin every classification site to the shared
    // resolver so the surfaces cannot drift apart again.
    const resolverCalls = [
      'resolveTransactionRole(',
      'resolveTransactionRoleByIds(',
      'isIncomeForUser(',
      'isExpenseForUser(',
    ];

    for (final entry in _reportingSurfaces.entries) {
      test('${entry.value} classifies with the shared resolver', () {
        final source = File(entry.key).readAsStringSync();
        expect(
          resolverCalls.any((call) => source.contains(call)),
          isTrue,
          reason: '${entry.key} must classify with the shared resolver, or it '
              'can drift away from the other income/spend reports.',
        );
      });
    }

    test('no income/spend report uses two independent sender/recipient ifs',
        () {
      // The bug's exact shape: `if (recipientId == uid) ...` and
      // `if (senderId == uid) ...` as two separate branches, so a row the
      // user is on both sides of lands in both totals.
      final pattern = RegExp(
        r'if \(tx\.recipientId == uid\)[^\n]*\n\s*if \(tx\.senderId == uid\)',
      );
      for (final entry in _reportingSurfaces.entries) {
        final source = File(entry.key).readAsStringSync();
        expect(
          pattern.hasMatch(source),
          isFalse,
          reason: '${entry.key} still counts a self-transfer as income AND as '
              'spending. Use resolveTransactionRole() instead.',
        );
      }
    });
  });

  group('no raw sender/recipient comparison sneaks back in', () {
    // The allow-list is the point: every remaining raw comparison is a
    // DELIBERATELY different question (the balance, the ledger, a row-level
    // display, a "rows involving me" filter) and is pinned here with its
    // reason. Adding a new raw comparison anywhere in `lib/` fails this test
    // until it is classified on purpose.
    const allowed = <String, List<String>>{
      'lib/Utils/home_math.dart': [
        // `selectRecentTransactions` — "the rows involving me", not an
        // income/spend classification.
        'tx.senderId == uid || tx.recipientId == uid',
      ],
      'lib/Components/tx_tile.dart': [
        // A comment describing the row-level `received` flag.
        'tx.recipientId == currentUser.uid',
      ],
      'lib/Components/recent_payment_list.dart': [
        // Row-level display: which way this single row went.
        'tx.recipientId == user.uid',
      ],
      'lib/Services/export_service.dart': [
        // Row-level display: the PDF's transaction table prints one row, not a
        // total, so it shows the sign of THAT row.
        'tx.senderId == uid',
      ],
      'lib/Services/wealth_service.dart': [
        // `calculateBankBalance` — a DIFFERENT question: does the row move
        // the combined balance? It counts a self-transfer ONCE, as an
        // outflow. Pinned by `test/wealth_service_test.dart`.
        'tx.senderId == owner || tx.recipientId == owner',
      ],
      'lib/Services/audit_service.dart': [
        // `buildLedger` — a DIFFERENT question: it mirrors the bank balance,
        // so it counts a self-transfer once, as a debit.
        'tx.senderId == uid',
        'tx.recipientId == uid',
      ],
      'lib/Controllers/transaction_controller.dart': [
        // The bank balance — the same "different question" as above.
        'tx.senderId == uid || tx.recipientId == uid',
      ],
      'lib/Screens/cateogary_history.dart': [
        // Row-level display.
        'tx.recipientId == user.uid',
      ],
      'lib/Screens/subscription_details.dart': [
        // A filter: the transactions a recurring payment may be linked to.
        't.senderId == uid',
      ],
      'lib/Screens/transaction_search.dart': [
        // Row-level display.
        'tx.recipientId ==',
      ],
      'lib/Screens/other_items_screen.dart': [
        // Row-level display.
        'tx.recipientId == user?.uid',
      ],
      'lib/Screens/transaction_details.dart': [
        // Row-level display.
        'tx.recipientId == user.uid',
      ],
      'lib/Screens/transaction_history.dart': [
        // The "All" tab filter — "the rows involving me".
        'tx.senderId == user.uid || tx.recipientId == user.uid',
        // Row-level display.
        'tx.recipientId == user.uid',
      ],
    };

    test('every raw sender/recipient comparison is on the allow-list', () {
      final pattern = RegExp(r'\.\s*(senderId|recipientId)\s*(==|!=)');
      final violations = <String>[];

      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));

      for (final file in files) {
        final relative = file.path.replaceAll('\\', '/');
        final perFile = allowed[relative] ?? const <String>[];
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (!pattern.hasMatch(line)) continue;
          final trimmed = line.trim();
          if (perFile.any((snippet) => trimmed.contains(snippet))) continue;
          violations.add('$relative:${i + 1}: $trimmed');
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'These raw sender/recipient comparisons classify a row '
            'without the shared resolver. A row the user is on BOTH sides of '
            '(a self-transfer) would be counted as income AND as spending '
            'again. Use resolveTransactionRole() / isIncomeForUser() / '
            'isExpenseForUser(), or add the line to the allow-list in '
            'test/transaction_role_test.dart with the reason it is a '
            'different question.\n${violations.join('\n')}',
      );
    });

    test('every allow-listed entry still exists (no stale exemptions)', () {
      // An exemption that no longer matches anything is a hole in the
      // contract: the next raw comparison could reuse the same snippet and
      // sail through.
      for (final entry in allowed.entries) {
        final source = File(entry.key).readAsStringSync();
        for (final snippet in entry.value) {
          expect(
            source.contains(snippet),
            isTrue,
            reason: '${entry.key} no longer contains "$snippet" — remove the '
                'stale exemption.',
          );
        }
      }
    });
  });
}
