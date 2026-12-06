import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/offline_queue.dart';

/// The offline queue is the app's write-ahead log: a transaction created
/// while the device is offline is parked here and replayed later.
///
/// Two properties matter and neither was pinned:
///
///   * a CORRUPT queue file must never crash the app or replay garbage —
///     a half-written file is exactly what an interrupted write leaves, and
///     the queue is written on every pending transaction;
///   * the queue must not grow a row that Firestore cannot accept — a
///     `FieldValue` sentinel (`serverTimestamp`) is not JSON-encodable, so
///     `jsonEncode` would throw and the pending transaction would be lost
///     instead of queued.
///
/// The queue file is device-global, so `AuthController.disposeUserScopedState`
/// clears it on sign-out — a leftover queue is replayed into the NEXT
/// account.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The in-memory stand-in for the queue file.
  late Map<String, String> store;

  setUp(() {
    store = <String, String>{};
    OfflineQueueService.storageOverride = store;
  });

  tearDown(OfflineQueueService.resetForTest);

  /// The raw queue JSON, for a direct look at what was stored.
  String raw() => store['offline_queue'] ?? '';

  group('saving a pending transaction', () {
    test('a transaction is queued', () async {
      await OfflineQueueService.savePending({'amount': -100, 'note': 'Lunch'});

      final pending = await OfflineQueueService.loadPending();
      expect(pending, hasLength(1));
      expect(pending.single['amount'], -100);
      expect(pending.single['note'], 'Lunch');
    });

    test('a server timestamp sentinel is stored, not thrown on', () async {
      // `FieldValue.serverTimestamp()` is not JSON-encodable. If it were
      // passed through raw, `jsonEncode` would throw and the pending
      // transaction would be LOST — the exact opposite of what the queue is
      // for.
      await OfflineQueueService.savePending({
        'amount': -100,
        'createdAt': FieldValue.serverTimestamp(),
      });

      final pending = await OfflineQueueService.loadPending();
      expect(pending, hasLength(1));
      expect(pending.single.containsKey('createdAt'), isTrue);
    });

    test('a Timestamp is stored as a readable string', () async {
      final when = DateTime.utc(2026, 11, 10, 12);
      await OfflineQueueService.savePending({
        'amount': -100,
        'createdAt': Timestamp.fromDate(when),
      });

      // The stored form is JSON-safe; the revived form is a Timestamp again.
      final pending = await OfflineQueueService.loadPending();
      expect(pending.single['createdAt'], isA<Timestamp>());
      expect(
        (pending.single['createdAt'] as Timestamp).toDate().toUtc(),
        when,
      );
    });

    test('a DateTime is stored as a readable string', () async {
      final when = DateTime.utc(2026, 11, 10, 12);
      await OfflineQueueService.savePending({
        'amount': -100,
        'createdAt': when,
      });

      final pending = await OfflineQueueService.loadPending();
      expect(pending.single['createdAt'], isA<Timestamp>());
    });

    test('nested maps and lists are sanitised too', () async {
      await OfflineQueueService.savePending({
        'amount': -100,
        'split': {'with': {'b': 1}},
        'tags': ['a', 'b'],
      });

      final pending = await OfflineQueueService.loadPending();
      expect(pending.single['split'], isA<Map>());
      expect((pending.single['split'] as Map)['with'], isA<Map>());
      expect(pending.single['tags'], isA<List>());
    });

    test('transactions are queued in order', () async {
      await OfflineQueueService.savePending({'note': 'first'});
      await OfflineQueueService.savePending({'note': 'second'});
      await OfflineQueueService.savePending({'note': 'third'});

      final pending = await OfflineQueueService.loadPending();
      expect(
        pending.map((t) => t['note']),
        ['first', 'second', 'third'],
        reason: 'the queue is replayed in order — a reordered queue replays '
            'the user\'s transactions out of sequence',
      );
    });
  });

  group('loading the queue', () {
    test('an empty queue reads as no pending transactions', () async {
      expect(await OfflineQueueService.loadPending(), isEmpty);
    });

    test('a corrupt queue reads as empty instead of crashing', () async {
      // A half-written file — the queue file is rewritten on every save, so
      // an interrupted write leaves exactly this.
      store['offline_queue'] = '{not valid json';

      expect(
        await OfflineQueueService.loadPending(),
        isEmpty,
        reason: 'a corrupt queue must never crash the app',
      );
    });

    test('a corrupt queue is repaired on read', () async {
      store['offline_queue'] = 'not json at all';

      await OfflineQueueService.loadPending();

      expect(
        raw(),
        '[]',
        reason: 'the corrupt queue must be reset, or it fails again on the '
            'next read',
      );
    });

    test('a queue that is not a list reads as empty', () async {
      store['offline_queue'] = '{"not":"a list"}';

      expect(await OfflineQueueService.loadPending(), isEmpty);
    });

    test('a row that is not a map is skipped, not fatal', () async {
      store['offline_queue'] = '["just a string"]';

      final pending = await OfflineQueueService.loadPending();
      expect(pending, hasLength(1));
      expect(pending.single, isEmpty);
    });

    test('a date is revived as a Timestamp', () async {
      store['offline_queue'] =
          '[{"amount":-100,"date":"2026-11-10T12:00:00.000Z"}]';

      final pending = await OfflineQueueService.loadPending();
      expect(pending.single['date'], isA<Timestamp>());
      expect(
        (pending.single['date'] as Timestamp).toDate().toUtc(),
        DateTime.utc(2026, 11, 10, 12),
      );
    });

    test('an unparseable date falls back instead of throwing', () async {
      store['offline_queue'] = '[{"amount":-100,"date":"not a date"}]';

      final pending = await OfflineQueueService.loadPending();
      expect(pending, hasLength(1));
      expect(pending.single['date'], isA<Timestamp>());
    });

    test('an unparseable createdAt falls back instead of throwing', () async {
      store['offline_queue'] =
          '[{"amount":-100,"createdAt":"never"}]';

      final pending = await OfflineQueueService.loadPending();
      expect(pending.single['createdAt'], isA<Timestamp>());
    });

    test('a row with no date keeps no date', () async {
      store['offline_queue'] = '[{"amount":-100}]';

      final pending = await OfflineQueueService.loadPending();
      expect(pending.single.containsKey('date'), isFalse);
    });
  });

  group('removing from the queue', () {
    test('the first transaction is removed', () async {
      await OfflineQueueService.savePending({'note': 'first'});
      await OfflineQueueService.savePending({'note': 'second'});

      await OfflineQueueService.removeFirst();

      final pending = await OfflineQueueService.loadPending();
      expect(pending, hasLength(1));
      expect(pending.single['note'], 'second');
    });

    test('removing from an empty queue is harmless', () async {
      await OfflineQueueService.removeFirst();

      expect(await OfflineQueueService.loadPending(), isEmpty);
    });
  });

  group('clearing the queue', () {
    test('every pending transaction is dropped', () async {
      await OfflineQueueService.savePending({'note': 'first'});
      await OfflineQueueService.savePending({'note': 'second'});

      await OfflineQueueService.clearPending();

      expect(await OfflineQueueService.loadPending(), isEmpty);
    });

    test('clearing an empty queue is harmless', () async {
      await OfflineQueueService.clearPending();

      expect(await OfflineQueueService.loadPending(), isEmpty);
    });
  });
}
