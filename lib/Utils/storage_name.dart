import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The separator between a storage name's readable part and its digest.
///
/// `~` is used because the readable part is built from `[A-Za-z0-9_]` only —
/// it can never contain a `~`. That matters for the *prefix* comparisons the
/// backup services do (the safety-copy listing matches on a prefix): with a
/// separator outside the readable alphabet, one account's prefix can never
/// be a prefix of another account's name, so two accounts can never pick up
/// each other's files.
const String kStorageNameSeparator = '~';

/// A short, stable digest of [email], used to make a storage name unique.
///
/// The readable part of a storage name is a lossy sanitisation of the email
/// (every character outside `[A-Za-z0-9]` becomes `_`), and that sanitisation
/// is NOT injective: `a.b@c.com` and `a_b@c.com` both became `a_b_c_com`. Two
/// accounts on one device therefore shared a single backup file — one
/// account's mirror overwrote the other's, and a restore could copy another
/// account's transactions into the signed-in account.
///
/// Appending a digest of the *full* address makes the name unique per
/// account. The digest is lowercase hex, so it never contains the separator
/// and never breaks a prefix comparison.
String storageNameDigest(String email) =>
    sha256.convert(utf8.encode(email)).toString().substring(0, 12);

/// The collision-free storage name for [email]: [readable] (the sanitised
/// address) plus the digest of the FULL address.
///
/// The digest is taken from [email], not from [readable] — hashing the
/// sanitised form would reproduce exactly the collision this exists to
/// remove.
String uniqueStorageName(String readable, String email) =>
    '$readable$kStorageNameSeparator${storageNameDigest(email)}';
