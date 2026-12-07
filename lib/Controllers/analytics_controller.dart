import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Utils/transaction_role.dart';
import 'package:money_control/Utils/wealth_math.dart';

class AnalyticsController extends GetxController {
  final RxBool isLoading = true.obs;
  final RxBool hasError = false.obs;
  final RxDouble incomeSoFar = 0.0.obs;
  final RxDouble expenseSoFar = 0.0.obs;
  final RxDouble forecastIncome = 0.0.obs;
  final RxDouble forecastExpense = 0.0.obs;

  Worker? _txWorker;

  @override
  void onInit() {
    super.onInit();
    if (!Get.isRegistered<TransactionController>()) {
      Get.put(TransactionController());
    }
    final txController = Get.find<TransactionController>();
    _txWorker = debounce(
      txController.transactions,
      (_) => loadMonthTransactions(),
      time: const Duration(milliseconds: 400),
    );
    loadMonthTransactions();
  }

  @override
  void onClose() {
    _txWorker?.dispose();
    super.onClose();
  }

  Future<void> loadMonthTransactions() async {
    isLoading.value = true;
    hasError.value = false;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      isLoading.value = false;
      return;
    }

    try {
      final TransactionController txController = Get.find();


      final now = DateTime.now();
      final startOfMonth = DateTime(now.year, now.month, 1);
      final endOfMonth = DateTime(
        now.year,
        now.month + 1,
        1,
      ).subtract(const Duration(seconds: 1));
      final daysInMonth = DateTime(
        now.year,
        now.month + 1,
        0,
      ).day; // Correct last day

      final allTx = txController.transactions;

      // Filter Current Month. A row dated in the future is SCHEDULED — not
      // spent and not received yet. The Home card and AI Insights both exclude
      // those rows, so this surface must too or the three never agree.
      final monthlyTx = allTx.where((tx) {
        return tx.date.isAfter(
              startOfMonth.subtract(const Duration(seconds: 1)),
            ) &&
            tx.date.isBefore(endOfMonth.add(const Duration(seconds: 1))) &&
            tx.date.isBefore(now);
      });

      Map<String, double> dailyIncome = {};
      Map<String, double> dailyExpense = {};

      for (var tx in monthlyTx) {
        final txDateStr = DateFormat('yyyy-MM-dd').format(tx.date);

        final role = resolveTransactionRole(tx, user.uid);
        // Neither id is this user (a foreign document), or both are (a
        // self-transfer). A transfer between the user's own accounts is
        // neither income nor spending. `resolveTransactionRole` is the one
        // resolver — the Analytics screen and the tax summary use it too.
        if (role == TransactionRole.none ||
            role == TransactionRole.selfTransfer) {
          continue;
        }

        if (role == TransactionRole.income) {
          // A refund / cashback / transfer is money coming back, not income.
          if (isNonIncomeCategory(tx.category)) continue;
          // `netIncome`, not `amount.abs()`: the Tax field holds the TDS
          // withheld from the credit, so the gross amount is not what landed.
          // The Analytics screen and the bank balance use the net figure.
          dailyIncome[txDateStr] =
              (dailyIncome[txDateStr] ?? 0) + tx.netIncome;
        } else if (role == TransactionRole.expense) {
          // `netExpense`, not `amount.abs()`: the Tax field holds the tax
          // charged on the expense, so what LEFT the account is the price
          // plus that tax. "Expenses So Far" is a reported actual — it has
          // to reconcile with the bank balance (which moves by `total`), and
          // with the Home card and the Analytics screen, which both use the
          // gross figure. `forecastExpense` extrapolates from this number,
          // so the two must share one basis.
          //
          // The BUDGET and daily-limit convention stays net (amount only) —
          // that is a separate, documented contract in `wealth_math.dart`.
          dailyExpense[txDateStr] =
              (dailyExpense[txDateStr] ?? 0) + tx.netExpense;
        }
      }

      // SUM totals till today
      incomeSoFar.value = dailyIncome.values.fold(0, (a, b) => a + b);
      expenseSoFar.value = dailyExpense.values.fold(0, (a, b) => a + b);

      // --- HISTORY: All past complete months (no date cutoff) ---
      final currentKey = now.year * 100 + now.month;
      Map<int, double> monthlyIncome = {};
      Map<int, double> monthlyExpense = {};

      for (var tx in allTx) {
        final k = tx.date.year * 100 + tx.date.month;
        // History is the months BEFORE this one. A future month is scheduled
        // spending and must not receive the newest (highest) weight — that
        // inflated the historical baseline.
        if (k >= currentKey) continue;

        final role = resolveTransactionRole(tx, user.uid);
        if (role == TransactionRole.none ||
            role == TransactionRole.selfTransfer) {
          continue;
        }

        if (role == TransactionRole.income) {
          if (isNonIncomeCategory(tx.category)) continue;
          monthlyIncome[k] = (monthlyIncome[k] ?? 0) + tx.netIncome;
        } else if (role == TransactionRole.expense) {
          // The same gross basis as `dailyExpense` above: the historical
          // baseline is blended with the current pace, so the two have to be
          // measured the same way or the forecast jumps at the blend.
          monthlyExpense[k] = (monthlyExpense[k] ?? 0) + tx.netExpense;
        }
      }

      // Sort descending (most recent first) for linear-decay weighting
      final sortedKeys = {...monthlyIncome.keys, ...monthlyExpense.keys}
          .toList()
        ..sort((a, b) => b.compareTo(a));

      // Linear-decay weighted average: most recent month gets weight N, oldest gets 1
      double totalWeight = 0, weightedInc = 0, weightedExp = 0;
      for (int i = 0; i < sortedKeys.length; i++) {
        final w = (sortedKeys.length - i).toDouble();
        weightedInc += (monthlyIncome[sortedKeys[i]] ?? 0) * w;
        weightedExp += (monthlyExpense[sortedKeys[i]] ?? 0) * w;
        totalWeight += w;
      }
      final historicalMonthlyIncome =
          totalWeight > 0 ? weightedInc / totalWeight : 0.0;
      final historicalMonthlyExpense =
          totalWeight > 0 ? weightedExp / totalWeight : 0.0;

      // Progress-based blend: early in month → trust history more; late → trust current pace
      int daysPassed = now.day;
      if (daysPassed < 1) daysPassed = 1;

      final double progress = daysPassed / daysInMonth;
      final double histW = (1.0 - progress * 0.8).clamp(0.2, 1.0);
      final double currW = 1.0 - histW;

      final currentPacedIncome =
          (incomeSoFar.value / daysPassed) * daysInMonth;
      final currentPacedExpense =
          (expenseSoFar.value / daysPassed) * daysInMonth;

      final projectedIncome = sortedKeys.isNotEmpty
          ? historicalMonthlyIncome * histW + currentPacedIncome * currW
          : currentPacedIncome;
      final projectedExpense = sortedKeys.isNotEmpty
          ? historicalMonthlyExpense * histW + currentPacedExpense * currW
          : currentPacedExpense;

      // Projected remaining = projected month-end total minus what's already in
      forecastIncome.value =
          (projectedIncome - incomeSoFar.value).clamp(0, double.infinity);
      forecastExpense.value =
          (projectedExpense - expenseSoFar.value).clamp(0, double.infinity);

      isLoading.value = false;
    } catch (e) {
      debugPrint("Forecast error: $e");
      hasError.value = true;
      isLoading.value = false;
    }
  }
}
