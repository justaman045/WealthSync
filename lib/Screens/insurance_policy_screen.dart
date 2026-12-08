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
import 'package:money_control/Utils/asset_entry_validation.dart';
import 'package:money_control/Utils/wealth_math.dart';
import 'package:money_control/Utils/responsive.dart';

class InsurancePolicyScreen extends StatefulWidget {
  const InsurancePolicyScreen({super.key});

  @override
  State<InsurancePolicyScreen> createState() => _InsurancePolicyScreenState();
}

class _InsurancePolicyScreenState extends State<InsurancePolicyScreen> {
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
        .collection('insurance_policies');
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
        _Sheet(
          title: id != null ? "Edit Policy" : "Add Policy",
          fields: const [
            _FieldDef(
              "Policy name / insurer",
              TextInputType.text,
              required: true,
            ),
            _FieldDef(
              "Type (Life / ULIP / Term / Endowment)",
              TextInputType.text,
            ),
            _FieldDef("Annual premium", TextInputType.number),
            _FieldDef(
              "Sum assured / corpus",
              TextInputType.number,
              required: true,
              isAmount: true,
            ),
            _FieldDef("Maturity date (optional)", TextInputType.datetime),
          ],
          existingData: existingData,
          onSave: (values, dateValues) async {
            final name = values["Policy name / insurer"] ?? '';
            final sumAssured =
                double.tryParse(values["Sum assured / corpus"] ?? '') ?? 0;
            // NO validation here. The sheet validated before calling this, so
            // these are known-good — and a validation guard in the host would
            // be a SILENT rejection: the host returns normally, the sheet pops
            // as if the policy had been created, and NOTHING is written.
            // The sheet's validator is the single decision point.
            final maturityDate = dateValues["Maturity date (optional)"];
            // The sheet is the SINGLE decision point: a guard in the host
            // would be a SILENT rejection (the host returns normally, the
            // sheet pops as if the policy had been created, and NOTHING is
            // written). The write does not need the host to be mounted; only
            // the setState calls do.
            if (mounted) setState(() => _saving = true);
            try {
              final docData = {
                'name': name,
                'type': values["Type (Life / ULIP / Term / Endowment)"] ?? '',
                'annualPremium':
                    double.tryParse(values["Annual premium"] ?? '') ?? 0,
                'sumAssured': sumAssured,
                'maturityDate': maturityDate != null
                    ? Timestamp.fromDate(maturityDate)
                    : null,
              };
              if (id != null) {
                await _col.doc(id).update(docData);
              } else {
                docData['createdAt'] = Timestamp.now();
                await _col.add(docData);
              }
              await _syncTotal();
            } finally {
              if (mounted) setState(() => _saving = false);
            }
          },
        ),
      ),
    );
  }

  Future<void> _delete(String id) async {
    final ok = await _confirm(context);
    if (!ok) return;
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
    for (final d in snap.docs) {
      total += (d.data() as Map<String, dynamic>)['sumAssured'] as num? ?? 0;
    }
    await WealthService.updateAsset('insurance', total);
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
          title: Text(AppLocalizations.of(context)!.insurancePolicies),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        floatingActionButton: _saving
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                onPressed: _add,
                backgroundColor: AppColors.accent,
                icon: const Icon(Icons.add, color: Colors.white),
                label: Text(
                  AppLocalizations.of(context)!.addPolicy,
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
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) WealthService.updateAsset('insurance', 0);
                });
              }
              return _buildEmpty(isDark);
            }
            _syncedEmpty = false;
            double totalCorpus = 0;
            double totalPremium = 0;
            for (final d in docs) {
              final data = d.data() as Map<String, dynamic>;
              totalCorpus += (data['sumAssured'] as num?)?.toDouble() ?? 0;
              totalPremium += (data['annualPremium'] as num?)?.toDouble() ?? 0;
            }
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: Responsive.contentMaxWidth(context),
                ),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 100.h),
                  children: [
                    _buildSummary(totalCorpus, totalPremium, symbol),
                    SizedBox(height: 20.h),
                    Text(
                      AppLocalizations.of(context)!.policies,
                      style: AppType.titleMedium(
                        isDark ? Colors.white : AppColors.lightTextPrimary,
                      ),
                    ),
                    SizedBox(height: 12.h),
                    ...docs.map((d) {
                      final data = d.data() as Map<String, dynamic>;
                      final matTs = data['maturityDate'] as Timestamp?;
                      return _buildCard(
                        id: d.id,
                        name: data['name'] ?? '',
                        type: data['type'] ?? '',
                        premium:
                            (data['annualPremium'] as num?)?.toDouble() ?? 0,
                        sumAssured:
                            (data['sumAssured'] as num?)?.toDouble() ?? 0,
                        maturity: matTs?.toDate(),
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

  Widget _buildSummary(double corpus, double premium, String symbol) {
    return Container(
      padding: EdgeInsets.all(20.w),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.accent, AppColors.primary],
        ),
        borderRadius: BorderRadius.circular(20.r),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _summaryCol("Total Corpus", "$symbol${_compact(corpus)}"),
          _summaryCol("Annual Premium", "$symbol${_compact(premium)}"),
        ],
      ),
    );
  }

  Widget _summaryCol(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(label, style: AppType.bodySmall(Colors.white70)),
        SizedBox(height: 4.h),
        Text(value, style: AppType.titleLarge(Colors.white)),
      ],
    );
  }

  Widget _buildCard({
    required String id,
    required String name,
    required String type,
    required double premium,
    required double sumAssured,
    required DateTime? maturity,
    required String symbol,
    required bool isDark,
  }) {
    return GestureDetector(
      onTap: () => _edit(id, {
        'name': name,
        'type': type,
        'annualPremium': premium,
        'sumAssured': sumAssured,
        'maturityDate': maturity != null ? Timestamp.fromDate(maturity) : null,
      }),
      child: Container(
        margin: EdgeInsets.only(bottom: 12.h),
        padding: EdgeInsets.all(16.w),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.health_and_safety,
                  color: AppColors.accent,
                  size: 20.sp,
                ),
                SizedBox(width: 8.w),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: AppType.labelLarge(
                          isDark ? Colors.white : AppColors.lightTextPrimary,
                        ),
                      ),
                      if (type.isNotEmpty)
                        Text(type, style: AppType.bodySmall(Colors.grey)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline,
                    color: AppColors.error,
                  ),
                  onPressed: () => _delete(id),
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
                _infoCol(
                  "Sum Assured",
                  "$symbol${_compact(sumAssured)}",
                  AppColors.accent,
                  isDark,
                ),
                _infoCol(
                  "Annual Premium",
                  "$symbol${premium.toStringAsFixed(0)}",
                  AppColors.warning,
                  isDark,
                ),
                if (maturity != null)
                  _infoCol(
                    "Matures",
                    DateFormat('MMM yyyy').format(maturity),
                    AppColors.success,
                    isDark,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoCol(String label, String value, Color color, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppType.labelSmall(Colors.grey)),
        Text(value, style: AppType.titleSmall(color)),
      ],
    );
  }

  Widget _buildEmpty(bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.health_and_safety_outlined,
            size: 72.sp,
            color: isDark ? Colors.white24 : AppColors.lightBorder,
          ),
          SizedBox(height: 16.h),
          Text(
            AppLocalizations.of(context)!.policiesAdded,
            style: AppType.bodyLarge(
              isDark ? Colors.white54 : AppColors.lightTextSecondary,
            ),
          ),
          SizedBox(height: 8.h),
          Text(
            AppLocalizations.of(context)!.tapTrackLifeInsuranceULIPs,
            style: AppType.bodySmall(
              isDark ? Colors.white38 : AppColors.lightTextTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

String _compact(double v) => compact(v);

Future<bool> _confirm(BuildContext context) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(AppLocalizations.of(context)!.delete2),
      content: Text(AppLocalizations.of(context)!.removePolicy),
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
  return r ?? false;
}

class _FieldDef {
  final String label;
  final TextInputType type;

  /// Whether the field must be filled in before the sheet can be saved.
  final bool required;

  /// Whether this field is the sheet's AMOUNT field — the one that must hold
  /// a number greater than zero.
  final bool isAmount;

  const _FieldDef(
    this.label,
    this.type, {
    this.required = false,
    this.isAmount = false,
  });
}

class _Sheet extends StatefulWidget {
  final String title;
  final List<_FieldDef> fields;
  final Map<String, dynamic>? existingData;
  final Future<void> Function(
    Map<String, String> values,
    Map<String, DateTime?> dateValues,
  )
  onSave;
  const _Sheet({
    required this.title,
    required this.fields,
    this.existingData,
    required this.onSave,
  });
  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  bool _saving = false;

  /// Why the last save was rejected (null when there is nothing to report).
  ///
  /// The sheet used to validate inside the HOST's `onSave` with a bare
  /// `return`: the host returned normally, the sheet popped as if the
  /// policy had been created, and NOTHING was written. The user watched
  /// their policy vanish with no message at all.
  String? _error;

  late final List<TextEditingController> _ctrls;
  final _dateValues = <String, DateTime?>{};

  @override
  void initState() {
    super.initState();
    _ctrls = widget.fields.map((f) {
      final existing = widget.existingData;
      if (existing != null) {
        final key = _fieldKey(f.label);
        if (key == 'maturityDate' && existing['maturityDate'] is Timestamp) {
          final d = (existing['maturityDate'] as Timestamp?)?.toDate();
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
    if (label == "Policy name / insurer") return 'name';
    if (label == "Type (Life / ULIP / Term / Endowment)") return 'type';
    if (label == "Annual premium") return 'annualPremium';
    if (label == "Sum assured / corpus") return 'sumAssured';
    if (label == "Maturity date (optional)") return 'maturityDate';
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
      initialDate: DateTime.now().add(const Duration(days: 365)),
      firstDate: DateTime(2000),
      lastDate: DateTime(2060),
    );
    if (picked != null) {
      if (!mounted) return;
      setState(() {
        _ctrls[i].text = DateFormat('dd MMM yyyy').format(picked);
        _dateValues[widget.fields[i].label] = picked;
      });
    }
  }

  /// The user-facing reason a save was rejected.
  String _errorMessage(AssetEntryRejection rejection) {
    switch (rejection.error) {
      case AssetEntryError.missingRequiredField:
        return '${AppStrings.assetEntryMissingField}: ${rejection.fieldLabel}';
      case AssetEntryError.invalidAmount:
        return AppStrings.assetEntryInvalidAmount;
    }
  }

  Future<void> _save() async {
    // Validate BEFORE saving.
    //
    // These used to be bare `return`s inside the host's `onSave`: the host
    // returned normally, the sheet popped as if the policy had been
    // created, and NOTHING was written. The user watched their policy
    // vanish with no message at all — a missing field looked exactly like a
    // dead Save button.
    //
    // The rules live in a pure function (`validateAssetEntry`) so a unit
    // test can pin them, and the sheet refuses to close while the entry is
    // invalid.
    final rejection = validateAssetEntry(
      fields: <AssetEntryField>[
        for (var i = 0; i < widget.fields.length; i++)
          AssetEntryField(
            label: widget.fields[i].label,
            required: widget.fields[i].required,
            filled: _ctrls[i].text.trim().isNotEmpty,
          ),
      ],
      amountValid: _amountValue() > 0,
    );
    if (rejection != null) {
      setState(() => _error = _errorMessage(rejection));
      return;
    }

    final values = <String, String>{};
    for (int i = 0; i < widget.fields.length; i++) {
      values[widget.fields[i].label] = _ctrls[i].text.trim();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(values, _dateValues);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      // A FAILED write must be REPORTED: the sheet stays open with the
      // reason instead of leaving a spinner running forever (which looks
      // exactly like a dead Save button).
      if (mounted) setState(() => _error = AppStrings.assetEntrySaveFailed);
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The amount currently typed into the amount field (0 when it holds
  /// something that is not a number).
  double _amountValue() {
    for (var i = 0; i < widget.fields.length; i++) {
      if (!widget.fields[i].isAmount) continue;
      return double.tryParse(_ctrls[i].text.trim()) ?? 0;
    }
    return 0;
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
                final isDate = f.type == TextInputType.datetime;
                return Padding(
                  padding: EdgeInsets.only(bottom: 12.h),
                  child: TextField(
                    controller: _ctrls[i],
                    keyboardType: isDate ? TextInputType.text : f.type,
                    readOnly: isDate,
                    onTap: isDate ? () => _pickDate(i) : null,
                    inputFormatters: f.type == TextInputType.number
                        ? [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))]
                        : null,
                    style: TextStyle(
                      color: isDark ? Colors.white : AppColors.lightTextPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: f.label,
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
              if (_error != null) ...[
                const SizedBox(height: 4),
                Text(
                  _error!,
                  key: const ValueKey('policy_sheet_error'),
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
