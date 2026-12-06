import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Utils/transaction_identity.dart';

/// Restoring the on-device mirror into a *rebuilt* account means the uid
/// changed: the mirror was taken under `old-uid`, the account signed in now is
/// `new-uid`. The owner-identity fields have to move with it, or the restored
/// rows are invisible to the uid-filtered queries the app actually uses —
/// and, worse, the Firestore rules reject the write outright (the row's
/// `senderId` is not the signed-in uid), so the transaction is silently lost.
///
/// The device mirror carries no record of the uid it was taken under, so the
/// owner can only be recognised by the shape of the row. These pin both
/// directions: a single-party row must move, a real counterparty must not.
void main() {
  Map<String, dynamic> remap(
    Map<String, dynamic> data, {
    String currentUid = 'new-uid',
    String currentEmail = 'new@example.com',
  }) => remapTransactionIdentity(
        data,
        currentEmail: currentEmail,
        currentUid: currentUid,
      );

  group('the owner moves to the restoring account', () {
    test('a single-party expense gains the new senderId', () {
      final out = remap({
        'amount': -450.0,
        'senderId': 'old-uid',
        'recipientId': '',
        'note': 'coffee',
      });
      expect(out['amount'], -450.0);
      expect(out['senderId'], 'new-uid');
      expect(out['recipientId'], '');
      expect(out['note'], 'coffee');
    });

    test('a single-party income gains the new recipientId', () {
      final out = remap({
        'amount': 2500,
        'senderId': '',
        'recipientId': 'old-uid',
      });
      expect(out['senderId'], '');
      expect(out['recipientId'], 'new-uid');
    });

    test('a uid field is the owner by definition and always tracks the login',
        () {
      final out = remap({'uid': 'someone-else'});
      expect(out['uid'], 'new-uid');
    });

    test('with no auth session the email stands in for the uid', () {
      final out = remap(
        {'senderId': 'old-uid'},
        currentUid: '',
        currentEmail: 'new@example.com',
      );
      expect(out['senderId'], 'new@example.com');
    });

    test('with no session and no email nothing is guessed', () {
      final out = remap(
        {'senderId': 'old-uid'},
        currentUid: '',
        currentEmail: '',
      );
      expect(out['senderId'], 'old-uid');
    });
  });

  group('the External sentinel is not a counterparty', () {
    // The SMS importer and the recurring auto-pay write an expense whose
    // counterparty is the 'External' sentinel — a merchant outside the app,
    // not an account. Such a row belongs to the account that produced it.
    //
    // Before the fix the heuristic read 'External' as "somebody else", left
    // the OLD uid on `senderId`, the rules rejected the write and the
    // transaction was silently lost on restore.
    test('an SMS-imported expense moves to the restoring account', () {
      final out = remap({
        'amount': -499.0,
        'senderId': 'old-uid',
        'recipientId': kExternalCounterparty,
        'smsDedupeKey': 'abc',
      });
      expect(out['senderId'], 'new-uid');
      expect(out['recipientId'], kExternalCounterparty);
    });

    test('a recurring auto-payment moves to the restoring account', () {
      final out = remap({
        'amount': -499.0,
        'senderId': 'old-uid',
        'recipientId': kExternalCounterparty,
        'recurringPaymentId': 'recurring-1',
      });
      expect(out['senderId'], 'new-uid');
      expect(out['recipientId'], kExternalCounterparty);
    });

    test('an SMS-imported income moves to the restoring account', () {
      final out = remap({
        'amount': 2500.0,
        'senderId': kExternalCounterparty,
        'recipientId': 'old-uid',
      });
      expect(out['senderId'], kExternalCounterparty);
      expect(out['recipientId'], 'new-uid');
    });
  });

  group('a real counterparty is never rewritten', () {
    // A row that names somebody else cannot be attributed to the owner from
    // its shape alone — the owner could be either side — so it is left
    // exactly as it was. Such a row is not writable by the Firestore rules
    // either (a transaction's counterparty is either empty or the 'External'
    // sentinel), so rewriting it could only ever credit the wrong person.
    test('a row with a counterparty keeps both sides untouched', () {
      final out = remap({
        'amount': -300.0,
        'senderId': 'old-uid',
        'recipientId': 'friend-uid',
      });
      expect(out['senderId'], 'old-uid');
      expect(out['recipientId'], 'friend-uid');
    });

    test('a row received from somebody else keeps both sides untouched', () {
      final out = remap({
        'amount': 120.0,
        'senderId': 'friend-uid',
        'recipientId': 'old-uid',
      });
      expect(out['senderId'], 'friend-uid');
      expect(out['recipientId'], 'old-uid');
    });

    test('a row that names the current account keeps pointing at it', () {
      final out = remap({
        'amount': -10.0,
        'senderId': 'new-uid',
        'recipientId': '',
      });
      expect(out['senderId'], 'new-uid');
    });
  });
}
