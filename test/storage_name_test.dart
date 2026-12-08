import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Utils/storage_name.dart';

/// The on-device backups are named after the account that owns them. The
/// readable part of that name is a lossy sanitisation of the email address,
/// and two different addresses can sanitise to the same string:
///
///     a.b@c.com   ->  a_b_c_com
///     a_b@c.com   ->  a_b_c_com
///
/// Two accounts on one device therefore shared a single backup file: one
/// account's mirror overwrote the other's, and a restore could copy another
/// account's transactions into the signed-in account.
void main() {
  group('the storage name is unique per account', () {
    test('addresses that sanitise to the same string get different names', () {
      final dotted = uniqueStorageName('a_b_c_com', 'a.b@c.com');
      final underscored = uniqueStorageName('a_b_c_com', 'a_b@c.com');

      expect(
        dotted,
        isNot(underscored),
        reason:
            'two accounts shared one backup file — one account\'s mirror '
            'overwrote the other\'s and a restore could copy another '
            'account\'s transactions into the signed-in account',
      );
    });

    test('the digest is taken from the FULL address, not the readable one', () {
      // Hashing the sanitised form would reproduce exactly the collision
      // this exists to remove.
      expect(
        storageNameDigest('a.b@c.com'),
        isNot(storageNameDigest('a_b@c.com')),
      );
      expect(storageNameDigest('a.b@c.com'), storageNameDigest('a.b@c.com'));
    });

    test('the same account always gets the same name', () {
      expect(
        uniqueStorageName('a_b_c_com', 'a.b@c.com'),
        uniqueStorageName('a_b_c_com', 'a.b@c.com'),
      );
    });

    test('the digest is lowercase hex of a fixed length', () {
      final digest = storageNameDigest('someone@example.com');
      expect(digest, hasLength(12));
      expect(digest, matches(RegExp(r'^[0-9a-f]{12}$')));
    });

    test('the name carries the readable part and the digest', () {
      final name = uniqueStorageName('a_b_c_com', 'a.b@c.com');
      expect(name, 'a_b_c_com$kStorageNameSeparator${storageNameDigest('a.b@c.com')}');
    });
  });

  group('the separator keeps the prefix comparisons safe', () {
    // The safety-copy listing matches on a PREFIX, so one account's prefix
    // must never be a prefix of another account's files.
    test('the separator is outside the readable alphabet', () {
      expect(kStorageNameSeparator, isNot(contains(RegExp(r'[A-Za-z0-9_]'))));
    });

    test('no account prefix is a prefix of another account\'s files', () {
      final one = uniqueStorageName('a_b_c_com', 'a.b@c.com');
      final two = uniqueStorageName('a_b_c_d_com', 'a_b@c_d.com');

      expect(two.startsWith(one), isFalse);
      expect(one.startsWith(two), isFalse);
    });
  });
}
