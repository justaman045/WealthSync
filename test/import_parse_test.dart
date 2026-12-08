import 'package:flutter_test/flutter_test.dart';
import 'package:money_control/Services/import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('import date disambiguation', () {
    test('a first component above 12 can only be a day', () {
      final d = ImportService.debugTryParseDate('13/02/2026');
      expect(d, isNotNull);
      expect(d!.day, 13);
      expect(d.month, 2);
      expect(d.year, 2026);
    });

    test('a second component above 12 can only be a month', () {
      final d = ImportService.debugTryParseDate('02/13/2026');
      expect(d, isNotNull);
      expect(d!.month, 2);
      expect(d.day, 13);
      expect(d.year, 2026);
    });

    test('ISO dates are never read as day-first', () {
      final d = ImportService.debugTryParseDate('2026-01-15');
      expect(d, isNotNull);
      expect(d!.year, 2026);
      expect(d.month, 1);
      expect(d.day, 15);
    });

    test('an ambiguous numeric date prefers dd/MM', () {
      final d = ImportService.debugTryParseDate('05/06/2026');
      expect(d, isNotNull);
      expect(d!.day, 5);
      expect(d.month, 6);
    });

    test('dashes and two-digit years are handled', () {
      final dashed = ImportService.debugTryParseDate('28-01-26');
      expect(dashed, isNotNull);
      expect(dashed!.day, 28);
      expect(dashed.month, 1);
      expect(dashed.year, 2026);
    });

    test('named months still parse', () {
      final d = ImportService.debugTryParseDate('15-Jan-2026');
      expect(d, isNotNull);
      expect(d!.day, 15);
      expect(d.month, 1);
    });

    test('garbage returns null rather than today', () {
      expect(ImportService.debugTryParseDate('not a date'), isNull);
      expect(ImportService.debugTryParseDate(''), isNull);
    });
  });

  group('import direction column', () {
    test('a debit/credit column overrides a positive amount', () {
      expect(ImportService.debugDirection('Debit', 500), isTrue);
      expect(ImportService.debugDirection('DR', 500), isTrue);
      expect(ImportService.debugDirection('expense', 500), isTrue);
      expect(ImportService.debugDirection('Payment', 500), isTrue);
    });

    test('a credit column marks income', () {
      expect(ImportService.debugDirection('Credit', 500), isFalse);
      expect(ImportService.debugDirection('CR', 500), isFalse);
      expect(ImportService.debugDirection('Refund', 500), isFalse);
      expect(ImportService.debugDirection('deposit', 500), isFalse);
    });

    test('an unmapped type value falls back to the amount sign', () {
      expect(ImportService.debugDirection('', -500), isTrue);
      expect(ImportService.debugDirection('', 500), isFalse);
    });

    test('a descriptive type value falls back to the amount sign', () {
      expect(ImportService.debugDirection('ATM Withdrawal', 500), isFalse);
      expect(ImportService.debugDirection('UPI transfer', -500), isTrue);
    });
  });

  group('a statement without the optional columns still imports', () {
    // The column map used to carry a `-1` sentinel for every unmapped
    // optional column. The parser's guard was "index < row.length", which a
    // negative index passes, so it read row[-1] — every row of a statement
    // without (say) a note column was dropped.
    test('rows import when only date and amount are mapped', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['01/02/2026', '-450'],
          ['02/02/2026', '-120'],
        ],
        {'date': 0, 'amount': 1},
        'uid-1',
      );

      expect(result.skipped, 0);
      expect(result.transactions, hasLength(2));
      expect(result.transactions.first.amount, -450);
      expect(result.transactions.last.amount, -120);
      // The owner is on the sending side of an expense.
      expect(result.transactions.first.senderId, 'uid-1');
      expect(result.transactions.first.recipientId, '');
    });

    test('a -1 column index is never read', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['01/02/2026', '-450'],
        ],
        {'date': 0, 'amount': 1, 'note': -1, 'merchant': -1, 'category': -1},
        'uid-1',
      );

      expect(result.skipped, 0);
      expect(result.transactions, hasLength(1));
      expect(result.transactions.single.note, 'Imported Transaction');
    });

    test('an unmapped category falls back to the engine, not to a crash',
        () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Merchant'],
          ['01/02/2026', '-450', 'Zomato'],
        ],
        {'date': 0, 'amount': 1, 'merchant': 2},
        'uid-1',
      );

      expect(result.skipped, 0);
      expect(result.transactions, hasLength(1));
      expect(result.transactions.single.category, isNotEmpty);
    });
  });

  group('an imported category is canonicalised', () {
    // The budget document id is the category's display name, so an imported
    // "food" must land as "Food" or it never matches its budget.
    test('a lower-case category is title-cased', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Category'],
          ['01/02/2026', '-450', 'food'],
        ],
        {'date': 0, 'amount': 1, 'category': 2},
        'uid-1',
      );

      expect(result.transactions.single.category, 'Food');
    });

    test('an empty category cell is Uncategorized', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Category'],
          ['01/02/2026', '-450', ''],
        ],
        {'date': 0, 'amount': 1, 'category': 2},
        'uid-1',
      );

      expect(result.transactions.single.category, 'Uncategorized');
    });
  });

  group('a bank statement carries its own direction', () {
    test('a DR marker makes a positive amount an expense', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Type'],
          ['01/02/2026', '500', 'DR'],
        ],
        {'date': 0, 'amount': 1, 'type': 2},
        'uid-1',
      );

      final tx = result.transactions.single;
      expect(tx.amount, -500);
      expect(tx.senderId, 'uid-1');
      expect(tx.recipientId, '');
    });

    test('a CR marker makes a positive amount an income', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Type'],
          ['01/02/2026', '500', 'CR'],
        ],
        {'date': 0, 'amount': 1, 'type': 2},
        'uid-1',
      );

      final tx = result.transactions.single;
      expect(tx.amount, 500);
      expect(tx.senderId, '');
      expect(tx.recipientId, 'uid-1');
    });

    test('a trailing full stop does not hide the marker', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['01/02/2026', '500 DR.'],
        ],
        {'date': 0, 'amount': 1},
        'uid-1',
      );

      expect(result.transactions.single.amount, -500);
    });

    test('a prefix marker is honored', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['01/02/2026', 'DR 500'],
        ],
        {'date': 0, 'amount': 1},
        'uid-1',
      );

      expect(result.transactions.single.amount, -500);
    });
  });

  group('tax and currency are read when the statement carries them', () {
    test('a tax column is read and kept positive', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Tax', 'Currency'],
          ['01/02/2026', '-450', '50', 'USD'],
        ],
        {'date': 0, 'amount': 1, 'tax': 2, 'currency': 3},
        'uid-1',
        currency: 'INR',
      );

      final tx = result.transactions.single;
      expect(tx.tax, 50);
      expect(tx.currency, 'USD');
    });

    test('an empty currency cell keeps the account currency', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount', 'Currency'],
          ['01/02/2026', '-450', ''],
        ],
        {'date': 0, 'amount': 1, 'currency': 2},
        'uid-1',
        currency: 'INR',
      );

      expect(result.transactions.single.currency, 'INR');
    });
  });

  group('column detection', () {
    // The detection used to run every field matcher independently over the
    // whole header row, so one header could be mapped to SEVERAL fields: a
    // "Tax Amount" column became the amount AND the tax, and the import then
    // booked the tax as the transaction amount.
    test('a tax column is never taken as the amount', () {
      final detected =
          ImportService.detectColumns(['Date', 'Tax Amount', 'Amount']);

      expect(detected['amount'], 2, reason: 'the plain "Amount" column');
      expect(detected['tax'], 1, reason: 'the "Tax Amount" column');
    });

    test('a tax column is not an amount even when it is the only one', () {
      // Nothing here is an amount: booking the tax as the transaction amount
      // would under-report every row by the tax.
      final detected = ImportService.detectColumns(['Date', 'GST Amount']);

      expect(detected.containsKey('amount'), isFalse);
      expect(detected['tax'], 1);
    });

    test('one header is mapped to one field only', () {
      final detected = ImportService.detectColumns([
        'Date',
        'Amount',
        'Tax',
        'Type',
        'Merchant',
        'Category',
        'Note',
        'Currency',
      ]);

      final indices = detected.values.toSet();
      expect(
        indices.length,
        detected.length,
        reason: 'the same column was mapped to more than one field: $detected',
      );
    });

    test('a direction column is claimed before the fuzzy fields', () {
      final detected = ImportService.detectColumns(['Date', 'Type', 'Amount']);

      expect(detected['type'], 1);
      expect(detected['date'], 0);
      expect(detected['amount'], 2);
    });

    test('an address column is not a direction column', () {
      // "address" contains the substring "dr" — the direction matcher must
      // not fall for it.
      final detected = ImportService.detectColumns(['Date', 'Address', 'Amount']);

      expect(detected.containsKey('type'), isFalse);
    });

    test('the app\'s own CSV export re-imports to the same columns', () {
      // The export header list, verbatim (export_service.dart).
      final headers = [
        'ID',
        'Date',
        'Sender ID',
        'Recipient ID',
        'Recipient Name',
        'Amount',
        'Tax',
        'Total',
        'Currency',
        'Category',
        'Status',
        'Note',
        'Attachment URL',
        'Created At',
      ];

      final detected = ImportService.detectColumns(headers);

      expect(detected['date'], 1);
      expect(detected['amount'], 5);
      expect(detected['tax'], 6);
      expect(detected['currency'], 8);
      expect(detected['category'], 9);
      expect(detected['note'], 11);
      // "Recipient ID" is not a human-readable name, and it comes first.
      expect(detected['merchant'], 4);
      expect(detected.values.toSet(), hasLength(detected.length));
    });

    test('the detected map is accepted by the parser as-is', () async {
      // The detected map omits unmapped fields entirely — no "-1" sentinel,
      // which the parser used to read as row[-1].
      final headers = ['Date', 'Tax Amount', 'Amount', 'Type'];
      final detected = ImportService.detectColumns(headers);

      final result = await ImportService.processCSVData(
        [
          headers,
          ['01/02/2026', '50', '-450', 'DR'],
        ],
        detected,
        'uid-1',
      );

      expect(result.skipped, 0);
      final tx = result.transactions.single;
      expect(tx.amount, -450, reason: 'the tax must not be booked as the amount');
      expect(tx.tax, 50);
    });
  });

  group('unreadable rows are skipped, not imported as garbage', () {
    test('a row with no amount is skipped', () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['01/02/2026', ''],
          ['02/02/2026', '-120'],
        ],
        {'date': 0, 'amount': 1},
        'uid-1',
      );

      expect(result.skipped, 1);
      expect(result.transactions, hasLength(1));
    });

    test('a row with an unreadable date is skipped, not stamped today',
        () async {
      final result = await ImportService.processCSVData(
        [
          ['Date', 'Amount'],
          ['not a date', '-120'],
        ],
        {'date': 0, 'amount': 1},
        'uid-1',
      );

      expect(result.skipped, 1);
      expect(result.transactions, isEmpty);
    });
  });
}
