import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:money_control/Utils/num_parse.dart';

/// The counterparty of a transaction paid to a merchant outside the app.
///
/// It names no real account: the SMS importer and the recurring auto-pay
/// write it as the counterparty of a payment that left the app, so the
/// transaction still has the owner on one side and a placeholder on the
/// other. The Firestore rules know the same sentinel.
const String kExternalCounterparty = 'External';

class TransactionModel {
  final String id;
  final String senderId;
  final String recipientId;
  final String recipientName;
  final double amount;
  final String currency;
  final double tax;
  final String? note;
  final String? category;
  final DateTime date;
  final String? attachmentUrl; // Could be avatar url or similar
  final String? status;
  final DateTime? createdAt;
  final String? recurringPaymentId;
  final String? smsDedupeKey;

  TransactionModel({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.recipientName,
    required this.amount,
    required this.currency,
    required this.tax,
    this.note,
    this.category,
    required this.date,
    this.attachmentUrl,
    this.status,
    this.createdAt,
    this.recurringPaymentId,
    this.smsDedupeKey,
  });

  /// The cash this row moved: what actually left the account (an expense,
  /// with the tax charged on it) or what actually landed (an income, after
  /// the tax withheld at source).
  ///
  /// `amount` alone is the GROSS figure — the price before the tax on an
  /// expense, the salary before the TDS on an income. Every surface that
  /// reports money IN or money OUT has to use this, or it disagrees with the
  /// balance, which is the sum of `total`
  /// (`WealthService.calculateBankBalance`).
  double get total => amount - tax;

  /// The amount that actually landed on an income row: the credit minus the
  /// tax withheld at source.
  ///
  /// Always positive: a row stored with the wrong sign (the Audit screen
  /// detects those and offers to fix them) still counts as income, not as a
  /// negative income.
  double get netIncome => amount > 0 ? total : amount.abs();

  /// The amount that actually left on an expense row: the price plus the tax
  /// charged on it.
  ///
  /// Always positive, for the same reason as [netIncome].
  double get netExpense => amount.abs() + tax;

  String? get recipientAvatar => attachmentUrl;

  factory TransactionModel.fromMap(String id, Map<String, dynamic> map) {
    DateTime parsedDate;

    final rawDate = map['date'];

    if (rawDate is DateTime) {
      parsedDate = rawDate;
    } else if (rawDate is Timestamp) {
      parsedDate = rawDate.toDate();
    } else if (rawDate is String) {
      parsedDate = DateTime.tryParse(rawDate) ?? DateTime.now();
    } else {
      parsedDate = DateTime.now();
    }

    return TransactionModel(
      id: id,
      senderId: map['senderId'] ?? '',
      recipientId: map['recipientId'] ?? '',
      recipientName: map['recipientName'] ?? '',
      amount: _parseNum(map['amount']),
      currency: map['currency'] ?? 'INR',
      tax: _parseNum(map['tax']),
      note: map['note'],
      category: map['category'],
      date: parsedDate,
      attachmentUrl: map['attachmentUrl'],
      status: map['status'],
      createdAt: _parseTimestamp(map['createdAt']) ?? DateTime.now(),
      recurringPaymentId: map['recurringPaymentId'],
      smsDedupeKey: map['smsDedupeKey'],
    );
  }

  static double _parseNum(dynamic value) => safeToDouble(value);

  /// Coerces a stored timestamp to [DateTime], tolerating a [Timestamp], a
  /// [DateTime], or an ISO string. The old `(x as dynamic)?.toDate()` threw
  /// `NoSuchMethodError` on anything that wasn't a [Timestamp] (e.g. a
  /// `DateTime`, or a string from a hand-written import/corrupt doc).
  static DateTime? _parseTimestamp(dynamic value) {
    if (value == null) return null;
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  Map<String, dynamic> toMap() {
    return {
      'senderId': senderId,
      'recipientId': recipientId,
      'recipientName': recipientName,
      'amount': amount,
      'currency': currency,
      'tax': tax,
      'note': note,
      'category': category,
      'date': Timestamp.fromDate(date),
      'attachmentUrl': attachmentUrl,
      'status': status ?? 'success',
      'createdAt': createdAt != null ? Timestamp.fromDate(createdAt!) : FieldValue.serverTimestamp(),
      'recurringPaymentId': recurringPaymentId,
      'smsDedupeKey': smsDedupeKey,
    };
  }
}
