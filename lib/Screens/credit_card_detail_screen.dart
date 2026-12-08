import 'package:money_control/l10n/app_localizations.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:intl/intl.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Config/app_strings.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Services/wealth_service.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Utils/liability_engine.dart';

class CreditCardDetailScreen extends StatefulWidget {
  const CreditCardDetailScreen({super.key});

  @override
  State<CreditCardDetailScreen> createState() => _CreditCardDetailScreenState();
}

class _CreditCardDetailScreenState extends State<CreditCardDetailScreen> {
  /// Held across rebuilds: building the stream inside build() re-issues the
  /// query on every rebuild, and a 25-doc cap disagreed with the persisted
  /// portfolio total that the sync writes back.
  Stream<QuerySnapshot<Object?>>? _entryStream;

  Stream<QuerySnapshot<Object?>> get _entries =>
      _entryStream ??= _col.orderBy('createdAt', descending: true).snapshots();

  CollectionReference get _col {
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    return FirebaseFirestore.instance
        .collection('users')
        .doc(email)
        .collection('credit_cards');
  }

  bool _saving = false;
  bool _syncedEmpty = false;

  Future<void> _add() async {
    await _showSheet();
  }

  Future<void> _edit(String id, Map<String, dynamic> data) async {
    await _showSheet(id: id, existingData: data);
  }

