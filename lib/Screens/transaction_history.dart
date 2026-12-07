import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:get/get.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:flutter_animate/flutter_animate.dart'; // Animations
import 'package:money_control/Models/transaction.dart';
import 'package:money_control/Components/methods.dart';
import 'package:money_control/Screens/transaction_details.dart';
import 'package:money_control/Screens/sms_import_screen.dart';
import 'package:money_control/Components/empty_state.dart';
import 'package:money_control/Controllers/privacy_controller.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Components/feature_gate.dart';
import 'package:money_control/Components/glass_container.dart';
import 'package:money_control/l10n/app_localizations.dart';
import 'package:money_control/Components/shimmer_loading.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:money_control/Screens/edit_transaction.dart';
import 'package:money_control/Controllers/transaction_controller.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/transaction_role.dart';
import 'package:money_control/Components/adaptive_panel.dart';
import 'package:money_control/Components/hover_effect.dart';

class TransactionHistoryScreen extends StatefulWidget {
  /// 0 = all, 1 = income, 2 = expense
  final int initialTab;

  /// When set, only transactions in this month/year are shown.
  final DateTime? filterMonth;

  /// When set, filters to a single specific day.
  final DateTime? filterDate;
  const TransactionHistoryScreen({
    super.key,
    this.initialTab = 0,
    this.filterMonth,
    this.filterDate,
  });

  @override
  State<TransactionHistoryScreen> createState() =>
      _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState extends State<TransactionHistoryScreen> {
  late int selectedTab;
  List<TransactionModel> _filteredTxs = [];
  Map<DateTime, List<TransactionModel>> _grouped = {};
  List<DateTime> _sections = [];
  TransactionModel? _selectedTx;
  Worker? _txWorker;
  Worker? _loadingWorker;
  late final TransactionController _controller;

  @override
  void initState() {
    super.initState();
    selectedTab = widget.initialTab;
    if (!Get.isRegistered<TransactionController>()) {
      Get.put(TransactionController());
    }
    _controller = Get.find<TransactionController>();
    _txWorker = ever(_controller.transactions, (_) => _regroup());
    _loadingWorker = ever(_controller.isLoading, (_) {
      if (mounted) setState(() {});
    });
    _regroup();
  }

  @override
  void dispose() {
    _txWorker?.dispose();
    _loadingWorker?.dispose();
    super.dispose();
  }

  void _regroup() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    if (!Get.isRegistered<TransactionController>()) return;
    final controller = Get.find<TransactionController>();
    final fm = widget.filterMonth;
    final fd = widget.filterDate;
    var txs = controller.transactions.where(
      (tx) => tx.senderId == user.uid || tx.recipientId == user.uid,
    );
    if (fd != null) {
      txs = txs.where(
        (tx) =>
            tx.date.year == fd.year &&
            tx.date.month == fd.month &&
            tx.date.day == fd.day,
      );
    } else if (fm != null) {
      txs = txs.where(
        (tx) => tx.date.year == fm.year && tx.date.month == fm.month,
      );
    }
    final txsList = txs.toList();
    // The Income / Outcome tabs are income/spend reports. `isIncomeForUser` /
    // `isExpenseForUser` are the one resolver: a self-transfer (the user is
    // BOTH sender and recipient) is neither, so it must not show up in BOTH
    // tabs at once.
    final filtered = selectedTab == 0
        ? txsList
        : selectedTab == 1
        ? txsList.where((tx) => isIncomeForUser(tx, user.uid)).toList()
        : txsList.where((tx) => isExpenseForUser(tx, user.uid)).toList();
    final grouped = <DateTime, List<TransactionModel>>{};
    for (var tx in filtered) {
      final day = DateTime(tx.date.year, tx.date.month, tx.date.day);
      grouped.putIfAbsent(day, () => []).add(tx);
    }
    final sections = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
    if (mounted) {
      setState(() {
        _filteredTxs = filtered;
        _grouped = grouped;
        _sections = sections;
      });
    }
  }

  String formatDateLabel(DateTime date, AppLocalizations l10n) {
    final now = DateTime.now();

    final today = DateTime(now.year, now.month, now.day);
    final txDay = DateTime(date.year, date.month, date.day);

    final diff = today.difference(txDay).inDays;

    if (diff == 0) return l10n.today;
    if (diff == 1) return l10n.yesterday;

    return "${date.day} ${_monthAbbr(date.month)}";
  }

