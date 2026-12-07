import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:money_control/Utils/animation.dart';

import 'package:get/get.dart';
import 'package:money_control/Components/cateogary_initial_icon.dart';
import 'package:money_control/Components/colors.dart';

import 'package:money_control/Screens/cateogary_history.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Components/empty_state.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Controllers/budget_controller.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/transaction_role.dart';

class CategoriesHistoryScreen extends StatefulWidget {
  const CategoriesHistoryScreen({super.key});

  @override
  State<CategoriesHistoryScreen> createState() =>
      _CategoriesHistoryScreenState();
}

class _CategoriesHistoryScreenState extends State<CategoriesHistoryScreen> {
  int selectedTab = 0;

  DateTime get _startOfMonth {
    final now = DateTime.now();
    return DateTime(now.year, now.month, 1);
  }

  DateTime get _endOfMonth {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month + 1,
      1,
    ).subtract(const Duration(seconds: 1));
  }

  @override
  void initState() {
    super.initState();
    if (!Get.isRegistered<TransactionController>()) {
      Get.put(TransactionController());
    }
    if (!Get.isRegistered<BudgetController>()) Get.put(BudgetController());
    final BudgetController budgetController = Get.find<BudgetController>();
    if (budgetController.categoryBudgets.isEmpty) {
      budgetController.fetchBudgetsAndSpends();
    }
  }

  void _onTabChanged(int index) {
    if (index != selectedTab) {
      HapticFeedback.selectionClick();
      setState(() {
        selectedTab = index;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTablet = Responsive.isTablet(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: isTablet
            ? Container(
                color: (isDark ? AppColors.darkBackground : AppColors.lightBackground).withValues(alpha: 0.8),
              )
            : ClipRRect(
                child: RepaintBoundary(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                    child: Container(
                      color: (isDark ? AppColors.darkBackground : AppColors.lightBackground).withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ),
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new,
              color: isDark ? Colors.white : AppColors.lightTextPrimary),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          "Categories History",
          style: AppType.titleMedium(isDark ? Colors.white : AppColors.lightTextPrimary),
        ),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark ? AppColors.darkGradient : AppColors.lightGradient,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: Column(
          children: [
            SizedBox(height: 100.h), // AppBar and Status Bar spacer
            // TABS
            Container(
              margin: EdgeInsets.symmetric(horizontal: 40.w),
              padding: EdgeInsets.all(4.w),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.1)
                    : AppColors.lightSurfaceCard,
                borderRadius: BorderRadius.circular(30.r),
              ),
              child: Row(
                children: [
                  Expanded(child: _tabButton("Income", 0)),
                  Expanded(child: _tabButton("Expense", 1)),
                ],
              ),
            ),
            SizedBox(height: 20.h),

            // LIST
            Expanded(
              child: Obx(() {
                final TransactionController txController = Get.find();
                final BudgetController budgetController =
                    Get.find(); // Now guaranteed to exist

                if ((txController.isLoading.value &&
                        txController.transactions.isEmpty) ||
                    (budgetController.isLoading.value &&
                        budgetController.categoryBudgets.isEmpty)) {
                  return const Center(
                    child: CircularProgressIndicator(color: AppColors.primary),
                  );
                }

                // 1. Filter Transactions for this month
                final startOfMonth = _startOfMonth;
                final endOfMonth = _endOfMonth;
                final user = FirebaseAuth.instance.currentUser;
                if (user == null) return const SizedBox();

                final monthlyTx = txController.transactions.where((tx) {
                  return tx.date.isAfter(startOfMonth) &&
                      tx.date.isBefore(endOfMonth);
                }).toList();

                // 2. Aggregate totals by category
                final Map<String, double> categoryTotalMap = {};
                for (var tx in monthlyTx) {
                  // Logic to determine Income/Expense based on sender/recipient.
                  // `isIncomeForUser` / `isExpenseForUser` are the one
                  // resolver: a self-transfer (the user is both sender and
                  // recipient) is neither, so it must not land in BOTH tabs.
                  final isIncome = isIncomeForUser(tx, user.uid);
                  final isExpense = isExpenseForUser(tx, user.uid);

                  // Only count expense transactions as negative and income as positive
                  if ((selectedTab == 0 && isIncome) ||
                      (selectedTab == 1 && isExpense)) {
                    final catVal = tx.category ?? 'Uncategorized';
                    // `netExpense` for an expense row, `netIncome` for an
                    // income row: what moved, not the gross amount. The
                    // category total is compared against the category BUDGET
                    // elsewhere, so it has to be the same money.
                    final moved = isExpense ? tx.netExpense : tx.netIncome;
                    categoryTotalMap[catVal] =
                        (categoryTotalMap[catVal] ?? 0.0) + moved;
                  }
                }

                // 3. Build List Items combining with Budgets
                final List<_CategoryItem> items = [];
                // Use categories from controller, defaulting to existing map keys if not found
                final knownCategories = txController.categories;

                // We want to show all categories that have transactions OR are known
                final allCategoryNames = {
                  ...categoryTotalMap.keys,
                  ...knownCategories.map((c) => c.name),
                };

                for (var name in allCategoryNames) {
                  final total = categoryTotalMap[name] ?? 0.0;
                  // Find icon from known categories
                  final catModel = knownCategories.firstWhereOrNull(
                    (c) => c.name == name,
                  );

                  // Find budget from BudgetController
                  // BudgetController items accessible? It has categoryBudgets list.
                  final budgetItem = budgetController.categoryBudgets
                      .firstWhereOrNull((b) => b.categoryName == name);
                  final budgetAmount = budgetItem?.budget ?? 0.0;

                  // Only add if there is a total OR a budget (optional: or just total > 0)
                  // Original code showed all categories. Let's show all.
                  items.add(
                    _CategoryItem(
                      id: catModel?.id ?? name,
                      name: name,
                      iconUrl: catModel?.icon,
                      total: total,
                      budget: budgetAmount,
                    ),
                  );
                }

                if (items.isEmpty) {
                  return Center(
                    child: EmptyStateWidget(
                      title: "No Categories",
                      subtitle: "No transactions found for this period.",
                      icon: Icons.category_outlined,
                      color: isDark ? Colors.white38 : AppColors.lightTextTertiary,
                    ),
                  );
                }

                // Sort by total descending
                items.sort((a, b) => b.total.compareTo(a.total));

                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: Responsive.contentMaxWidth(context)),
                    child: ListView.builder(
                      padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 30.h),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final category = items[index];
                        return animatedItem(
                          _buildCategoryCard(category, category.budget),
                          index,
                          slide: true,
                        );
                      },
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  // Helper moved to class level or kept here
  // We need to update _CategoryItem definition to include budget if we want cleaner code,
  // or pass it separately. I added `budget` to `_CategoryItem` instantiation above,
  // so let's update `_CategoryItem` class too.

  Widget _tabButton(String text, int index) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSelected = selectedTab == index;
    // Income = Green (index 0), Expense = Red (index 1)
    final activeColor = index == 0
        ? AppColors.success
        : AppColors.error;

    return GestureDetector(
      onTap: () => _onTabChanged(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: EdgeInsets.symmetric(vertical: 10.h),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.2)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(26.r),
          border: isSelected
              ? Border.all(color: activeColor.withValues(alpha: 0.5))
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: AppType.titleSmall(isSelected
                ? activeColor
                : isDark
                    ? Colors.white54
                    : AppColors.lightTextSecondary),
        ),
      ),
    );
  }

  Widget _buildCategoryCard(_CategoryItem category, double budget) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 0 = Income (Green), 1 = Expense (Red)
    final isExpense = selectedTab == 1;
    final primaryColor = isExpense
        ? AppColors.error
        : AppColors.success;

    // Dim items with 0 spend
    final isZero = category.total == 0;
    final opacity = isZero ? 0.3 : 1.0;

    return GestureDetector(
      onTap: () {
        Get.to(() => CategoryTransactionsScreen(categoryName: category.name));
      },
      child: Opacity(
        opacity: opacity,
        child: Container(
          margin: EdgeInsets.only(bottom: 12.h),
          padding: EdgeInsets.all(16.w),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : AppColors.lightSurfaceCard,
            borderRadius: BorderRadius.circular(24.r),
            border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : AppColors.lightBorder),
          ),
          child: Row(
            children: [
              // Icon
              Container(
                width: 46.r,
                height: 46.r,
                decoration: const BoxDecoration(color: Colors.transparent),
                child: category.iconUrl != null
                    ? CircleAvatar(
                        backgroundImage: NetworkImage(category.iconUrl!),
                        backgroundColor: primaryColor.withValues(alpha: 0.1),
                      )
                    : CategoryInitialsIcon(
                        categoryName: category.name,
                        size: 46.r,
                      ),
              ),
              SizedBox(width: 16.w),

              // Name & Progress
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.name,
                      style: AppType.labelLarge(isDark ? Colors.white : AppColors.lightTextPrimary),
                    ),
                    if (budget > 0 && isExpense) ...[
                      SizedBox(height: 6.h),
                      // Budget Progress Bar
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (category.total / budget).clamp(0.0, 1.0),
                          backgroundColor: isDark
                              ? Colors.white10
                              : AppColors.lightBorder,
                          valueColor: AlwaysStoppedAnimation(
                            category.total > budget
                                ? Colors
                                      .redAccent // Over budget
                                : primaryColor, // Safe
                          ),
                          minHeight: 4.h,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              SizedBox(width: 12.w),

              // Amount
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${CurrencyController.to.currencySymbol.value} ${category.total.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: primaryColor,
                      fontSize: 15.sp,
                      fontWeight: FontWeight.bold,
                      shadows: [
                        BoxShadow(
                          color: primaryColor.withValues(alpha: 0.4),
                          blurRadius: 10.w,
                        ),
                      ],
                    ),
                  ),
                  if (budget > 0 && isExpense)
                    Padding(
                      padding: EdgeInsets.only(top: 4.h),
                      child: Text(
                        'of ${CurrencyController.to.currencySymbol.value}${budget.toStringAsFixed(0)}',
                        style: AppType.labelSmall(isDark ? Colors.white38 : AppColors.lightTextTertiary),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryItem {
  final String id;
  final String name;
  final String? iconUrl;
  double total;
  final double budget; // Added budget field

  _CategoryItem({
    required this.id,
    required this.name,
    this.iconUrl,
    required this.total,
    required this.budget,
  });
}
