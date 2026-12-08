import 'package:money_control/l10n/app_localizations.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Repositories/category_rules_repository.dart';
import 'package:money_control/Services/sms_service.dart';
import 'package:money_control/Services/category_service.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/wealth_math.dart';

class AutoTagRulesScreen extends StatefulWidget {
  const AutoTagRulesScreen({super.key});

  @override
  State<AutoTagRulesScreen> createState() => _AutoTagRulesScreenState();
}

class _AutoTagRulesScreenState extends State<AutoTagRulesScreen> {
  Map<String, List<String>> _rules = {};
  Map<String, List<String>> _userRules = {};
  List<Map<String, dynamic>> _suggestions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var userRules = await SmsService.loadUserCustomRules();
    final merged = <String, List<String>>{};

    SmsService.defaultRules.forEach((cat, keywords) {
      merged[cat] = List<String>.from(keywords);
    });
    userRules.forEach((cat, keywords) {
      merged[cat] = [...(merged[cat] ?? []), ...keywords];
    });

    // Also merge Firestore auto-rules (synced from other devices)
    final user = FirebaseAuth.instance.currentUser;
    if (user?.email != null) {
      final repo = CategoryRulesRepository();
      final autoRules = await repo.fetchUserAutoRules(user!.email!);
      autoRules.forEach((cat, keywords) {
        merged[cat] = [...(merged[cat] ?? []), ...keywords];
        userRules[cat] = [
          ...(userRules[cat] ?? []),
          ...keywords.where((k) => !(userRules[cat] ?? []).contains(k)),
        ];
      });
    }

    // Refresh synced corrections so pending suggestions from other devices
    // appear here too.
    await SmsService.loadCorrectionCache(force: true);
    final suggestions = await CategoryService.getPendingSuggestions();

