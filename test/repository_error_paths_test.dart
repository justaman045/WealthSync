import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Repositories/transaction_repository.dart';

/// A stand-in for `FirebaseAuth.instance` with no signed-in user.
class _SignedOutAuth implements FirebaseAuth {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  User? get currentUser => null;
}

/// A stand-in for a signed-in `FirebaseAuth`.
class _SignedInAuth implements FirebaseAuth {
  _SignedInAuth(this.user);

  final User user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  User? get currentUser => user;
}

/// Minimal [User] stub — only identity is ever read here.
class _FakeUser implements User {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  String get uid => 'uid-1';

  @override
  String? get email => 'a@b.com';
}

/// A write that reaches the repository.
TransactionModel transaction({String id = 'tx-1'}) => TransactionModel(
      id: id,
      senderId: 'uid-1',
      recipientId: '',
      recipientName: 'Coffee',
      amount: -100,
      currency: 'INR',
      tax: 0,
      date: DateTime(2026, 1, 2),
    );

/// A repository write that FAILS must fail the caller's call.
///
/// The repository used to swallow nothing, but nothing pinned it: the earlier
/// version of this file asserted `expect(true, isTrue)`. A swallowed write
/// error is the worst possible outcome for a finance app — the screen shows
/// "saved" for a transaction that was never stored, and the user believes
/// their balance is wrong when it is their DATA that is missing.
void main() {
  tearDown(TransactionRepository.resetForTest);

  group('Repository error paths', () {
    test('a write while signed out fails loudly', () async {
      TransactionRepository.authOverride = _SignedOutAuth();
      final repository = TransactionRepository();

      await expectLater(
        repository.addTransaction(transaction()),
        throwsA(
          predicate(
            (e) => e.toString().contains('User not logged in'),
            'a signed-out write must say why it failed',
          ),
        ),
      );
    });

    test('a Firestore failure reaches the caller instead of being swallowed',
        () async {
      // There is no Firebase app in a unit test, so the write fails the way a
      // permission-denied or an offline device would.
      TransactionRepository.authOverride = _SignedInAuth(_FakeUser());
      final repository = TransactionRepository();

      await expectLater(
        repository.addTransaction(transaction()),
        throwsA(anything),
      );
    });

    test('a delete that fails reaches the caller too', () async {
      TransactionRepository.authOverride = _SignedInAuth(_FakeUser());
      final repository = TransactionRepository();

      await expectLater(
        repository.deleteTransaction('tx-1'),
        throwsA(anything),
      );
    });

    test('an update without an id is rejected before it is sent', () async {
      // The check runs before the network call, so a malformed write never
      // reaches Firestore — and the caller still learns about it.
      TransactionRepository.authOverride = _SignedInAuth(_FakeUser());
      final repository = TransactionRepository();

      await expectLater(
        repository.updateTransaction(transaction(id: '')),
        throwsA(
          predicate(
            (e) => e.toString().contains('Transaction ID is empty'),
            'the empty id must be named in the error',
          ),
        ),
      );
    });
  });
}
