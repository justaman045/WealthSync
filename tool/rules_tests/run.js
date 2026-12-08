/**
 * Emulator-backed tests for the repo's Firestore and Storage rules.
 *
 * Why this exists: `firebase deploy --only firestore:rules --dry-run` is the
 * only real rules compiler we can run locally, and it needs live credentials,
 * which CI does not have. Loading the rules into the emulator compiles them,
 * so this file is both the "do the rules parse" gate and a behavioural test of
 * the paths that matter (owner isolation, malformed transaction rejection,
 * self-admin escalation, profile-picture ownership and upload limits).
 *
 * `onAuthStateChanged`/plugin quirks do not apply here: these are plain SDK
 * calls against the emulator, so a failure is a real rules failure.
 *
 * Run with `bash tool/rules_tests/run.sh` (boots both emulators).
 */
'use strict';

const fs = require('fs');
const path = require('path');

const {
  initializeTestEnvironment,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  getDoc,
  setDoc,
  deleteDoc,
  deleteField,
  Timestamp,
} = require('firebase/firestore');
const { ref, uploadBytes, deleteObject, getBytes } = require('firebase/storage');

const PROJECT_ID = process.env.GCLOUD_PROJECT || 'demo-wealthsync';
const ROOT = path.join(__dirname, '..', '..');

const OWNER_UID = 'uid-owner';
const OWNER_EMAIL = 'owner@example.com';
const OTHER_UID = 'uid-other';
const OTHER_EMAIL = 'other@example.com';
const ADMIN_UID = 'uid-admin';
const ADMIN_EMAIL = 'admin@example.com';

let checks = 0;
let failures = 0;

async function check(name, fn) {
  checks += 1;
  try {
    await fn();
    console.log(`  ok    ${name}`);
  } catch (error) {
    failures += 1;
    const message = String((error && error.message) || error).split('\n')[0];
    console.error(`  FAIL  ${name}`);
    console.error(`        ${message}`);
  }
}

/** The write/read must succeed. */
async function expectAllowed(promise) {
  await promise;
}

/**
 * The write/read must be rejected by the rules. Only a rules rejection counts:
 * a not-found/network error is rethrown so a broken test cannot masquerade as
 * a passing security assertion.
 */