    if (!mounted) return;
    setState(() {
      _rules = merged;
      _userRules = userRules;
      _suggestions = suggestions;
      _loading = false;
    });
  }

  Future<void> _save() async {
    await SmsService.saveUserCustomRules(_userRules);
  }

  Future<void> _acceptSuggestion(Map<String, dynamic> suggestion) async {
    final merchant = (suggestion['merchant'] as String?) ?? '';
    final category = (suggestion['category'] as String?) ?? '';
    setState(() {
      _userRules[category] = [...(_userRules[category] ?? []), merchant];
      _rules[category] = [...(_rules[category] ?? []), merchant];
      _suggestions.removeWhere((s) => s['merchant'] == merchant);
    });
    await _save();
    await CategoryService.removeSuggestion(merchant);
  }

  Future<void> _dismissSuggestion(String merchant) async {
    setState(() => _suggestions.removeWhere((s) => s['merchant'] == merchant));
    await CategoryService.removeSuggestion(merchant);
  }

  bool _isDefault(String category, String keyword) {
    final defaults = SmsService.defaultRules[category] ?? [];
    return defaults.contains(keyword.toLowerCase());
  }

  Future<void> _addKeyword(String category) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ctrl = TextEditingController();
    // Why the last attempt was rejected (null when there is nothing to
    // report). A dialog is not a StatefulWidget by itself, so the error
    // state lives here and is shown through a StatefulBuilder.
    String? error;
    final dialog = showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: isDark
              ? AppColors.darkSurface
              : AppColors.lightSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.r),
          ),
          title: Text(
            "Add keyword to $category",
            style: AppType.bodyLarge(
              isDark ? Colors.white : AppColors.lightTextPrimary,
            ),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: TextStyle(
              color: isDark ? Colors.white : AppColors.lightTextPrimary,
            ),
            decoration: InputDecoration(
              hintText: "e.g. amazon, swiggy",
              hintStyle: TextStyle(
                color: isDark ? Colors.white38 : AppColors.lightTextTertiary,
              ),
              filled: true,
              fillColor: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.black.withValues(alpha: 0.049),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12.r),
                borderSide: BorderSide.none,
              ),
              // The rejection is REPORTED here: the bare `return` below left
              // the dialog open with NOTHING happening, so an empty keyword
              // was indistinguishable from a dead Add button.
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppLocalizations.of(context)!.cancel),
            ),
            TextButton(
              onPressed: () {
                final kw = ctrl.text.trim().toLowerCase();
                if (kw.isEmpty) {
                  setDialogState(() => error = AppStrings.keywordRequired);
                  return;
                }
                Navigator.pop(context);
                setState(() {
                  _userRules[category] = [...(_userRules[category] ?? []), kw];
                  _rules[category] = [...(_rules[category] ?? []), kw];
                });
                _save();
              },
              child: Text(
                AppStrings.add,
                style: TextStyle(color: AppColors.secondary),
              ),
            ),
          ],
        ),
      ),
    );
    try {
      await dialog;
    } finally {
      ctrl.dispose();
    }
  }

  void _removeKeyword(String category, String keyword) {
    if (_isDefault(category, keyword)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.defaultRulesCanTDeleted),
        ),
      );
      return;
    }
    setState(() {
      _userRules[category]?.remove(keyword);
      if (_userRules[category]?.isEmpty == true) _userRules.remove(category);
      _rules[category]?.remove(keyword);
      if (_rules[category]?.isEmpty == true) _rules.remove(category);
    });
    _save();
  }

  Future<void> _addCategory() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ctrl = TextEditingController();
    // Why the last attempt was rejected (null when there is nothing to
    // report). A dialog is not a StatefulWidget by itself, so the error
    // state lives here and is shown through a StatefulBuilder.
    String? error;
    final dialog = showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: isDark
              ? AppColors.darkSurface
              : AppColors.lightSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.r),
          ),
          title: Text(
            AppLocalizations.of(context)!.newCategory2,
            style: AppType.bodyLarge(
              isDark ? Colors.white : AppColors.lightTextPrimary,
            ),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: TextStyle(
              color: isDark ? Colors.white : AppColors.lightTextPrimary,
            ),
            decoration: InputDecoration(
              hintText: "e.g. Healthcare",
              hintStyle: TextStyle(
                color: isDark ? Colors.white38 : AppColors.lightTextTertiary,
              ),
              filled: true,
              fillColor: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.black.withValues(alpha: 0.049),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12.r),
                borderSide: BorderSide.none,
              ),
              // The rejection is REPORTED here: the bare `return` below left
              // the dialog open with NOTHING happening, so an empty name was
              // indistinguishable from a dead Create button.
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppLocalizations.of(context)!.cancel),
            ),
            TextButton(
              onPressed: () {
                final name = ctrl.text.trim();
                if (name.isEmpty) {
                  setDialogState(() => error = AppStrings.categoryNameRequired);
                  return;
                }
                // Case-insensitive dedup: don't create if a variant already
                // exists. The duplicate is a REJECTION, so it is reported
                // instead of closing the dialog silently.
                final existing = _rules.keys.firstWhere(
                  (k) => k.toLowerCase() == name.toLowerCase(),
                  orElse: () => '',
                );
                if (existing.isNotEmpty) {
                  setDialogState(
                    () => error = AppStrings.categoryAlreadyExists,
                  );
                  return;
                }
                final canonicalName = titleCaseCategory(name);
                Navigator.pop(context);
                setState(() {
                  _rules[canonicalName] = [];
                  _userRules[canonicalName] = [];
                });
                _save();
              },
              child: Text(
                AppLocalizations.of(context)!.create,
                style: TextStyle(color: AppColors.secondary),
              ),
            ),
          ],
        ),
      ),
    );
    try {
      await dialog;
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
        appBar: AppBar(
          title: Text(AppLocalizations.of(context)!.autoTagRules),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
          actions: [
            IconButton(
              icon: const Icon(Icons.add_circle_outline),
              tooltip: "Add category",
              onPressed: _addCategory,
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_suggestions.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20.w,
                        vertical: 8.h,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppLocalizations.of(context)!.suggestedRules,
                            style: AppType.titleSmall(AppColors.secondary),
                          ),
                          SizedBox(height: 8.h),
                          ..._suggestions.map((s) {
                            final merchant = (s['merchant'] as String?) ?? '';
                            final category = (s['category'] as String?) ?? '';
                            final count = (s['count'] as int? ?? 0);
                            return Container(
                              margin: EdgeInsets.only(bottom: 8.h),
                              padding: EdgeInsets.symmetric(
                                horizontal: 14.w,
                                vertical: 10.h,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.secondary.withValues(
                                  alpha: 0.08,
                                ),
                                borderRadius: BorderRadius.circular(12.r),
                                border: Border.all(
                                  color: AppColors.secondary.withValues(
                                    alpha: 0.25,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          merchant.toUpperCase(),
                                          style: AppType.labelMedium(
                                            isDark
                                                ? Colors.white
                                                : AppColors.lightTextPrimary,
                                          ),
                                        ),
                                        Text(
                                          "Categorized as $category ($count times)",
                                          style: AppType.labelSmall(
                                            isDark
                                                ? Colors.white60
                                                : AppColors.lightTextSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _acceptSuggestion(s),
                                    child: Text(
                                      AppLocalizations.of(context)!.addRule,
                                      style: AppType.bodySmall(
                                        AppColors.secondary,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () => _dismissSuggestion(merchant),
                                    child: Icon(
                                      Icons.close,
                                      size: 16.sp,
                                      color: isDark
                                          ? Colors.white38
                                          : AppColors.lightTextTertiary,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 20.w,
                      vertical: 8.h,
                    ),
                    child: Container(
                      padding: EdgeInsets.all(12.w),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12.r),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 16.sp,
                            color: AppColors.primary,
                          ),
                          SizedBox(width: 8.w),
                          Expanded(
                            child: Text(
                              AppLocalizations.of(
                                context,
                              )!.smsTransactionsMatchingKeywordAuto,
                              style: TextStyle(
                                fontSize: 12.sp,
                                color: theme.textTheme.bodyMedium?.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: Responsive.contentMaxWidth(context),
                        ),
                        child: ListView.separated(
                          padding: EdgeInsets.symmetric(
                            horizontal: 20.w,
                            vertical: 8.h,
                          ),
                          itemCount: _rules.length,
                          separatorBuilder: (_, __) => SizedBox(height: 12.h),
                          itemBuilder: (_, i) {
                            final cat = _rules.keys.elementAt(i);
                            final keywords = _rules[cat] ?? [];
                            return _buildCategoryCard(
                              cat,
                              keywords,
                              theme,
                              isDark,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildCategoryCard(
    String category,
    List<String> keywords,
    ThemeData theme,
    bool isDark,
  ) {
    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : AppColors.lightSurfaceCard,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppColors.lightBorder.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                category,
                style: TextStyle(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w700,
                  color: theme.textTheme.bodyLarge?.color,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => _addKeyword(category),
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10.w,
                    vertical: 4.h,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.secondary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10.r),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.add, size: 14.sp, color: AppColors.secondary),
                      SizedBox(width: 4.w),
                      Text(
                        AppStrings.add,
                        style: AppType.labelMedium(AppColors.secondary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (keywords.isNotEmpty) ...[
            SizedBox(height: 10.h),
            Wrap(
              spacing: 8.w,
              runSpacing: 6.h,
              children: keywords.map((kw) {
                final isDefault = _isDefault(category, kw);
                return GestureDetector(
                  onLongPress: () => _removeKeyword(category, kw),
                  child: Chip(
                    label: Text(
                      kw,
                      style: AppType.bodySmall(
                        isDefault
                            ? (isDark
                                  ? Colors.white70
                                  : AppColors.lightTextSecondary)
                            : (isDark
                                  ? Colors.white
                                  : AppColors.lightTextPrimary),
                      ),
                    ),
                    backgroundColor: isDefault
                        ? (isDark
                              ? Colors.white.withValues(alpha: 0.1)
                              : AppColors.lightActionSurface)
                        : AppColors.primary.withValues(alpha: 0.3),
                    side: BorderSide(
                      color: isDefault
                          ? (isDark
                                ? Colors.white.withValues(alpha: 0.15)
                                : AppColors.lightBorder.withValues(alpha: 0.15))
                          : AppColors.primary.withValues(alpha: 0.5),
                    ),
                    deleteIcon: isDefault
                        ? null
                        : Icon(
                            Icons.close,
                            size: 14.sp,
                            color: isDark
                                ? Colors.white70
                                : AppColors.lightTextSecondary,
                          ),
                    onDeleted: isDefault
                        ? null
                        : () => _removeKeyword(category, kw),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.symmetric(horizontal: 4.w),
                  ),
                );
              }).toList(),
            ),
          ] else ...[
            SizedBox(height: 8.h),
            Text(
              AppLocalizations.of(context)!.keywordsYetTapAdd,
              style: TextStyle(
                fontSize: 12.sp,
                color: theme.textTheme.bodyMedium?.color,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
