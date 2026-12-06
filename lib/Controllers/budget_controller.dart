import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Controllers/subscription_controller.dart';
import 'package:money_control/Services/cache_service.dart';
import 'package:money_control/Services/error_handler.dart';

class BudgetController extends GetxController {
  static BudgetController get to => Get.find();

  final _firestore = FirebaseFirestore.instance;
  final _auth = FirebaseAuth.instance;
  late final TransactionController _transactionController;

  String? get _userEmail => _auth.currentUser?.email;
  String get _cacheKey => 'budgets_${_userEmail ?? ''}';

  RxBool isLoading = false.obs;
  RxList<BudgetCategoryItem> categoryBudgets = <BudgetCategoryItem>[].obs;

  Worker? _txWorker;

  @override
  void onInit() {
    super.onInit();
    _transactionController = Get.find<TransactionController>();
    _loadFromCache();
    _txWorker = ever(_transactionController.transactions, (_) {
      if (categoryBudgets.isNotEmpty) {
        _calculateSpending();
      }
    });
  }

  @override
  void onClose() {
    _txWorker?.dispose();
    super.onClose();
  }

  void _loadFromCache() {
    final cached = LocalCacheService.get(_cacheKey);
    if (cached is List) {
      // whereType<Map> drops any corrupt (non-map) element instead of throwing
      // on `e as Map` — a bad cache entry must never crash startup.
      categoryBudgets.assignAll(cached.whereType<Map>().map((e) {
        final map = LocalCacheService.hiveRestore(Map<String, dynamic>.from(e));
        return BudgetCategoryItem(
          categoryName: map['categoryName']?.toString() ?? '',
          budget: (map['budget'] as num?)?.toDouble() ?? 0,
          spent: (map['spent'] as num?)?.toDouble() ?? 0,
        );
      }));
      _calculateSpending();
    }
    LocalCacheService.invalidate(_cacheKey);
  }

  Future<void> fetchBudgetsAndSpends() async {
    isLoading.value = true;
    try {
      final email = _userEmail;
      if (email == null) {
        categoryBudgets.clear();
        return;
      }

      // 1. Fetch Categories
      final catSnap = await _firestore
          .collection('users')
          .doc(email)
          .collection('categories')
          .get();

      // 2. Fetch Budgets
      final budgetsSnap = await _firestore
          .collection('users')
          .doc(email)
          .collection('budgets')
          .get();

      Map<String, double> budgetsMap = {};
      for (var doc in budgetsSnap.docs) {
        budgetsMap[doc.id] = (doc.data()['amount'] as num?)?.toDouble() ?? 0;
      }

      List<BudgetCategoryItem> items = [];

      for (var doc in catSnap.docs) {
        final catName = doc['name'] ?? doc.id;
        final budgetAmount = budgetsMap[catName] ?? 0;

        items.add(
          BudgetCategoryItem(
            categoryName: catName,
            budget: budgetAmount,
            spent: 0, // Will be calculated next
          ),
        );
      }

      categoryBudgets.assignAll(items);
      _calculateSpending();
      if (_userEmail != null) {
        final cacheData = items.map((i) => {
          'categoryName': i.categoryName,
          'budget': i.budget,
          'spent': i.spent,
        }).toList();
        await LocalCacheService.put(_cacheKey, cacheData, ttl: LocalCacheService.slow5m);
      }
    } catch (e) {
      debugPrint("Error fetching budgets: $e");
      ErrorHandler.showError("Failed to load budgets");
    } finally {
      isLoading.value = false;
    }
  }

  void _calculateSpending() {
    final now = DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1);
    final endOfMonth = DateTime(
      now.year,
      now.month + 1,
      1,
    ).subtract(const Duration(seconds: 1));

    // Filter transactions from memory
    final monthlyTxs = _transactionController.transactions.where((tx) {
      final date = tx.date;
      return date.isAfter(startOfMonth.subtract(const Duration(seconds: 1))) &&
          date.isBefore(endOfMonth.add(const Duration(seconds: 1)));
    }).toList();

    // Sum only expenses (negative amounts) by category. The key is
    // lower-cased: the app title-cases a category on write, but an imported
    // transaction can carry the raw string from a bank export ("food" for the
    // "Food" budget), and a budget set on "Food" must still see that spend.
    Map<String, double> spendMap = {};
    for (var tx in monthlyTxs) {
      final category = tx.category?.trim();
      if (category == null || category.isEmpty || tx.amount >= 0) continue;
      final key = category.toLowerCase();
      spendMap[key] = (spendMap[key] ?? 0) + tx.amount.abs();
    }

    for (var item in categoryBudgets) {
      item.spent =
          spendMap[item.categoryName.trim().toLowerCase()] ?? 0.0;
    }
    categoryBudgets.refresh();
  }

  Future<void> saveBudget(String categoryName, double amount) async {
    if (!SubscriptionController.to.isPro) return;
    final email = _userEmail;
    if (email == null) return;

    try {
      await _firestore
          .collection('users')
          .doc(email)
          .collection('budgets')
          .doc(categoryName)
          .set({'amount': amount});

      // Update local state immediately
      final index = categoryBudgets.indexWhere(
        (item) => item.categoryName == categoryName,
      );
      if (index != -1) {
        categoryBudgets[index].budget = amount;
        categoryBudgets.refresh();
      }

      LocalCacheService.invalidate(_cacheKey);

      ErrorHandler.showSuccess("Budget saved for $categoryName");
    } catch (e) {
      ErrorHandler.showError("Failed to save budget");
    }
  }
}

class BudgetCategoryItem {
  final String categoryName;
  double budget;
  double spent;

  BudgetCategoryItem({
    required this.categoryName,
    required this.budget,
    required this.spent,
  });
}