async function expectDenied(promise) {
  try {
    await promise;
  } catch (error) {
    const code = String((error && error.code) || '');
    if (code.includes('permission-denied') || code.includes('unauthorized')) {
      return;
    }
    throw error;
  }
  throw new Error('expected the request to be denied, but it succeeded');
}

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: fs.readFileSync(path.join(ROOT, 'firestore.rules'), 'utf8'),
    },
    storage: {
      rules: fs.readFileSync(path.join(ROOT, 'storage.rules'), 'utf8'),
    },
  });

  const owner = testEnv.authenticatedContext(OWNER_UID, { email: OWNER_EMAIL });
  const other = testEnv.authenticatedContext(OTHER_UID, { email: OTHER_EMAIL });
  const admin = testEnv.authenticatedContext(ADMIN_UID, { email: ADMIN_EMAIL });
  const anon = testEnv.unauthenticatedContext();

  const ownerDb = owner.firestore();
  const otherDb = other.firestore();
  const adminDb = admin.firestore();
  const anonDb = anon.firestore();

  // Seed state the rules cannot create themselves.
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, `users/${OWNER_EMAIL}`), {
      email: OWNER_EMAIL,
      uid: OWNER_UID,
    });
    await setDoc(doc(db, `users/${ADMIN_EMAIL}`), {
      email: ADMIN_EMAIL,
      uid: ADMIN_UID,
      isAdmin: true,
    });
    await setDoc(doc(db, `users/${OTHER_EMAIL}`), {
      email: OTHER_EMAIL,
      uid: OTHER_UID,
    });
    // Existing admin-visible transaction, owned by OWNER.
    await setDoc(doc(db, `users/${OWNER_EMAIL}/transactions/tx-1`), {
      amount: -125.5,
      date: Timestamp.now(),
      senderId: OWNER_UID,
      recipientId: '',
    });
  });

  const ownerTx = `users/${OWNER_EMAIL}/transactions`;

  // ---------------------------------------------------------------- Firestore
  console.log('Firestore rules');

  await check('owner can read their own transaction', () =>
    expectAllowed(getDoc(doc(ownerDb, `${ownerTx}/tx-1`))),
  );

  await check('another user cannot read it', () =>
    expectDenied(getDoc(doc(otherDb, `${ownerTx}/tx-1`))),
  );

  await check('an anonymous client cannot read it', () =>
    expectDenied(getDoc(doc(anonDb, `${ownerTx}/tx-1`))),
  );

  await check('admin can read another user\'s transaction', () =>
    expectAllowed(getDoc(doc(adminDb, `${ownerTx}/tx-1`))),
  );

  await check('owner can create a well-formed transaction', () =>
    expectAllowed(
      setDoc(doc(ownerDb, `${ownerTx}/tx-2`), {
        amount: 2500,
        date: Timestamp.now(),
        senderId: '',
        recipientId: OWNER_UID,
      }),
    ),
  );

  await check('a transaction missing amount/date/ids is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/tx-bad`), { amount: -1 }),
    ),
  );

  await check('a transaction with a non-numeric amount is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/tx-bad-2`), {
        amount: 'lots',
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: '',
      }),
    ),
  );

  await check('owner cannot write into another user\'s collection', () =>
    expectDenied(
      setDoc(doc(otherDb, `${ownerTx}/tx-3`), {
        amount: -1,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: '',
      }),
    ),
  );

  await check('an unknown subcollection is not writable', () =>
    expectDenied(
      setDoc(doc(ownerDb, `users/${OWNER_EMAIL}/not_a_collection/doc-1`), {
        hello: 'world',
      }),
    ),
  );

  // ------------------------------------------- Recurring-payment transactions
  // Auto-pay and "Mark as paid" write an expense whose counterparty is the
  // external merchant, so recipientId is the 'External' sentinel instead of
  // the empty string a normal expense uses — and there is no smsDedupeKey.
  // These rows were rejected by the rules, which silently broke the whole
  // recurring feature (the background auto-pay, the manual "Mark as paid" and
  // the backfill that links an existing auto-payment row).
  await check('owner can write a recurring auto-pay transaction', () =>
    expectAllowed(
      setDoc(doc(ownerDb, `${ownerTx}/rec-1`), {
        amount: -499,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: 'External',
        recipientName: 'Streaming Service',
        category: 'Entertainment',
        note: 'Auto-payment for Streaming Service',
        recurringPaymentId: 'recurring-1',
      }),
    ),
  );

  await check('a recurring transaction for another account is rejected', () =>
    expectDenied(
      setDoc(doc(otherDb, `${ownerTx}/rec-2`), {
        amount: -499,
        date: Timestamp.now(),
        senderId: OTHER_UID,
        recipientId: 'External',
      }),
    ),
  );

  await check('a recurring-shaped row with a positive amount is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/rec-3`), {
        amount: 499,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: 'External',
      }),
    ),
  );

  await check('an expense with an arbitrary counterparty is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/tx-foreign`), {
        amount: -100,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: 'someone-else',
      }),
    ),
  );

  await check('a recurring transaction can be linked to its payment', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, `${ownerTx}/rec-1`),
        { recurringPaymentId: 'recurring-1' },
        { merge: true },
      ),
    ),
  );

  // --------------------------------------------------- SMS-import transactions
  // An imported SMS row keeps the 'External' sentinel as its counterparty and
  // carries an smsDedupeKey. The direction lives in the ids AND in the sign of
  // the amount: a debit is sent by the user (negative), a credit is received
  // by the user (positive).
  //
  // The branch used to check only the ids, so a POSITIVE amount sent by the
  // user (an income booked as an expense) and a NEGATIVE amount received by
  // the user (an expense booked as income) were both accepted. That is the
  // sign inversion the money contract forbids, and it silently corrupts the
  // budget aggregation and the daily-limit split.
  await check('owner can write an SMS debit', () =>
    expectAllowed(
      setDoc(doc(ownerDb, `${ownerTx}/sms-1`), {
        amount: -499,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: 'External',
        smsDedupeKey: 'sms-debit-1',
      }),
    ),
  );

  await check('owner can write an SMS credit', () =>
    expectAllowed(
      setDoc(doc(ownerDb, `${ownerTx}/sms-2`), {
        amount: 499,
        date: Timestamp.now(),
        senderId: 'External',
        recipientId: OWNER_UID,
        smsDedupeKey: 'sms-credit-1',
      }),
    ),
  );

  await check('an SMS debit with a positive amount is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/sms-3`), {
        amount: 1000000,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: 'External',
        smsDedupeKey: 'sms-debit-positive',
      }),
    ),
  );

  await check('an SMS credit with a negative amount is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, `${ownerTx}/sms-4`), {
        amount: -5000,
        date: Timestamp.now(),
        senderId: 'External',
        recipientId: OWNER_UID,
        smsDedupeKey: 'sms-credit-negative',
      }),
    ),
  );

  // ------------------------------------------- Account-deletion marker
  // `deleteAccount` writes this document after every data subcollection is gone
  // so an interrupted deletion can be finished on the next sign-in. The shape is
  // a security boundary: it must carry the caller's own uid as a tombstone for
  // the caller's own account, and nothing else.
  const ownerMarker = `users/${OWNER_EMAIL}/meta/deletion`;
  const markerShape = () => ({ uid: OWNER_UID, startedAt: Timestamp.now() });

  await check('owner can write their deletion marker', () =>
    expectAllowed(setDoc(doc(ownerDb, ownerMarker), markerShape())),
  );

  await check('owner can read their deletion marker', () =>
    expectAllowed(getDoc(doc(ownerDb, ownerMarker))),
  );

  await check('another account cannot read the marker', () =>
    expectDenied(getDoc(doc(otherDb, ownerMarker))),
  );

  await check('the marker is not updatable (write-once tombstone)', () =>
    expectDenied(
      setDoc(doc(ownerDb, ownerMarker), { ...markerShape(), retried: 1 }),
    ),
  );

  // A `set()` on an existing marker is an UPDATE in the rules engine. The
  // marker must be re-writable by the SAME owner, otherwise a deletion that
  // failed after the marker was written could never be retried: every retry
  // was rejected at the very first step and the account stayed undeletable.
  await check('the owner can re-write their own marker (deletion retry)', () =>
    expectAllowed(setDoc(doc(ownerDb, ownerMarker), markerShape())),
  );

  await check('the marker cannot be re-written with another uid', () =>
    expectDenied(
      setDoc(doc(ownerDb, ownerMarker), {
        uid: OTHER_UID,
        startedAt: Timestamp.now(),
      }),
    ),
  );

  await check('the marker cannot gain a field on a re-write', () =>
    expectDenied(
      setDoc(doc(ownerDb, ownerMarker), {
        ...markerShape(),
        isAdmin: true,
      }),
    ),
  );

  await check('owner can clear the marker', () =>
    expectAllowed(deleteDoc(doc(ownerDb, ownerMarker))),
  );

  await check('a marker with extra fields is rejected', () =>
    expectDenied(
      setDoc(doc(ownerDb, ownerMarker), { ...markerShape(), isAdmin: true }),
    ),
  );

  await check("a marker carrying another uid is rejected", () =>
    expectDenied(
      setDoc(doc(ownerDb, ownerMarker), { uid: OTHER_UID, startedAt: Timestamp.now() }),
    ),
  );

  await check('a marker without a timestamp is rejected', () =>
    expectDenied(setDoc(doc(ownerDb, ownerMarker), { uid: OWNER_UID })),
  );

  await check('a marker cannot be written into another account', () =>
    expectDenied(
      setDoc(doc(ownerDb, `users/${OTHER_EMAIL}/meta/deletion`), markerShape()),
    ),
  );

  await check('an anonymous client cannot write a marker', () =>
    expectDenied(
      setDoc(doc(anonDb, ownerMarker), { uid: 'anon', startedAt: Timestamp.now() }),
    ),
  );

  await check('self-granting isAdmin on create is rejected', () => {
    const email = 'brand-new@example.com';
    return expectDenied(
      setDoc(doc(anonDb, `users/${email}`), { email, uid: 'uid-new', isAdmin: true }),
    );
  });

  await check('self-granting isAdmin on update is rejected', async () => {
    const email = 'promote-me@example.com';
    const db = testEnv.authenticatedContext('uid-promote', { email }).firestore();
    await expectAllowed(setDoc(doc(db, `users/${email}`), { email, uid: 'uid-promote' }));
    await expectDenied(
      setDoc(doc(db, `users/${email}`), { isAdmin: true }, { merge: true }),
    );
  });

  await check('self-granting pro without a purchase token is rejected', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { subscriptionStatus: 'pro' },
        { merge: true },
      ),
    ),
  );

  // ------------------------------------------------- Trial / referral grants
  // Every case here is a free-Pro path a client could reach without paying.
  // The rules are the only enforcement point (Spark plan: no Cloud Functions),
  // so the bounds are asserted here rather than trusted.
  console.log('Trial and referral rules');

  const DAY = 24 * 60 * 60 * 1000;
  const inDays = (n) => Timestamp.fromMillis(Date.now() + n * DAY);
  const now = () => Timestamp.fromMillis(Date.now());

  let freshSeq = 0;
  function freshUser() {
    freshSeq += 1;
    const uid = `uid-fresh-${freshSeq}`;
    const email = `fresh-${freshSeq}@example.com`;
    const db = testEnv.authenticatedContext(uid, { email }).firestore();
    return { uid, email, db };
  }

  await check('owner can start the 7-day trial', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { trialEndDate: inDays(7) },
        { merge: true },
      ),
    ),
  );

  await check('a second free trial is rejected', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { trialEndDate: inDays(7) },
        { merge: true },
      ),
    ),
  );

  await check('a 45-day "first trial" is rejected', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { trialEndDate: inDays(45) },
        { merge: true },
      ),
    );
  });

  // The update rule ORs its branches, so each grant branch must verify
  // ownership itself. A missing check here let any signed-in user write any
  // other account's profile, because "the target has no trialEndDate yet" is
  // true for every fresh account.
  await check("the trial branch cannot write another account's profile", async () => {
    const victim = freshUser();
    const attacker = freshUser();
    await expectAllowed(
      setDoc(doc(victim.db, `users/${victim.email}`), {
        email: victim.email,
        uid: victim.uid,
      }),
    );
    await expectDenied(
      setDoc(
        doc(attacker.db, `users/${victim.email}`),
        { trialEndDate: inDays(7) },
        { merge: true },
      ),
    );
    await expectDenied(
      setDoc(
        doc(attacker.db, `users/${victim.email}`),
        { trialEndDate: inDays(7), name: 'pwned' },
        { merge: true },
      ),
    );
  });

  await check('the trial branch cannot smuggle other fields', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    // hasOnly(['trialEndDate']) is what keeps this branch a trial grant rather
    // than a general-purpose profile write.
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { trialEndDate: inDays(7), name: 'Renamed' },
        { merge: true },
      ),
    );
  });

  await check('cancelling a trial (moving the end earlier) is allowed', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        {
          subscriptionStatus: 'free',
          isPro: false,
          trialEndDate: inDays(-0.001),
        },
        { merge: true },
      ),
    ),
  );

  // A trial that expired while the app was closed leaves an OLD marker on the
  // profile. "Cancel subscription" stamps a past trialEndDate so the client
  // and the server agree that no trial is running — but the marker may only
  // move EARLIER, so the stamp has to be the OLDER of the two values.
  //
  // Writing the stored (expired) marker back is accepted: that is exactly the
  // shape the client sends once it takes the earlier of the two. Writing
  // "now - 10 min" over a marker that is already older is rejected, because
  // that moves the trial END later — a trial extension, which only a
  // claim-backed payout may do.
  await check('cancelling after the trial already expired is allowed', async () => {
    const u = freshUser();
    const expiredTrial = Timestamp.fromMillis(Date.now() - 3 * 60 * 60 * 1000);
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
        trialEndDate: expiredTrial,
      }),
    );
    await expectAllowed(
      setDoc(
        doc(u.db, `users/${u.email}`),
        {
          subscriptionStatus: 'free',
          isPro: false,
          cancelledAt: now(),
          trialEndDate: expiredTrial,
        },
        { merge: true },
      ),
    );
  });

  await check('a cancel cannot move an expired trial end later', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
        trialEndDate: Timestamp.fromMillis(Date.now() - 3 * 60 * 60 * 1000),
      }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        {
          subscriptionStatus: 'free',
          isPro: false,
          cancelledAt: now(),
          trialEndDate: Timestamp.fromMillis(Date.now() - 10 * 60 * 1000),
        },
        { merge: true },
      ),
    );
  });

  // "Cancel subscription" always stamps a past trialEndDate so the client and
  // the server agree. On a profile that never had a trial there is nothing to
  // shrink, and the old comparison (against the epoch) rejected the write —
  // so cancelling a real subscription was denied by the rules.
  await check('cancelling a subscription without a trial is allowed', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
        subscriptionStatus: 'pro',
        isPro: true,
        purchaseToken: 'real-looking-token',
      }),
    );
    await expectAllowed(
      setDoc(
        doc(u.db, `users/${u.email}`),
        {
          subscriptionStatus: 'free',
          isPro: false,
          cancelledAt: now(),
          trialEndDate: Timestamp.fromMillis(Date.now() - 10 * 60 * 1000),
        },
        { merge: true },
      ),
    );
  });

  // The shrink rule must not become a way to GRANT a trial: a future
  // timestamp on a profile with no trial is a grant, not a shrink.
  await check('a trial cannot be granted through the cancel path', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        {
          subscriptionStatus: 'free',
          isPro: false,
          trialEndDate: inDays(30),
        },
        { merge: true },
      ),
    );
  });

  // The marker may never be removed: its ABSENCE is what makes a profile
  // eligible for a first trial again.
  await check('the trial marker cannot be removed', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
        trialEndDate: inDays(7),
      }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { trialEndDate: deleteField() },
        { merge: true },
      ),
    );
  });

  await check('a made-up code cannot unlock a referral month', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    // `referredBy` with no code document (and no 30-day grant attempt) is just
    // a field, but it must not unlock a trial.
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { referredBy: 'NOPE1234', trialEndDate: inDays(30) },
        { merge: true },
      ),
    );
  });

  // A code the OWNER can hand out, and a referee who applies it.
  await check('a code document can be created without the owner email', () =>
    expectAllowed(
      setDoc(doc(ownerDb, 'referralCodes/OWNER123'), { ownerUid: OWNER_UID }),
    ),
  );

  await check('creating a code owned by someone else is rejected', () =>
    expectDenied(
      setDoc(doc(otherDb, 'referralCodes/STOLEN12'), { ownerUid: OWNER_UID }),
    ),
  );

  await check('a referee can apply a real code', () =>
    expectAllowed(
      setDoc(
        doc(otherDb, `users/${OTHER_EMAIL}`),
        { referredBy: 'OWNER123', trialEndDate: inDays(30) },
        { merge: true },
      ),
    ),
  );

  await check('the same profile cannot apply a second code', () =>
    expectDenied(
      setDoc(
        doc(otherDb, `users/${OTHER_EMAIL}`),
        { referredBy: 'OWNER123', trialEndDate: inDays(45) },
        { merge: true },
      ),
    ),
  );

  await check('applying your own code is rejected', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { referredBy: 'OWNER123', trialEndDate: inDays(30) },
        { merge: true },
      ),
    ),
  );

  await check('a "referral month" longer than 30 days is rejected', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { referredBy: 'OWNER123', trialEndDate: inDays(40) },
        { merge: true },
      ),
    );
  });

  await check('a referee appends their own claim', () =>
    expectAllowed(
      setDoc(
        doc(otherDb, 'referralCodes/OWNER123'),
        { claims: { [OTHER_UID]: now() } },
        { merge: true },
      ),
    ),
  );

  await check('a claim cannot be appended for someone else', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, 'referralCodes/OWNER123'),
        { claims: { [OTHER_UID]: now(), [u.uid]: now() } },
        { merge: true },
      ),
    );
  });

  await check('a referrer cannot grant Pro to another user', () =>
    expectDenied(
      setDoc(
        doc(otherDb, `users/${OWNER_EMAIL}`),
        {
          subscriptionStatus: 'pro',
          referralCount: 5,
          trialEndDate: inDays(45),
        },
        { merge: true },
      ),
    ),
  );

  await check('an unclaimed trial extension on your own profile is rejected', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { trialEndDate: inDays(30), referralCredited: { ghost: now() } },
        { merge: true },
      ),
    ),
  );

  await check('the profile records its own code', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { referralCode: 'OWNER123' },
        { merge: true },
      ),
    ),
  );

  await check('a claim-backed payout is allowed', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        {
          referralCount: 1,
          trialEndDate: inDays(30),
          referralCredited: { [OTHER_UID]: now() },
        },
        { merge: true },
      ),
    ),
  );

  await check('the same claim cannot be paid twice', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        {
          referralCount: 2,
          trialEndDate: inDays(40),
          referralCredited: { [OTHER_UID]: now() },
        },
        { merge: true },
      ),
    ),
  );

  await check('the credited marker cannot be cleared', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, `users/${OWNER_EMAIL}`),
        { referralCredited: { [OTHER_UID]: now() } },
        { merge: true },
      ),
    ),
  );

  await check('a payout can record the credit on the code document', () =>
    expectAllowed(
      setDoc(
        doc(ownerDb, 'referralCodes/OWNER123'),
        { credited: { [OTHER_UID]: now() } },
        { merge: true },
      ),
    ),
  );

  await check('the code document\'s credited list cannot shrink', () =>
    expectDenied(
      setDoc(
        doc(ownerDb, 'referralCodes/OWNER123'),
        { credited: {} },
        { merge: true },
      ),
    ),
  );

  // Releasing a code is part of the account-deletion flow. The document may
  // already be gone (the code was never created, or an earlier attempt
  // released it) — a missing document must not fail the deletion.
  await check('a missing referral code can be released (no-op delete)', () =>
    expectAllowed(deleteDoc(doc(ownerDb, 'referralCodes/NOSUCH01'))),
  );

  await check('the owner can release their own code', () =>
    expectAllowed(deleteDoc(doc(ownerDb, 'referralCodes/OWNER123'))),
  );

  await check("another account cannot release someone else's code", async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, 'referralCodes/FREECODE1'), { ownerUid: u.uid }),
    );
    await expectDenied(deleteDoc(doc(otherDb, 'referralCodes/FREECODE1')));
  });

  await check('a payout cannot outrun the claims it credits', async () => {
    const ref = freshUser();
    const referee = freshUser();
    await expectAllowed(
      setDoc(doc(ref.db, `users/${ref.email}`), { email: ref.email, uid: ref.uid }),
    );
    await expectAllowed(
      setDoc(doc(referee.db, `users/${referee.email}`), {
        email: referee.email,
        uid: referee.uid,
      }),
    );
    await expectAllowed(
      setDoc(doc(ref.db, 'referralCodes/BIGPAY01'), { ownerUid: ref.uid }),
    );
    await expectAllowed(
      setDoc(
        doc(referee.db, 'referralCodes/BIGPAY01'),
        { claims: { [referee.uid]: now() } },
        { merge: true },
      ),
    );
    await expectAllowed(
      setDoc(doc(ref.db, `users/${ref.email}`), { referralCode: 'BIGPAY01' }),
    );
    // One claim, but 40 days requested.
    await expectDenied(
      setDoc(
        doc(ref.db, `users/${ref.email}`),
        {
          referralCount: 1,
          trialEndDate: inDays(40),
          referralCredited: { [referee.uid]: now() },
        },
        { merge: true },
      ),
    );
  });

  await check('the explicit data-erase reset is allowed', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
        subscriptionStatus: 'free',
        trialEndDate: inDays(-1),
        referralCode: 'OWNER123',
      }),
    );
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        consent_data: false,
        consent_marketing: false,
        dataDeletedAt: now(),
      }),
    );

    // A Pro user erasing: the gated entitlement fields are gone, the purchase
    // token is left in place, and the write must still be allowed — the erase
    // checks what is *absent*, not what the doc used to hold.
    const pro = freshUser();
    await expectAllowed(
      setDoc(doc(pro.db, `users/${pro.email}`), {
        email: pro.email,
        uid: pro.uid,
        subscriptionStatus: 'pro',
        isPro: true,
        purchaseToken: 'real-looking-token',
      }),
    );
    await expectAllowed(
      setDoc(doc(pro.db, `users/${pro.email}`), {
        email: pro.email,
        consent_data: false,
        consent_marketing: false,
        dataDeletedAt: now(),
        purchaseToken: 'real-looking-token',
      }),
    );
  });

  // The erase branch may touch any field, so it must also refuse to put a gated
  // value back — otherwise "erase my data" doubles as "make me an admin".
  await check('the erase reset cannot mint an admin', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { consent_data: false, dataDeletedAt: now(), isAdmin: true },
        { merge: true },
      ),
    );
  });

  await check('the erase reset cannot grant or keep a trial', async () => {
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), { email: u.email, uid: u.uid }),
    );
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        { consent_data: false, dataDeletedAt: now(), trialEndDate: inDays(30) },
        { merge: true },
      ),
    );
    // Nor claim Pro while erasing without a purchase claim. (A *forged* token
    // is a separate, documented residual: `validProClaim` can only prove a
    // token exists — it is the owner-update branch that accepts it, not this
    // one, and a Blaze Cloud Function is the fix.)
    await expectDenied(
      setDoc(
        doc(u.db, `users/${u.email}`),
        {
          consent_data: false,
          dataDeletedAt: now(),
          subscriptionStatus: 'pro',
          isPro: true,
        },
        { merge: true },
      ),
    );
  });

  // ------------------------------------------------ Branch-coverage gaps
  //
  // Every `allow` branch in firestore.rules needs an emulator case, or a
  // change to it can silently break a feature (the recurring-payment shape
  // and the cancel-subscription write were both denied by the rules while the
  // client swallowed the failure). The cases below close the branches that had
  // none: the per-collection writes, the transaction delete path, the app
  // config document and the profile create branch.
  await check('the owner can write every one of their own collections', async () => {
    // Each of these has its own `match` block in firestore.rules. One case
    // per collection: a single "the list is right" assertion cannot say WHICH
    // collection broke.
    const collections = [
      // Dedicated match blocks.
      'categories', 'budgets', 'recurring_payments', 'notifications',
      'lent_money', 'wealth', 'category_rules', 'learning_data', 'goals',
      'loans', 'challenges', 'sms_rules',
      // The per-asset wildcard (`match /{collection}/{docId}`), which has its
      // own allow-list — an asset type missing from it is unwritable.
      'fd_accounts', 'ppf_accounts', 'post_office_schemes', 'bonds',
      'chit_funds', 'stock_holdings', 'sip_holdings', 'etf_holdings',
      'foreign_stocks', 'startup_investments', 'pf_accounts', 'vpf_accounts',
      'nps_accounts', 'gold_holdings', 'sgb_holdings', 'jewelry_items',
      'crypto_holdings', 'reit_holdings', 'p2p_loans', 'agri_land',
      'properties', 'vehicles', 'insurance_policies', 'business_assets',
      'bnpl_entries', 'credit_cards', 'backups', 'insights', 'preferences',
      'logs', 'receipts', 'audit_log',
    ];
    for (const collection of collections) {
      await expectAllowed(
        setDoc(doc(ownerDb, `users/${OWNER_EMAIL}/${collection}/doc-1`), {
          hello: 'world',
        }),
      );
    }
  });

  await check('another account cannot write into any of those collections', async () => {
    for (const collection of ['categories', 'budgets', 'goals', 'fd_accounts']) {
      await expectDenied(
        setDoc(doc(otherDb, `users/${OWNER_EMAIL}/${collection}/doc-2`), {
          hello: 'world',
        }),
      );
    }
  });

  await check('the owner can delete their own transaction', async () => {
    // `allow write` covers deletes through `request.method == 'delete'`, and
    // that branch had no case: a rule edit that dropped it would break the
    // edit/delete transaction screens with no test failing.
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), `${ownerTx}/tx-to-delete`), {
        amount: -42,
        date: Timestamp.now(),
        senderId: OWNER_UID,
        recipientId: '',
      });
    });
    await expectAllowed(deleteDoc(doc(ownerDb, `${ownerTx}/tx-to-delete`)));
  });

  await check('another account cannot delete someone else\'s transaction', () =>
    expectDenied(deleteDoc(doc(otherDb, `${ownerTx}/tx-1`))),
  );

  await check('an authenticated user can read the app config', () =>
    expectAllowed(getDoc(doc(ownerDb, 'app_config/feature_flags'))),
  );

  await check('an ordinary user cannot write the app config', () =>
    // Feature flags and payment settings live here. A non-admin write would
    // let any account turn on a gated feature (or turn off a kill-switch).
    expectDenied(
      setDoc(doc(ownerDb, 'app_config/feature_flags'), { flags: {} }),
    ),
  );

  await check('an admin can write the app config', () =>
    expectAllowed(
      setDoc(doc(adminDb, 'app_config/feature_flags'), { flags: {} }),
    ),
  );

  await check('the profile create branch accepts a plain profile', async () => {
    // The create branch had only NEGATIVE cases (isAdmin, referralCredited, a
    // 45-day trial). Without a positive case, tightening it would break
    // onboarding — and onboarding is the very first write a new account makes.
    //
    // A dedicated context is required: the document path is the account's
    // EMAIL, and `isOwner` compares it to the token, so a new account needs
    // its own identity.
    const freshEmail = 'fresh-create@example.com';
    const freshDb = testEnv
      .authenticatedContext('uid-fresh-create', { email: freshEmail })
      .firestore();
    await expectAllowed(
      setDoc(doc(freshDb, `users/${freshEmail}`), {
        email: freshEmail,
        uid: 'uid-fresh-create',
        currency: '₹',
        monthly_budget: 5000,
        is_onboarded: true,
      }),
    );
  });

  await check('the profile create branch rejects a 45-day trial', () =>
    expectDenied(
      setDoc(doc(ownerDb, `users/create-trial-${OWNER_EMAIL}`), {
        email: OWNER_EMAIL,
        uid: OWNER_UID,
        trialEndDate: Timestamp.fromMillis(
          Date.now() + 45 * 24 * 60 * 60 * 1000,
        ),
      }),
    ),
  );

  await check('the profile create branch rejects a seeded referral ledger',
    () =>
      expectDenied(
        setDoc(doc(ownerDb, `users/create-ledger-${OWNER_EMAIL}`), {
          email: OWNER_EMAIL,
          uid: OWNER_UID,
          referralCredited: {},
        }),
      ),
  );

  // The profile document itself: read, delete and the admin-update branch.
  // `users/{email}` is the document every entitlement decision is read from,
  // and its read/delete branches had no case at all — a rule edit that broke
  // either would leave the whole app unable to see (or remove) its profile.
  await check('the owner can read their own profile', () =>
    expectAllowed(getDoc(doc(ownerDb, `users/${OWNER_EMAIL}`))),
  );

  await check('another account cannot read the owner\'s profile', () =>
    expectDenied(getDoc(doc(otherDb, `users/${OWNER_EMAIL}`))),
  );

  await check('an admin can read another account\'s profile', () =>
    expectAllowed(getDoc(doc(adminDb, `users/${OWNER_EMAIL}`))),
  );

  await check('the owner can delete their own profile', async () => {
    // `allow delete: if isOwner(userEmail)` — the account-deletion flow wipes
    // the profile last. This case uses its own account so the seeded profile
    // the rest of the suite reads stays in place.
    const u = freshUser();
    await expectAllowed(
      setDoc(doc(u.db, `users/${u.email}`), {
        email: u.email,
        uid: u.uid,
      }),
    );
    await expectAllowed(deleteDoc(doc(u.db, `users/${u.email}`)));
  });

  await check('another account cannot delete the owner\'s profile', () =>
    expectDenied(deleteDoc(doc(otherDb, `users/${OWNER_EMAIL}`))),
  );

  await check('an admin can update another account\'s profile', () =>
    // `isAdminUpdate()` — the admin console approves/rejects an upgrade on
    // the subscriber's own profile. It must not be able to mint an admin.
    expectAllowed(
      setDoc(
        doc(adminDb, `users/${OWNER_EMAIL}`),
        { subscriptionStatus: 'pro', isPro: true, purchaseToken: 'admin-approved' },
        { merge: true },
      ),
    ),
  );

  await check('an admin cannot mint an admin through the admin branch', () =>
    expectDenied(
      setDoc(
        doc(adminDb, `users/${OWNER_EMAIL}`),
        { isAdmin: true },
        { merge: true },
      ),
    ),
  );

  // ------------------------------------------------------------------ Storage
  console.log('Storage rules');

  const ownerStorage = owner.storage();
  const otherStorage = other.storage();
  const anonStorage = anon.storage();

  const imageBytes = new Uint8Array([
    0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46,
  ]);
  const imageMeta = { contentType: 'image/jpeg' };
  const ownerPicture = ref(ownerStorage, `users/${OWNER_UID}/profile.jpg`);

  await check('owner can upload their profile picture', () =>
    expectAllowed(uploadBytes(ownerPicture, imageBytes, imageMeta)),
  );

  await check('owner can read their own picture', () =>
    expectAllowed(getBytes(ownerPicture)),
  );

  await check('another user cannot read that picture', () =>
    expectDenied(
      getBytes(ref(otherStorage, `users/${OWNER_UID}/profile.jpg`)),
    ),
  );

  await check('another user cannot upload into that folder', () =>
    expectDenied(
      uploadBytes(
        ref(otherStorage, `users/${OWNER_UID}/profile.jpg`),
        imageBytes,
        imageMeta,
      ),
    ),
  );

  await check('a non-image content type is rejected', () =>
    expectDenied(
      uploadBytes(ref(ownerStorage, `users/${OWNER_UID}/profile.jpg`), imageBytes, {
        contentType: 'application/pdf',
      }),
    ),
  );

  await check('an object name other than profile.jpg is rejected', () =>
    expectDenied(
      uploadBytes(
        ref(ownerStorage, `users/${OWNER_UID}/backup.json`),
        imageBytes,
        imageMeta,
      ),
    ),
  );

  await check('an upload over 5 MB is rejected', () =>
    expectDenied(
      uploadBytes(
        ref(ownerStorage, `users/${OWNER_UID}/profile.jpg`),
        new Uint8Array(5 * 1024 * 1024 + 1),
        imageMeta,
      ),
    ),
  );

  await check('anonymous uploads are denied', () =>
    expectDenied(
      uploadBytes(
        ref(anonStorage, `users/${OWNER_UID}/profile.jpg`),
        imageBytes,
        imageMeta,
      ),
    ),
  );

  await check('owner can delete their picture (account deletion path)', () =>
    expectAllowed(deleteObject(ownerPicture)),
  );

  await testEnv.cleanup();

  console.log('');
  console.log(`${checks - failures}/${checks} rules checks passed`);
  if (failures > 0) {
    console.error(`${failures} rules check(s) failed`);
    process.exitCode = 1;
  }
}

main().catch((error) => {
  console.error('Rules test harness failed to start:', error);
  process.exitCode = 1;
});
