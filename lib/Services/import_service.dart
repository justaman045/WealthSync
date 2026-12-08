import 'dart:convert';
import 'dart:developer';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Services/local_backup_service.dart';
import 'package:money_control/Services/budget_service.dart';
import 'package:money_control/Services/sms_service.dart';
import 'package:money_control/Utils/wealth_math.dart';
import 'package:intl/intl.dart';
import 'package:universal_io/io.dart';

class ImportService {
  /// Pick a CSV file and return its content as a List of Lists
  static Future<List<List<dynamic>>?> pickAndParseCSV() async {
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );

      if (result != null) {
        final file = result.files.single;
        final bytes = file.bytes ?? (kIsWeb ? null : await File(file.path!).readAsBytes());
        if (bytes == null) return null;
        final fields = await utf8.decodeStream(
          Stream.fromIterable([bytes]),
        ).then((text) => const CsvToListConverter().convert(text));
        return fields;
      }
    } catch (e) {
      log("Error picking CSV: $e");
    }
    return null;
  }

  /// The CSV columns the app recognises, and the column that best matches
  /// each one.
  ///
  /// Returns a map of field name -> column index — the same keys and shape
  /// [processCSVData] expects in its [headerMap].
  ///
  /// A column can only mean ONE thing. The detection used to run each field
  /// independently, so the same header could be mapped twice: a "Tax Amount"
  /// column became the amount AND the tax, and the import then booked the
  /// tax as the transaction amount. Every header picked here is therefore
  /// CLAIMED, and the amount matcher additionally skips a header that names a
  /// tax ("Tax Amount", "GST", "VAT") — that column is the tax, not the
  /// amount.
  static Map<String, int> detectColumns(List<String> headers) {
    final normalized = headers.map((h) => h.trim().toLowerCase()).toList();
    final claimed = <int>{};
    final result = <String, int>{};

    int? take(
      List<String> keywords, {
      Set<String> avoidTokens = const {},
    }) {
      final index = _findHeader(
        normalized,
        keywords,
        claimed: claimed,
        avoidTokens: avoidTokens,
      );
      if (index == null) return null;
      claimed.add(index);
      return index;
    }

    // The direction column is matched exactly, so it is claimed first: a
    // fuzzy field matcher must not take it.
    final direction = _findDirectionHeader(normalized, claimed);
    if (direction != null) {
      claimed.add(direction);
      result['type'] = direction;
    }

    final date = take(['date', 'time', 'timestamp']);
    if (date != null) result['date'] = date;

    final amount = take(
      ['amount', 'cost', 'value', 'price', 'spending'],
      avoidTokens: const {'tax', 'gst', 'vat'},
    );
    if (amount != null) result['amount'] = amount;

    // Tax and currency before the fuzzy fields: they are specific columns,
    // and "GST Note" or "Currency Name" must not be taken as a note.
    final tax = take(['tax', 'gst', 'vat']);
    if (tax != null) result['tax'] = tax;

    final currency = take(['currency']);
    if (currency != null) result['currency'] = currency;

    final category = take(['category', 'tag']);
    if (category != null) result['category'] = category;

    final merchant = take([
      'merchant',
      'vendor',
      'payee',
      'recipient',
      'name',
      'company',
    ]);
    if (merchant != null) result['merchant'] = merchant;

    final note = take(['description', 'note', 'details', 'memo']);
    if (note != null) result['note'] = note;

    return result;
  }

  /// The index of the header that best matches [keywords].
  ///
  /// An exact (case-insensitive) header always wins, and an "… ID" column is
  /// never a human-readable field: the app's own CSV export lists "Recipient
  /// ID" before "Recipient Name", and matching the id column as the merchant
  /// made every re-import look like a brand new transaction.
  ///
  /// Headers already in [claimed] are skipped — a column is mapped once —
  /// and a header containing one of [avoidTokens] is skipped entirely.
  static int? _findHeader(
    List<String> normalized,
    List<String> keywords, {
    required Set<int> claimed,
    Set<String> avoidTokens = const {},
  }) {
    bool isIdColumn(String h) => h == 'id' || h.endsWith(' id');

    bool isAvoided(String h) {
      for (final token in avoidTokens) {
        if (h.contains(token)) return true;
      }
      return false;
    }

    for (final keyword in keywords) {
      for (var i = 0; i < normalized.length; i++) {
        if (claimed.contains(i)) continue;
        if (normalized[i] == keyword) return i;
      }
    }
    for (final keyword in keywords) {
      for (var i = 0; i < normalized.length; i++) {
        if (claimed.contains(i)) continue;
        if (isIdColumn(normalized[i])) continue;
        if (isAvoided(normalized[i])) continue;
        if (normalized[i].contains(keyword)) return i;
      }
    }
    return null;
  }

  /// The index of a direction column, matched without the substring hazards
  /// of keyword matching — "Address" contains "dr", which would map the
  /// address column as a direction column.
  static int? _findDirectionHeader(List<String> normalized, Set<int> claimed) {
    const exact = {
      'dr',
      'cr',
      'debit',
      'credit',
      'withdrawal',
      'deposit',
      'direction',
      'transaction type',
      'txn type',
      'type',
    };
    for (var i = 0; i < normalized.length; i++) {
      if (claimed.contains(i)) continue;
      if (exact.contains(normalized[i])) return i;
    }
    for (var i = 0; i < normalized.length; i++) {
      if (claimed.contains(i)) continue;
      final h = normalized[i];
      if (h.contains('dr/cr') || h.contains('debit/credit')) return i;
    }
    return null;
  }

  /// Process the raw CSV data into TransactionModel objects based on column mapping
  /// [headerMap] maps internal keys ('amount', 'date', 'note', 'merchant', 'category') to CSV column indices.
  /// If no explicit category column is mapped, the merchant name is run through
  /// the SMS categorization engine for an automatic suggestion.
  /// Returns the parsed transactions plus the number of rows skipped because
  /// they were unreadable (missing mapping, empty cell, parse error).
  static Future<({List<TransactionModel> transactions, int skipped})>
      processCSVData(
    List<List<dynamic>> rawData,
    Map<String, int> headerMap,
    String currentUserId, {
    String currency = 'INR',
  }) async {
    List<TransactionModel> transactions = [];
    var skipped = 0;

    // Prime the SMS categorization caches once so the per-row
    // suggestCategory() calls below are pure in-memory lookups.
    await SmsService.loadCorrectionCache();
    await SmsService.buildHistoryCache();

    // Skip header row (index 0)
    for (int i = 1; i < rawData.length; i++) {
      try {
        final row = rawData[i];

        // Extract values using the mapped indices
        final dateIndex = headerMap['date'];
        final amountIndex = headerMap['amount'];
        final noteIndex = headerMap['note']; // Optional
        final merchantIndex = headerMap['merchant']; // Optional
        final categoryIndex = headerMap['category']; // Optional

        final typeIndex = headerMap['type']; // Optional direction column
        final taxIndex = headerMap['tax']; // Optional tax column
        final currencyIndex = headerMap['currency']; // Optional currency column
        if (dateIndex == null ||
            amountIndex == null ||
            dateIndex >= row.length ||
            amountIndex >= row.length) {
          skipped++; // Skip invalid mapping
          continue;
        }

        // 1. Parse Date
        DateTime? parsedDate;
        final rawDate = row[dateIndex];
        if (rawDate is String && rawDate.trim().isNotEmpty) {
          parsedDate =
              DateTime.tryParse(rawDate) ?? _tryParseCustomDate(rawDate);
          if (parsedDate == null) {
            skipped++; // Unrecognized date format — never silently stamp "today"
            continue;
          }
        } else if (rawDate is num) {
          skipped++; // Numeric/Excel-serial dates aren't supported
          continue;
        }
        // Empty date cells default to today so the row can still import.
        final date = parsedDate ?? DateTime.now();

        // 2. Parse Amount
        double amount = 0.0;
        final rawAmount = row[amountIndex];
        if (rawAmount is num) {
          amount = rawAmount.toDouble();
        } else if (rawAmount is String) {
          final trimmed = rawAmount.trim();
          final isAccounting = trimmed.contains('(') && trimmed.contains(')');
          // Bank exports often carry a DR/CR (or Debit/Credit) marker that
          // decides the direction — honor it when present. The marker can be a
          // suffix ("500 DR", "500 DR.") or a prefix ("DR 500"), and a
          // trailing full stop must not hide it.
          final markerText = trimmed
              .toLowerCase()
              .replaceAll(RegExp(r'[.,;:\s]+$'), '');
          final isDebitSuffix = RegExp(
            r'\b(dr|debit|withdrawn|sent|deducted)$',
          ).hasMatch(markerText);
          final isCreditSuffix = RegExp(
            r'\b(cr|credit|deposit|received|credited)$',
          ).hasMatch(markerText);
          // A prefix marker only counts when the amount follows it directly:
          // "DR 500" is a debit, "Credit Card Bill" is not a credit.
          final isDebitPrefix =
              RegExp(r'^(dr|debit)\b\s*[\d(]').hasMatch(markerText);
          final isCreditPrefix =
              RegExp(r'^(cr|credit)\b\s*[\d(]').hasMatch(markerText);
          final cleaned = trimmed.replaceAll(RegExp(r'[^0-9.-]'), '');
          final parsed = double.tryParse(cleaned);
          if (parsed == null) {
            skipped++; // Unreadable amount
            continue;
          }
          amount = isAccounting ? -parsed.abs() : parsed;
          if (isDebitSuffix || isDebitPrefix) amount = -amount.abs();
          if (isCreditSuffix || isCreditPrefix) amount = amount.abs();
        }
        if (amount == 0.0) {
          skipped++; // Blank/zero-amount rows aren't meaningful transactions
          continue;
        }

        // 3. Parse Note/Description
        String note = "Imported Transaction";
        if (_hasColumn(noteIndex, row)) {
          note = row[noteIndex!].toString();
        }

        // 4. Parse Merchant name (fall back to note if not mapped)
        String merchant = note;
        if (_hasColumn(merchantIndex, row)) {
          final raw = row[merchantIndex!].toString().trim();
          if (raw.isNotEmpty) merchant = raw;
        }

        // 5. Parse Category (with auto-suggest from SMS engine)
        String category = "Uncategorized";
        final hasExplicitCategory = _hasColumn(categoryIndex, row);
        if (hasExplicitCategory) {
          // Canonicalised so an imported "food" matches the "Food" category
          // doc (and therefore its budget) like every other write path.
          category = titleCaseCategory(row[categoryIndex!].toString());
          if (category.isEmpty) category = "Uncategorized";
        } else {
          // Auto-suggest category via SMS categorization engine
          final suggested = await SmsService.suggestCategory(merchant);
          if (suggested != 'Uncategorized') category = suggested;
        }

        // Direction: an explicit Type/Dr-Cr column wins over the sign, because
        // most bank and card exports keep expenses positive and record the
        // direction in their own column. Without that column the sign is the
        // only signal available, so it is what decides.
        var isExpense = amount < 0;
        if (_hasColumn(typeIndex, row)) {
          isExpense = _isDebitType(
            row[typeIndex!].toString(),
            amount,
            fallback: isExpense,
          );
        }
        if (isExpense) {
          amount = -amount.abs();
        } else {
          amount = amount.abs();
        }

        // 6. Parse Tax (optional). The app's own export carries it, and
        // TransactionModel.total is `amount - tax`, so dropping it here
        // under-reported every re-imported transaction's real cost.
        double tax = 0.0;
        if (_hasColumn(taxIndex, row)) {
          final rawTax = row[taxIndex!];
          if (rawTax is num) {
            tax = rawTax.toDouble().abs();
          } else if (rawTax is String) {
            final cleaned =
                rawTax.trim().replaceAll(RegExp(r'[^0-9.\-]'), '');
            tax = (double.tryParse(cleaned) ?? 0.0).abs();
          }
        }

        // 7. Parse Currency (optional). Defaults to the account currency.
        var txCurrency = currency;
        if (_hasColumn(currencyIndex, row)) {
          final rawCurrency = row[currencyIndex!].toString().trim();
          if (rawCurrency.isNotEmpty) txCurrency = rawCurrency;
        }

        final tx = TransactionModel(
          id: '',
          senderId: isExpense ? currentUserId : '',
          recipientId: isExpense ? '' : currentUserId,
          recipientName: merchant,
          amount: amount,
          currency: txCurrency,
          tax: tax,
          note: note,
          category: category,
          date: date,
          status: 'success',
          createdAt: DateTime.now(),
        );

        transactions.add(tx);
      } catch (e) {
        log("Error parsing row $i: $e");
        skipped++; // Skip unreadable row
        continue;
      }
    }
    return (transactions: transactions, skipped: skipped);
  }

  /// True when [index] is a usable column index for [row].
  ///
  /// An unmapped column is absent from the map (null) and must never be
  /// read — a sentinel like -1 passed the old "index < row.length" guard and
  /// made the parser read row[-1], which dropped every row of a statement
  /// that lacked one of the optional columns.
  static bool _hasColumn(int? index, List<dynamic> row) =>
      index != null && index >= 0 && index < row.length;

  /// Decides a row's direction from its Type/Dr-Cr cell, falling back to the
  /// amount's sign when the cell is absent or merely descriptive (an "ATM
  /// Withdrawal" narration carries no direction token to match on).
  static bool _isDebitType(String rawType, double amount, {bool? fallback}) {
    final signFallback = fallback ?? amount < 0;
    final type = rawType.trim().toLowerCase();
    if (type.isEmpty) return signFallback;
    final isDebit = RegExp(
      r'^(dr|debit|expense|payment|paid|out|withdrawal|spent)\b',
    ).hasMatch(type);
    final isCredit = RegExp(
      r'^(cr|credit|income|refund|received|deposit|in)\b',
    ).hasMatch(type);
    if (isDebit || isCredit) return isDebit;
    return signFallback;
  }

  /// Test seam for [processCSVData]'s direction decision.
  @visibleForTesting
  static bool debugDirection(String type, double amount) =>
      _isDebitType(type, amount);

  /// Test seam for the date disambiguation in [_tryParseCustomDate].
  @visibleForTesting
  static DateTime? debugTryParseDate(String raw) => _tryParseCustomDate(raw);

  static DateTime? _tryParseCustomDate(String dateStr) {
    final trimmed = dateStr.trim();
    final dayFirst = _dayComesFirst(trimmed);
    final parts = trimmed.split(RegExp(r'[/.\-\s]'));
    // intl's yyyy token happily reads a 2-digit year, so "28-01-26" would
    // otherwise land on year 26. The year leads in ISO order and trails in
    // day/month-first order, so both ends have to be checked.
    final fourDigitYear =
        parts.isNotEmpty && (parts.first.length >= 4 || parts.last.length >= 4);
    final isoLeading = RegExp(r'^\d{4}[-/.]').hasMatch(trimmed);

    List<DateFormat> numeric(bool day) {
      final long = day
          ? [DateFormat("dd/MM/yyyy"), DateFormat("dd-MM-yyyy")]
          : [DateFormat("MM/dd/yyyy"), DateFormat("MM-dd-yyyy")];
      final short = day
          ? [DateFormat("dd/MM/yy"), DateFormat("dd-MM-yy")]
          : [DateFormat("MM/dd/yy"), DateFormat("MM-dd-yy")];
      return fourDigitYear ? [...long, ...short] : short;
    }

    final named = fourDigitYear
        ? [DateFormat("dd-MMM-yyyy"), DateFormat("dd-MMM-yy")]
        : [DateFormat("dd-MMM-yy")];

    final formats = <DateFormat>[
      if (isoLeading && fourDigitYear) ...[
        DateFormat("yyyy-MM-dd"),
        DateFormat("yyyy/MM/dd"),
      ],
      ...numeric(dayFirst),
      ...numeric(!dayFirst),
      ...named,
      DateFormat("dd/MMM/yyyy"),
      DateFormat("dd MMM yyyy"),
      DateFormat("MMM dd, yyyy"),
    ];

    for (var format in formats) {
      try {
        return format.parse(trimmed);
      } catch (e) { debugPrint('Date format parse attempt failed: $e'); }
    }
    return null;
  }

  /// Decides whether a numeric `d/m/y` date reads day-first or month-first.
  ///
  /// A leading component above 12 can only be a day, a second component above
  /// 12 can only be a month, so "13/02/2026" and "02/13/2026" are each
  /// unambiguous even though a fixed format order would misread one of them.
  /// When both fit either reading the date is genuinely ambiguous, and dd/MM
  /// wins because the app's exports are Indian.
  static bool _dayComesFirst(String dateStr) {
    final parts = dateStr.split(RegExp(r'[/.\-\s]'));
    if (parts.length < 2) return true;
    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    if (first == null || second == null) return true;
    if (first > 12) return true;
    if (second > 12) return false;
    return true;
  }

  /// Batch save transactions to Firestore (chunked to respect 500-op limit).
  /// [userEmail] is the Firestore doc id (`users/{userEmail}/transactions`).
  /// Rows that already exist (same day + merchant + amount + note) are skipped
  /// so re-importing the same file does not create duplicates. The note is part
  /// of the key on purpose: two identical purchases on the same day are two
  /// real transactions, and only the note tells them apart.
  /// Returns the number of transactions actually written.
  static Future<int> saveTransactionsToFirestore(
    List<TransactionModel> transactions,
    String userEmail,
  ) async {
    if (transactions.isEmpty) return 0;
    const chunkSize = 499;
    final collection = FirebaseFirestore.instance
        .collection('users')
        .doc(userEmail)
        .collection('transactions');

    final existing = <String>{};
    try {
      final snap = await collection.get();
      for (final doc in snap.docs) {
        final d = doc.data();
        existing.add(
          _fingerprint(d['date'], d['recipientName'], d['amount'], d['note']),
        );
      }
    } catch (e) {
      log("Import dedupe fetch failed, continuing without dedupe: $e");
    }

    final toSave = transactions
        .where((tx) =>
            !existing.contains(_fingerprint(tx.date, tx.recipientName, tx.amount, tx.note)))
        .toList();
    if (toSave.isEmpty) return 0;

    for (int i = 0; i < toSave.length; i += chunkSize) {
      final chunk = toSave.sublist(
        i,
        (i + chunkSize).clamp(0, toSave.length),
      );
      final batch = FirebaseFirestore.instance.batch();
      for (var tx in chunk) {
        final docRef = collection.doc();
        batch.set(docRef, tx.toMap());
      }
      await batch.commit();
    }
    if (toSave.isNotEmpty) {
      // A bulk CSV import is the one write path most likely to lose a lot of
      // data at once, so the on-device mirror must cover it. The coalescing
      // service makes the extra call free inside the throttle window.
      LocalBackupService.backupUserTransactions(
        userEmail,
        reportErrors: false,
      );
      // Bulk imports bypass the add/edit screens that normally raise the
      // alert, so a file that blows a budget stayed silent. Only expense
      // categories are checked, matching the `isSend` gate in the controller.
      for (final category in toSave
          .where((t) => t.amount < 0)
          .map((t) => t.category)
          .whereType<String>()
          .where((c) => c.isNotEmpty)
          .toSet()) {
        await BudgetService.checkBudgetExceeded(
          userId: userEmail,
          category: category,
        );
      }
    }
    return toSave.length;
  }

  static String _fingerprint(dynamic date, dynamic merchant, dynamic amount,
      [dynamic note]) {
    DateTime dt;
    if (date is DateTime) {
      dt = date;
    } else if (date is Timestamp) {
      dt = date.toDate();
    } else {
      dt = DateTime.now();
    }
    final day =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final amt = amount is num ? amount.toDouble().toStringAsFixed(2) : '0.00';
    final name = merchant?.toString().trim().toLowerCase() ?? '';
    final n = note?.toString().trim().toLowerCase() ?? '';
    return '$day|$name|$amt|$n';
  }
}
