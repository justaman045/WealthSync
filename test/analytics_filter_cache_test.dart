import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the Analytics screen's filtered-transaction cache.
///
/// The screen caches the list of transactions in the selected period
/// (`_filteredCache`) because the getter is read many times per build. The
/// cache was keyed on the period, the category and the custom range — but
/// NOT on the transaction list itself.
///
/// That made the screen show frozen totals: a transaction added while the
/// screen was open never reached the numbers, because the cache was built
/// once and only dropped when a FILTER changed. The symptom is exactly what
/// the E2E suite saw — the Income total showed the new ₹1,200 credit while
/// the Expense total stayed at ₹0 because the ₹500 send was missing from the
/// stale cache, so the expense breakdown chart never rendered.
///
/// The Analytics screen aggregates inside private widget state and needs a
/// live Firebase session, so it cannot be unit-tested. A source scan pins the
/// same contract the behavioural tests pin elsewhere — the same rationale as
/// `net_money_consistency_test.dart` and `analysis_fixed_classification_test.dart`.
void main() {
  const screen = 'lib/Screens/analytics.dart';

  String source() => File(screen).readAsStringSync();

  /// The body of every `ever(_transactionController.transactions, ...)`
  /// worker, i.e. the code that runs when the transaction list changes.
  List<String> transactionWorkerBodies(String src) {
    const marker = 'ever(_transactionController.transactions';
    final bodies = <String>[];
    var from = 0;
    while (true) {
      final start = src.indexOf(marker, from);
      if (start == -1) return bodies;
      // The callback ends at the first `});` after the marker.
      final end = src.indexOf('});', start);
      if (end == -1) return bodies;
      bodies.add(src.substring(start, end + 3));
      from = end + 3;
    }
  }

  group('the Analytics screen drops its filtered cache when the data changes',
      () {
    test('the screen observes the transaction list', () {
      expect(
        transactionWorkerBodies(source()),
        isNotEmpty,
        reason: '$screen no longer listens to the transaction list, so it can '
            'never refresh its totals.',
      );
    });

    test('every transaction-list worker invalidates the cache', () {
      final bodies = transactionWorkerBodies(source());
      expect(bodies, isNotEmpty);
      for (final body in bodies) {
        expect(
          body.contains('_filteredCache = null'),
          isTrue,
          reason: '$screen reacts to a new transaction snapshot without '
              'clearing _filteredCache. The filtered list (and every total '
              'built from it) would stay frozen at the values from the first '
              'build of the screen.',
        );
      }
    });
  });

  group('the cache key and the filter state stay in step', () {
    test('changing the period, the category or the range clears the cache',
        () {
      final src = source();

      // Every `setState` that changes one of the cache key's inputs must
      // clear the cache in the same block, otherwise the cached list belongs
      // to the PREVIOUS filter while the key says otherwise.
      final blocks = RegExp(
        r'setState\(\(\) \{(.*?)\}\)',
        dotAll: true,
      ).allMatches(src).map((m) => m.group(1) ?? '').toList();

      expect(blocks, isNotEmpty);
      for (final block in blocks) {
        final changesFilter = block.contains('_period =') ||
            block.contains('_categoryFilter =') ||
            block.contains('_customRange =');
        if (!changesFilter) continue;
        expect(
          block.contains('_filteredCache = null'),
          isTrue,
          reason: '$screen changes a filter inside a setState without '
              'clearing _filteredCache — the cached list would belong to the '
              'previous filter.',
        );
      }
    });
  });
}