  String _monthAbbr(int month) =>
      DateFormat('MMM').format(DateTime(2000, month));

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final colorIncome = AppColors.success;
    final colorOutcome = AppColors.error;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context)!;

    final List<String> tabs = [l10n.tabAll, l10n.tabIncome, l10n.tabOutcome];

    if (user == null) {
      return Scaffold(body: Center(child: Text(AppLocalizations.of(context)!.logged)));
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark ? AppColors.darkGradient : AppColors.lightGradient,
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Transparent background, centred title, title size and icon size all
        // come from the AppBar theme; this screen re-declared every one of them.
        appBar: AppBar(
          title: Text(
            widget.filterDate != null
                ? DateFormat('d MMM yyyy').format(widget.filterDate!)
                : widget.filterMonth != null
                ? DateFormat('MMMM yyyy').format(widget.filterMonth!)
                : l10n.transactionHistoryTitle,
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new),
            onPressed: () => goBack(),
          ),
          actions: [
            FeatureVisible(
              flagKey: 'sms_import',
              child: IconButton(
                icon: const Icon(Icons.sms_rounded),
                tooltip: l10n.importSmsTooltip,
                onPressed: () async {
                  if (!ensureFeatureVisible(context, 'sms_import')) return;
                  HapticFeedback.lightImpact();
                  await Get.to(
                    () => const SmsImportScreen(),
                    transition: Transition.rightToLeftWithFade,
                  );
                },
              ),
            ),
            SizedBox(width: 8.w),
          ],
        ),
        body: Builder(
          builder: (context) {
            final controller = _controller;

            if (controller.isLoading.value && controller.transactions.isEmpty) {
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 20.h),
                child: const TransactionListShimmer(),
              );
            }

            final filteredTxs = _filteredTxs;
            final grouped = _grouped;
            final sections = _sections;

            // Build flat list: alternating date-header items and tx items
            final flatItems =
                <
                  ({
                    bool isHeader,
                    DateTime? date,
                    int sectionIdx,
                    TransactionModel? tx,
                  })
                >[];
            for (int s = 0; s < sections.length; s++) {
              final date = sections[s];
              flatItems.add((
                isHeader: true,
                date: date,
                sectionIdx: s,
                tx: null,
              ));
              for (final tx in grouped[date]!) {
                flatItems.add((
                  isHeader: false,
                  date: null,
                  sectionIdx: s,
                  tx: tx,
                ));
              }
            }

            final tabSelector = Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: GlassContainer(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppSpace.s4.w,
                    vertical: AppSpace.s4.h,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.pill.r),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(tabs.length, (i) {
                      final isSelected = i == selectedTab;
                      return Semantics(
                        button: true,
                        selected: isSelected,
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => selectedTab = i);
                            _regroup();
                          },
                          child: AnimatedContainer(
                            duration: AppMotion.base,
                            curve: AppMotion.standard,
                            constraints: BoxConstraints(minHeight: 44.h),
                            alignment: Alignment.center,
                            padding: EdgeInsets.symmetric(
                              horizontal: AppSpace.s24.w,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? AppColors.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill.r,
                              ),
                            ),
                            child: Text(
                              tabs[i],
                              style: AppType.titleSmall(
                                isSelected
                                    ? Colors.white
                                    : isDark
                                    ? AppColors.darkTextSecondary
                                    : AppColors.lightTextSecondary,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
            );

            return AdaptivePanel(
              master: RefreshIndicator(
                color: AppColors.secondary,
                backgroundColor: theme.scaffoldBackgroundColor,
                onRefresh: () async {
                  HapticFeedback.mediumImpact();
                  await controller.refreshData();
                },
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: Responsive.contentMaxWidth(context),
                    ),
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(child: SizedBox(height: 10.h)),
                        SliverToBoxAdapter(child: tabSelector),
                        SliverToBoxAdapter(child: SizedBox(height: 20.h)),
                        if (filteredTxs.isEmpty)
                          SliverFillRemaining(
                            child: Center(
                              child: EmptyStateWidget(
                                title: l10n.noTransactions,
                                subtitle: l10n.noTransactionsSubtitle,
                                icon: Icons.receipt_long_outlined,
                                color: theme.disabledColor,
                              ),
                            ),
                          )
                        else ...[
                          SliverPadding(
                            padding: EdgeInsets.symmetric(horizontal: 20.w),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate((ctx, i) {
                                final item = flatItems[i];
                                if (item.isHeader) {
                                  final sectionDate = item.date!;
                                  final label = formatDateLabel(
                                    sectionDate,
                                    l10n,
                                  );
                                  return Padding(
                                        padding: EdgeInsets.only(
                                          bottom: 12.h,
                                          top: 10.h,
                                          left: 4.w,
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              label,
                                              style: theme.textTheme.titleMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 16.sp,
                                                  ),
                                            ),
                                            Text(
                                              "${sectionDate.day.toString().padLeft(2, '0')} "
                                              "${_monthAbbr(sectionDate.month)}, "
                                              "${sectionDate.year}",
                                              style: theme.textTheme.bodyMedium,
                                            ),
                                          ],
                                        ),
                                      )
                                      .animate()
                                      .fadeIn(
                                        duration: 400.ms,
                                        delay: (item.sectionIdx * 50).ms,
                                      )
                                      .slideY(
                                        begin: 0.1,
                                        end: 0,
                                        curve: Curves.easeOut,
                                      );
                                }
                                final tx = item.tx!;
                                final received = tx.recipientId == user.uid;
                                final amountColor = received
                                    ? colorIncome
                                    : colorOutcome;
                                return Padding(
                                  padding: EdgeInsets.only(bottom: 12.h),
                                  child: Slidable(
                                    key: ValueKey(tx.id),
                                    startActionPane: ActionPane(
                                      motion: const ScrollMotion(),
                                      extentRatio: 0.25,
                                      children: [
                                        SlidableAction(
                                          onPressed: (actionCtx) {
                                            if (!ensureFeatureVisible(
                                              actionCtx,
                                              'transactions',
                                            )) {
                                              return;
                                            }
                                            Get.to(
                                              () => TransactionEditScreen(
                                                transaction: tx,
                                              ),
                                            );
                                          },
                                          backgroundColor: const Color(
                                            0xFF21B7CA,
                                          ),
                                          foregroundColor: Colors.white,
                                          icon: Icons.edit,
                                          label: 'Edit',
                                          borderRadius: BorderRadius.horizontal(
                                            left: Radius.circular(20.r),
                                          ),
                                        ),
                                      ],
                                    ),
                                    endActionPane: ActionPane(
                                      motion: const ScrollMotion(),
                                      extentRatio: 0.25,
                                      children: [
                                        SlidableAction(
                                          onPressed: (actionCtx) {
                                            if (!ensureFeatureVisible(
                                              actionCtx,
                                              'transactions',
                                            )) {
                                              return;
                                            }
                                            _confirmDelete(tx);
                                          },
                                          backgroundColor: const Color(
                                            0xFFFE4A49,
                                          ),
                                          foregroundColor: Colors.white,
                                          icon: Icons.delete,
                                          label: 'Delete',
                                          borderRadius: BorderRadius.horizontal(
                                            right: Radius.circular(20.r),
                                          ),
                                        ),
                                      ],
                                    ),
                                    child: HoverEffect(
                                      child: GlassContainer(
                                        onTap: () {
                                          final isSplit =
                                              Responsive.isTablet(context) &&
                                              Responsive.isLandscape(context);
                                          if (isSplit) {
                                            setState(() => _selectedTx = tx);
                                          } else {
                                            Get.to(
                                              () => TransactionResultScreen(
                                                type:
                                                    getTransactionTypeFromStatus(
                                                      tx.status,
                                                    ),
                                                transaction: tx,
                                              ),
                                              curve: curve,
                                              transition: transition,
                                              duration: duration,
                                            );
                                          }
                                        },
                                        padding: EdgeInsets.all(16.w),
                                        child: Row(
                                          children: [
                                            Container(
                                              padding: EdgeInsets.all(10.w),
                                              decoration: BoxDecoration(
                                                color: amountColor.withValues(
                                                  alpha: 0.1,
                                                ),
                                                shape: BoxShape.circle,
                                              ),
                                              child: Icon(
                                                received
                                                    ? Icons
                                                          .arrow_downward_rounded
                                                    : Icons
                                                          .arrow_upward_rounded,
                                                color: amountColor,
                                                size: 20.sp,
                                              ),
                                            ),
                                            SizedBox(width: 16.w),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    tx.recipientName.isEmpty
                                                        ? l10n.unknownRecipient
                                                        : tx.recipientName,
                                                    style: theme
                                                        .textTheme
                                                        .bodyLarge
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          fontSize: 16.sp,
                                                        ),
                                                  ),
                                                  SizedBox(height: 4.h),
                                                  Text(
                                                    tx.category ??
                                                        l10n.uncategorized,
                                                    style: theme
                                                        .textTheme
                                                        .bodyMedium
                                                        ?.copyWith(
                                                          fontSize: 13.sp,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            PrivacyText(
                                              '${received ? '+' : '-'}${CurrencyController.to.currencySymbol.value}${tx.amount.abs().toStringAsFixed(2)}',
                                              style: AppType.titleMedium(amountColor),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }, childCount: flatItems.length),
                            ),
                          ),
                          SliverToBoxAdapter(child: SizedBox(height: 20.h)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              detail: _selectedTx != null
                  ? TransactionResultScreen(
                      type: getTransactionTypeFromStatus(_selectedTx!.status),
                      transaction: _selectedTx!,
                    )
                  : _buildDetailPlaceholder(),
              showDetail: _selectedTx != null,
            );
          },
        ),
      ),
    );
  }

  Widget _buildDetailPlaceholder() {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 64.sp,
            color: theme.disabledColor.withValues(alpha: 0.3),
          ),
          SizedBox(height: 16.h),
          Text(
            AppLocalizations.of(context)!.selectTransactionViewDetails,
            style: AppType.bodyLarge(theme.disabledColor),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(TransactionModel tx) async {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.lightSurface,
        title: Text(
          l10n.delete,
          style: TextStyle(
            color: isDark ? Colors.white : AppColors.lightTextPrimary,
          ),
        ),
        content: Text(
          AppLocalizations.of(context)!.sureWantDeleteTransaction,
          style: TextStyle(
            color: isDark ? Colors.white70 : AppColors.lightTextSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              AppLocalizations.of(context)!.cancel,
              style: TextStyle(
                color: isDark ? Colors.white70 : AppColors.lightTextSecondary,
              ),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Delete", style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      if (!mounted) return;
      if (!Get.isRegistered<TransactionController>()) return;
      final ctrl = Get.find<TransactionController>();
      await ctrl.deleteTransaction(tx);
    }
  }
}