  Future<void> _showSheet({
    String? id,
    Map<String, dynamic>? existingData,
  }) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Responsive.wrapSheetContent(
        ctx,
        _AddSheet(
          title: id != null ? "Edit Credit Card" : "Add Credit Card",
          fields: const [
            _FieldDef("Card / Bank name", TextInputType.text),
            _FieldDef("Credit limit", TextInputType.number),
            _FieldDef("Outstanding balance", TextInputType.number),
            _FieldDef("Payment due date (optional)", TextInputType.datetime),
          ],
          existingData: existingData,
          onSave: (values, dateValues) async {
            final name = values["Card / Bank name"] ?? '';
            final limit = double.tryParse(values["Credit limit"] ?? '') ?? 0;
            final enteredBalance =
                double.tryParse(values["Outstanding balance"] ?? '') ?? 0;
            final entersAvailable = values['balanceInputMode'] == 'available';

            // The validation used to live here and simply `return`, so the
            // sheet closed as if the card had been created while nothing was
            // written. The sheet now stays open and shows the reason.
            final error = validateCreditCardInput(
              name: name,
              limit: limit,
              balance: enteredBalance,
            );
            if (error != null) return error;

            // Use the unified credit-card entry so limit / outstanding /
            // available balance stay mutually consistent (issue 17). Backward
            // compatible: existing records that only set outstanding keep
            // working because availableBalance is derived from limit.
            final entry = CreditCardEntry.fromInput(
              creditLimit: limit,
              value: enteredBalance,
              enterAvailable: entersAvailable,
            );
            if (entry.isOverLimit) {
              // Over-limit entries are rejected (issue 18 validation).
              return CreditCardEntryError.invalidBalance;
            }

            final outstanding = entry.spentOrOutstanding;
            final availableBalance = entry.availableBalance;
            final dueDate = dateValues["Payment due date (optional)"];
            // The write does not need the host to be mounted; only the
            // setState calls do. A guard here would be a SILENT rejection.
            if (mounted) setState(() => _saving = true);
            try {
              final docData = {
                'name': name,
                'limit': limit,
                'outstanding': outstanding,
                'availableBalance': availableBalance,
                'balanceInputMode': entersAvailable ? 'available' : 'spent',
                'dueDate': dueDate != null ? Timestamp.fromDate(dueDate) : null,
              };
              if (id != null) {
                await _col.doc(id).update(docData);
              } else {
                docData['createdAt'] = Timestamp.now();
                await _col.add(docData);
              }
              await _syncTotal();
              return null;
            } finally {
              if (mounted) setState(() => _saving = false);
            }
          },
        ),
      ),
    );
  }

  Future<void> _delete(String id, double outstanding) async {
    final confirmed = await _confirmDelete(context);
    if (!confirmed) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await _col.doc(id).delete();
      await _syncTotal();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _syncTotal() async {
    final snap = await _col.get();
    double total = 0;
    for (final doc in snap.docs) {
      total += (doc.data() as Map<String, dynamic>)['outstanding'] as num? ?? 0;
    }
    await WealthService.updateAsset('creditCard', total);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final symbol = CurrencyController.to.currencySymbol.value;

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
          title: Text(AppLocalizations.of(context)!.creditCards),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        floatingActionButton: _saving
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                onPressed: _add,
                backgroundColor: Colors.red.shade700,
                icon: const Icon(Icons.add, color: Colors.white),
                label: Text(
                  AppLocalizations.of(context)!.addCard,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
        body: StreamBuilder<QuerySnapshot>(
          stream: _entries,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(child: Text("Error: ${snap.error}"));
            }
            final snapData = snap.data;
            final docs = snapData?.docs ?? const [];
            if (docs.isEmpty) {
              if (!_syncedEmpty &&
                  snapData != null &&
                  WealthService.isServerConfirmedEmpty(snapData)) {
                _syncedEmpty = true;
                // Firestore write during build is a side effect — defer it.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) WealthService.updateAsset('creditCard', 0);
                });
              }
              return _buildEmpty(isDark);
            }
            _syncedEmpty = false;
            double totalOutstanding = 0;
            for (final d in docs) {
              totalOutstanding +=
                  (d.data() as Map<String, dynamic>)['outstanding'] as num? ??
                  0;
            }
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: Responsive.contentMaxWidth(context),
                ),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 100.h),
                  children: [
                    _buildSummary(totalOutstanding, symbol, isDark),
                    SizedBox(height: 20.h),
                    Text(
                      AppLocalizations.of(context)!.cards,
                      style: AppType.titleMedium(
                        isDark ? Colors.white : AppColors.lightTextPrimary,
                      ),
                    ),
                    SizedBox(height: 12.h),
                    ...docs.map((d) {
                      final data = d.data() as Map<String, dynamic>;
                      final dueTs = data['dueDate'] as Timestamp?;
                      return _buildCard(
                        id: d.id,
                        name: data['name'] ?? '',
                        limit: (data['limit'] as num?)?.toDouble() ?? 0,
                        outstanding:
                            (data['outstanding'] as num?)?.toDouble() ?? 0,
                        availableBalance:
                            (data['availableBalance'] as num?)?.toDouble() ??
                            (((data['limit'] as num?)?.toDouble() ?? 0) -
                                ((data['outstanding'] as num?)?.toDouble() ??
                                    0)),
                        dueDate: dueTs?.toDate(),
                        symbol: symbol,
                        isDark: isDark,
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSummary(double total, String symbol, bool isDark) {
    return Container(
      padding: EdgeInsets.all(20.w),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.error, AppColors.warning],
        ),
        borderRadius: BorderRadius.circular(20.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context)!.totalOutstanding,
            style: AppType.bodySmall(Colors.white70),
          ),
          SizedBox(height: 8.h),
          Text(
            "$symbol${total.toStringAsFixed(0)}",
            style: AppType.headlineMedium(Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required String id,
    required String name,
    required double limit,
    required double outstanding,
    required double availableBalance,
    required DateTime? dueDate,
    required String symbol,
    required bool isDark,
  }) {
    final usage = limit > 0 ? (outstanding / limit).clamp(0.0, 1.0) : 0.0;
    final formatter = DateFormat('dd MMM');
    return GestureDetector(
      onTap: () => _edit(id, {
        'name': name,
        'limit': limit,
        'outstanding': outstanding,
        'availableBalance': availableBalance,
        'balanceInputMode': 'spent',
        'dueDate': dueDate != null ? Timestamp.fromDate(dueDate) : null,
      }),
      child: Container(
        margin: EdgeInsets.only(bottom: 12.h),
        padding: EdgeInsets.all(16.w),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(color: Colors.red.shade700.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.credit_card,
                  color: Colors.red.shade700,
                  size: 20.sp,
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: Text(
                    name,
                    style: AppType.labelLarge(
                      isDark ? Colors.white : AppColors.lightTextPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline,
                    color: AppColors.error,
                  ),
                  onPressed: () => _delete(id, outstanding),
                  iconSize: 20.sp,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            SizedBox(height: 12.h),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppLocalizations.of(context)!.outstanding,
                      style: AppType.labelSmall(Colors.grey),
                    ),
                    Text(
                      "$symbol${outstanding.toStringAsFixed(0)}",
                      style: AppType.titleMedium(Colors.red.shade700),
                    ),
                  ],
                ),
                if (limit > 0)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        AppLocalizations.of(
                          context,
                        )!.creditCardAvailableBalance,
                        style: const TextStyle(color: Colors.grey),
                      ),
                      Text(
                        "$symbol${availableBalance.toStringAsFixed(0)}",
                        style: AppType.bodyMedium(AppColors.success),
                      ),
                    ],
                  ),
                if (limit > 0)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.limit,
                        style: AppType.labelSmall(Colors.grey),
                      ),
                      Text(
                        "$symbol${limit.toStringAsFixed(0)}",
                        style: AppType.bodyMedium(Colors.grey),
                      ),
                    ],
                  ),
                if (dueDate != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.due,
                        style: AppType.labelSmall(Colors.grey),
                      ),
                      Text(
                        formatter.format(dueDate),
                        style: AppType.bodyMedium(
                          dueDate.isBefore(
                                DateTime.now().add(const Duration(days: 3)),
                              )
                              ? AppColors.error
                              : Colors.grey,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (limit > 0) ...[
              SizedBox(height: 10.h),
              LinearProgressIndicator(
                value: usage,
                backgroundColor: Colors.red.shade100,
                valueColor: AlwaysStoppedAnimation<Color>(
                  usage > 0.8 ? AppColors.error : AppColors.warning,
                ),
                borderRadius: BorderRadius.circular(2.r),
                minHeight: 4.h,
              ),
              SizedBox(height: 4.h),
              Text(
                "${(usage * 100).toStringAsFixed(0)}% used",
                style: AppType.labelSmall(Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.credit_card_off_outlined,
            size: 72.sp,
            color: isDark ? Colors.white24 : AppColors.lightBorder,
          ),
          SizedBox(height: 16.h),
          Text(
            AppLocalizations.of(context)!.creditCardsAdded,
            style: AppType.bodyLarge(
              isDark ? Colors.white54 : AppColors.lightTextSecondary,
            ),
          ),
          SizedBox(height: 8.h),
          Text(
            AppLocalizations.of(context)!.tapTrackCardOutstanding,
            style: AppType.bodySmall(
              isDark ? Colors.white38 : AppColors.lightTextTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool> _confirmDelete(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(AppLocalizations.of(context)!.delete2),
      content: Text(AppLocalizations.of(context)!.removeEntry2),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(AppLocalizations.of(context)!.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text("Delete", style: TextStyle(color: AppColors.error)),
        ),
      ],
    ),
  );
  return result ?? false;
}

class _FieldDef {
  final String label;
  final TextInputType keyboardType;
  const _FieldDef(this.label, this.keyboardType);
}

/// The user-facing reason a credit-card entry was rejected.
String _errorMessage(BuildContext context, CreditCardEntryError error) {
  final l10n = AppLocalizations.of(context)!;
  switch (error) {
    case CreditCardEntryError.missingName:
      return l10n.creditCardErrorName;
    case CreditCardEntryError.missingLimit:
      return l10n.creditCardErrorLimit;
    case CreditCardEntryError.invalidBalance:
      return l10n.creditCardErrorBalance;
    case CreditCardEntryError.saveFailed:
      return l10n.creditCardErrorSaveFailed;
  }
}

class _AddSheet extends StatefulWidget {
  final String title;
  final List<_FieldDef> fields;
  final Map<String, dynamic>? existingData;

  /// Saves the entry. Returns null on success, or the reason the entry was
  /// rejected — the sheet then stays open and shows that reason.
  final Future<CreditCardEntryError?> Function(
    Map<String, String> values,
    Map<String, DateTime?> dateValues,
  )
  onSave;

  const _AddSheet({
    required this.title,
    required this.fields,
    this.existingData,
    required this.onSave,
  });

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  bool _saving = false;
  bool _enterAvailableBalance = false;
  CreditCardEntryError? _error;
  late final List<TextEditingController> _ctrls;
  final _dateValues = <String, DateTime?>{};

  @override
  void initState() {
    super.initState();
    _enterAvailableBalance =
        widget.existingData?['balanceInputMode'] == 'available';
    _ctrls = widget.fields.map((f) {
      final existing = widget.existingData;
      if (existing != null) {
        final key = _fieldKey(f.label);
        if (key == 'dueDate' && existing['dueDate'] is Timestamp) {
          final d = (existing['dueDate'] as Timestamp?)?.toDate();
          if (d == null) return TextEditingController();
          _dateValues[f.label] = d;
          return TextEditingController(
            text: DateFormat('dd MMM yyyy').format(d),
          );
        }
        final raw = existing[key];
        if (raw != null) return TextEditingController(text: raw.toString());
      }
      return TextEditingController();
    }).toList();
  }

  String _fieldKey(String label) {
    if (label == "Card / Bank name") return 'name';
    if (label == "Credit limit") return 'limit';
    if (label == "Outstanding balance") return 'outstanding';
    if (label == "Payment due date (optional)") return 'dueDate';
    return label;
  }

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate(int i) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 60)),
    );
    if (picked != null) {
      if (!mounted) return;
      setState(() {
        _ctrls[i].text = DateFormat('dd MMM yyyy').format(picked);
        _dateValues[widget.fields[i].label] = picked;
      });
    }
  }

  Future<void> _save() async {
    final values = <String, String>{};
    for (int i = 0; i < widget.fields.length; i++) {
      values[widget.fields[i].label] = _ctrls[i].text.trim();
    }
    if (widget.fields.any((f) => f.label == 'Outstanding balance')) {
      values['balanceInputMode'] = _enterAvailableBalance
          ? 'available'
          : 'spent';
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final error = await widget.onSave(values, _dateValues);
      if (!mounted) return;
      // Only close when the entry was actually written. A rejected entry
      // keeps the sheet open with the reason, so the user can fix it
      // instead of watching the card silently disappear.
      if (error != null) {
        setState(() => _error = error);
        return;
      }
      Navigator.pop(context);
    } catch (e) {
      // A FAILED write must be REPORTED: the sheet stays open with the
      // reason instead of leaving a spinner running forever (which looks
      // exactly like a dead Save button).
      if (mounted) setState(() => _error = CreditCardEntryError.saveFailed);
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.all(24.w),
        // SCROLLABLE + CONSTRAINED: the sheet's content (five fields plus the
        // button) can be taller than the space left above the keyboard, so on
        // a small screen the Column overflowed its box. The Save button was
        // then laid out OUTSIDE the sheet, was not hit-testable, and the tap
        // landed on the modal BARRIER — the sheet was dismissed and the entry
        // was silently lost. See `Responsive.scrollableSheetBody`.
        child: Responsive.scrollableSheetBody(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: AppType.titleMedium(
                  isDark ? Colors.white : AppColors.lightTextPrimary,
                ),
              ),
              SizedBox(height: 16.h),
              ...List.generate(widget.fields.length, (i) {
                final f = widget.fields[i];
                final isDate = f.keyboardType == TextInputType.datetime;
                final isBalance = f.label == 'Outstanding balance';
                return Padding(
                  padding: EdgeInsets.only(bottom: 12.h),
                  child: TextField(
                    controller: _ctrls[i],
                    keyboardType: isDate ? TextInputType.text : f.keyboardType,
                    readOnly: isDate,
                    onTap: isDate ? () => _pickDate(i) : null,
                    inputFormatters: f.keyboardType == TextInputType.number
                        ? [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))]
                        : null,
                    style: TextStyle(
                      color: isDark ? Colors.white : AppColors.lightTextPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: isBalance && _enterAvailableBalance
                          ? AppLocalizations.of(
                              context,
                            )!.creditCardAvailableBalance
                          : f.label,
                      labelStyle: TextStyle(
                        color: isDark
                            ? Colors.white54
                            : AppColors.lightTextSecondary,
                      ),
                      filled: true,
                      fillColor: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.04),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                );
              }),
              if (widget.fields.any(
                (f) => f.label == 'Outstanding balance',
              )) ...[
                Text(
                  AppLocalizations.of(context)!.creditCardBalanceInputHint,
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(
                        AppLocalizations.of(context)!.creditCardSpentBalance,
                      ),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(
                        AppLocalizations.of(
                          context,
                        )!.creditCardAvailableBalance,
                      ),
                    ),
                  ],
                  selected: {_enterAvailableBalance},
                  onSelectionChanged: (value) =>
                      setState(() => _enterAvailableBalance = value.first),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 4),
                Text(
                  _errorMessage(context, _error!),
                  key: const ValueKey('credit_card_sheet_error'),
                  style: TextStyle(
                    color: AppColors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              SizedBox(height: 8.h),
              SizedBox(
                width: double.infinity,
                height: 50.h,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14.r),
                    ),
                  ),
                  child: _saving
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text(
                          AppStrings.save,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
