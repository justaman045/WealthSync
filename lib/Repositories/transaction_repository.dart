import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Models/cateogary.dart';
import 'package:money_control/Services/app_analytics.dart';

class TransactionRepository {
  /// The auth instance the repository reads.
  ///
  /// A getter, not a field: `FirebaseAuth.instance` throws "No Firebase App
  /// '[DEFAULT]' has been created" in any environment without one, and the
  /// eager field initializer made the repository impossible to construct
  /// outside a live app (which also made its error paths untestable).
  FirebaseAuth get _auth => authOverride ?? FirebaseAuth.instance;

  /// The Firestore instance the repository reads. A getter for the same
  /// reason as [_auth].
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  /// Test seam: the auth instance the repository reads.
  ///
  /// `null` = the real one. Set it to drive the signed-out error paths.
  @visibleForTesting
  static FirebaseAuth? authOverride;

  /// Clears every test seam. Called by the tests' tear-down.
  @visibleForTesting
  static void resetForTest() {
    authOverride = null;
  }

  String? get _userEmail => _auth.currentUser?.email;

  // Collection References
  CollectionReference get _userTransactionsRef {
    if (_userEmail == null) throw Exception("User not logged in");
    return _firestore
        .collection('users')
        .doc(_userEmail)
        .collection('transactions');
  }

  CollectionReference get _userCategoriesRef {
    if (_userEmail == null) throw Exception("User not logged in");
    return _firestore
        .collection('users')
        .doc(_userEmail)
        .collection('categories');
  }

  // ——————————————————————————————————————
  // Transactions
  // ——————————————————————————————————————

  Future<DocumentReference> addTransaction(TransactionModel transaction) async {
    try {
      return await _userTransactionsRef.add(transaction.toMap());
    } catch (e, s) {
      debugPrint('TransactionRepository.addTransaction error: $e');
      AppAnalytics.recordError(e, s, reason: 'TransactionRepository.addTransaction');
      rethrow;
    }
  }

  Future<void> updateTransaction(TransactionModel transaction) async {
    try {
      if (transaction.id.isEmpty) throw Exception("Transaction ID is empty");
      await _userTransactionsRef.doc(transaction.id).update(transaction.toMap());
    } catch (e, s) {
      debugPrint('TransactionRepository.updateTransaction error: $e');
      AppAnalytics.recordError(e, s, reason: 'TransactionRepository.updateTransaction');
      rethrow;
    }
  }

  Future<void> deleteTransaction(String id) async {
    try {
      await _userTransactionsRef.doc(id).delete();
    } catch (e, s) {
      debugPrint('TransactionRepository.deleteTransaction error: $e');
      AppAnalytics.recordError(e, s, reason: 'TransactionRepository.deleteTransaction');
      rethrow;
    }
  }

  DocumentReference transactionRef(String id) {
    return _userTransactionsRef.doc(id);
  }

  Future<List<TransactionModel>> getTransactions({int? limit}) async {
    var query = _userTransactionsRef.orderBy('createdAt', descending: true);
    if (limit != null) query = query.limit(limit);
    final snapshot = await query.get();
    return snapshot.docs.map((doc) {
      return TransactionModel.fromMap(doc.id, doc.data() as Map<String, dynamic>);
    }).toList();
  }

  Stream<List<TransactionModel>> getTransactionsStream({int? limit}) {
    var query = _userTransactionsRef.orderBy('createdAt', descending: true);
    if (limit != null) query = query.limit(limit);
    return query.snapshots()
        .map((snapshot) {
          return snapshot.docs.map((doc) {
            return TransactionModel.fromMap(
              doc.id,
              doc.data() as Map<String, dynamic>,
            );
          }).toList();
        });
  }

  // ——————————————————————————————————————
  // Categories
  // ——————————————————————————————————————

  Future<List<CategoryModel>> fetchCategories() async {
    final snapshot = await _userCategoriesRef.get();
    return snapshot.docs.map((doc) {
      return CategoryModel.fromMap(doc.id, doc.data() as Map<String, dynamic>);
    }).toList();
  }

  Future<DocumentReference> addCategory(String name) async {
    return await _userCategoriesRef.add({"name": name});
  }

  Stream<List<CategoryModel>> getCategoriesStream() {
    return _userCategoriesRef.snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) {
        return CategoryModel.fromMap(
          doc.id,
          doc.data() as Map<String, dynamic>,
        );
      }).toList();
    });
  }

  Future<void> deleteCategory(String id) async {
    await _userCategoriesRef.doc(id).delete();
  }

  /// Writes a partial update to a category doc. Used for the per-category bill
  /// amount (`fixedAmount`); `null` clears it back to Auto.
  Future<void> updateCategory(String id, Map<String, dynamic> data) async {
    await _userCategoriesRef.doc(id).update(data);
  }
}
