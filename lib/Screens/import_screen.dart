import 'package:money_control/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:money_control/Controllers/currency_controller.dart';
import 'package:money_control/Services/import_service.dart';
import 'package:money_control/Services/cache_service.dart';
import 'package:money_control/Components/colors.dart';
import 'package:money_control/Utils/responsive.dart';
import 'package:money_control/Services/error_handler.dart';

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  late ThemeData _cachedTheme;
  List<List<dynamic>>? _csvData;
  List<String> _headers = [];
  bool _isLoading = false;

  // Column Mapping state
  String? _dateColumn;
  String? _amountColumn;
  String? _noteColumn;
  String? _merchantColumn;

  String? _typeColumn;  String? _categoryColumn;
  String? _taxColumn;
  String? _currencyColumn;

  Future<void> _pickFile() async {
    if (mounted) setState(() => _isLoading = true);
    final data = await ImportService.pickAndParseCSV();
    if (!mounted) return;

    if (data != null && data.isNotEmpty) {
      setState(() {
        _csvData = data;
        // Assume first row is headers
        _headers = data[0].map((e) => e.toString()).toList();

        // Auto-detect columns (fuzzy match). A column can only be mapped to
        // ONE field — see ImportService.detectColumns.
        final detected = ImportService.detectColumns(_headers);
        String? headerOf(String field) {
          final index = detected[field];
          if (index == null) return null;
          return _headers[index];
        }

        _dateColumn = headerOf('date');
        _amountColumn = headerOf('amount');
        _noteColumn = headerOf('note');
        _merchantColumn = headerOf('merchant');
        _categoryColumn = headerOf('category');
        // Tax and currency are optional but the app's own CSV export carries
        // both, so a re-import must not silently drop them.
        _taxColumn = headerOf('tax');
        _currencyColumn = headerOf('currency');
        // Direction lives in its own column on most bank/card exports, and
        // those exports keep expenses positive — so this column decides the
        // sign that the amount column no longer carries.
        _typeColumn = headerOf('type');
      });
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _importData() async {
    if (_dateColumn == null || _amountColumn == null) {
      ErrorHandler.showError(
        "Please map at least Date and Amount columns.",
        title: "Missing Data",
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      // Only mapped columns are listed. An unmapped column used to be stored
      // as the index -1, which passed the "index < row.length" guard and made
      // the parser read row[-1] — every row of a statement without a
      // note/merchant/category/type column was then dropped as unreadable.
      final headerMap = <String, int>{
        'date': _headers.indexOf(_dateColumn!),
        'amount': _headers.indexOf(_amountColumn!),
        if (_noteColumn != null) 'note': _headers.indexOf(_noteColumn!),
        if (_merchantColumn != null)
          'merchant': _headers.indexOf(_merchantColumn!),
        if (_categoryColumn != null)
          'category': _headers.indexOf(_categoryColumn!),
        if (_typeColumn != null) 'type': _headers.indexOf(_typeColumn!),
        if (_taxColumn != null) 'tax': _headers.indexOf(_taxColumn!),
        if (_currencyColumn != null)
          'currency': _headers.indexOf(_currencyColumn!),
      };

      final userId = FirebaseAuth.instance.currentUser?.uid;
      final userEmail = FirebaseAuth.instance.currentUser?.email;
      if (userId == null) throw Exception("User not logged in");
      if (userEmail == null) throw Exception("User email not available");

      final result = await ImportService.processCSVData(
        _csvData!,
        headerMap,
        userId,
        currency: CurrencyController.to.currencyCode.value,
      );

      final saved = await ImportService.saveTransactionsToFirestore(
        result.transactions,
        userEmail,
      );

      // Invalidate the transactions cache so the next cold load is fresh.
      LocalCacheService.invalidate('transactions_$userEmail');

      // Success Feedback
      if (mounted) {
        final parsed = result.transactions.length;
        final skipped = result.skipped;
        final String message;
        if (saved > 0) {
          message = "Imported $saved transaction${saved == 1 ? '' : 's'} "
              "successfully${skipped > 0 ? ' ($skipped rows skipped).' : '.'}";
        } else if (parsed > 0) {
          message = "No new transactions added (all rows were duplicates)"
              "${skipped > 0 ? ' $skipped rows skipped.' : '.'}";
        } else {
          message = "No transactions found to import"
              "${skipped > 0 ? ' ($skipped rows skipped).' : '.'}";
        }
        showDialog(
          context: context,
              builder: (dialogContext) {
                final isDark = _cachedTheme.brightness == Brightness.dark;
                return AlertDialog(
                  backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
                  title: Text(
                  AppLocalizations.of(context)!.success,
                  style: TextStyle(color: AppColors.primary),
                ),
                content: Text(
                  message,
                  style: TextStyle(color: isDark ? Colors.white70 : AppColors.lightTextSecondary),
                ),
                actions: [
                  TextButton(
                    child: const Text("OK"),
                    onPressed: () {
                      Navigator.pop(dialogContext); // Close dialog
                      Navigator.pop(context);       // Close screen (outer context)
                    },
                  ),
                ],
                );
          },
        );
      }
    } catch (e) {
      ErrorHandler.showError(e.toString(), title: "Import Failed");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _cachedTheme = Theme.of(context);
    final isDark = _cachedTheme.brightness == Brightness.dark;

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
          title: Text(AppLocalizations.of(context)!.importData),
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_ios_new, color: isDark ? Colors.white : AppColors.lightTextPrimary),
            onPressed: () => Navigator.pop(context),
          ),
          titleTextStyle: AppType.titleMedium(isDark ? Colors.white : AppColors.lightTextPrimary),
        ),
        body: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              )
            : SingleChildScrollView(
                padding: EdgeInsets.all(20.w),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: Responsive.contentMaxWidth(context)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStepHeader("1. Select File", Icons.attach_file),
                    SizedBox(height: 10.h),

                    _buildNavCard(
                      title: _csvData == null
                          ? "Tap to Upload CSV"
                          : "File Selected: ${_csvData!.length - 1} rows",
                      icon: Icons.upload_file,
                      onTap: _pickFile,
                      isHighlight: _csvData == null,
                    ),

                    if (_csvData != null) ...[
                      SizedBox(height: 30.h),
                      _buildStepHeader("2. Map Columns", Icons.low_priority),
                      Center(
                        child: Text(
                          AppLocalizations.of(context)!.matchCSVHeadersAppFields,
                          style: AppType.bodySmall(isDark ? Colors.white38 : AppColors.lightTextSecondary),
                        ),
                      ),
                      SizedBox(height: 15.h),

                      _buildMappingDropdown(
                        "Date Column *",
                        _dateColumn,
                        (val) => setState(() => _dateColumn = val),
                      ),
                      _buildMappingDropdown(
                        "Amount Column *",
                        _amountColumn,
                        (val) => setState(() => _amountColumn = val),
                      ),
                      _buildMappingDropdown(
                        "Description/Note",
                        _noteColumn,
                        (val) => setState(() => _noteColumn = val),
                      ),
                      _buildMappingDropdown(
                        "Merchant/Vendor",
                        _merchantColumn,
                        (val) => setState(() => _merchantColumn = val),
                      ),
                      _buildMappingDropdown(
                        "Category",
                        _categoryColumn,
                        (val) => setState(() => _categoryColumn = val),
                      ),

                      SizedBox(height: 40.h),
                      _buildGradientButton("IMPORT DATA", _importData),

                      SizedBox(height: 20.h),
                      Center(
                        child: Text(
                          AppLocalizations.of(context)!.previewingFirst5Rows,
                          style: AppType.titleSmall(isDark ? Colors.white54 : AppColors.lightTextPrimary),
                        ),
                      ),
                      SizedBox(height: 10.h),
                      _buildPreviewTable(),
                    ],
                  ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildStepHeader(String title, IconData icon) {
    final isDark = _cachedTheme.brightness == Brightness.dark;
    return Row(
      children: [
        Icon(icon, color: AppColors.primary, size: 18.sp),
        SizedBox(width: 8.w),
        Text(
          title,
          style: AppType.titleMedium(isDark ? Colors.white : AppColors.lightTextPrimary),
        ),
      ],
    );
  }

  Widget _buildNavCard({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
    bool isHighlight = false,
  }) {
    final isDark = _cachedTheme.brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 20.h, horizontal: 20.w),
        decoration: BoxDecoration(
          color: isHighlight
              ? AppColors.primary.withValues(alpha: 0.1)
              : isDark ? Colors.white.withValues(alpha: 0.05) : AppColors.lightSurfaceCard,
          borderRadius: BorderRadius.circular(20.r),
          border: Border.all(
            color: isHighlight
                ? AppColors.primary
                : isDark ? Colors.white.withValues(alpha: 0.1) : AppColors.lightBorder.withValues(alpha: 0.5),
            width: isHighlight ? 1.5 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: isHighlight ? AppColors.primary : (isDark ? Colors.white70 : AppColors.lightTextSecondary),
              size: 30.sp,
            ),
            SizedBox(height: 10.h),
            Text(
              title,
              style: TextStyle(
                color: isHighlight ? AppColors.primary : (isDark ? Colors.white70 : AppColors.lightTextSecondary),
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMappingDropdown(
    String label,
    String? value,
    Function(String?) onChanged,
  ) {
    final isDark = _cachedTheme.brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(bottom: 12.h),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 4.h),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.05) : AppColors.lightSurfaceCard,
          borderRadius: BorderRadius.circular(12.r),
          border: Border.all(color: isDark ? Colors.white.withValues(alpha: 0.1) : AppColors.lightBorder.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: AppType.bodyMedium(isDark ? Colors.white70 : AppColors.lightTextSecondary),
            ),
            DropdownButton<String>(
              value: _headers.contains(value) ? value : null,
              dropdownColor: isDark ? AppColors.darkSurface : AppColors.lightSurface,
              icon: const Icon(Icons.arrow_drop_down, color: AppColors.primary),
              underline: const SizedBox(),
              hint: Text(
                AppLocalizations.of(context)!.selectColumn,
                style: AppType.bodySmall(isDark ? Colors.white24 : AppColors.lightTextSecondary),
              ),
              style: AppType.bodyMedium(isDark ? Colors.white : AppColors.lightTextPrimary),
              items: _headers
                  .map((h) => DropdownMenuItem(value: h, child: Text(h)))
                  .toList(),
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGradientButton(String text, VoidCallback onPressed) {
    return Container(
      width: double.infinity,
      height: 55.h,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryPress],
        ),
        borderRadius: BorderRadius.circular(30.r),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.3),
            blurRadius: 15.w,
            offset: Offset(0, 5.w),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30.r),
          ),
        ),
        child: Text(
          text,
          style: AppType.titleMedium(Colors.white),
        ),
      ),
    );
  }

  Widget _buildPreviewTable() {
    if (_csvData == null || _csvData!.isEmpty) return const SizedBox();

    final isDark = _cachedTheme.brightness == Brightness.dark;

    // Show top 5 rows
    final previewRows = _csvData!.take(6).toList();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingTextStyle: AppType.labelMedium(AppColors.primary),
        dataTextStyle: AppType.bodySmall(isDark ? Colors.white70 : AppColors.lightTextSecondary),
        border: TableBorder.all(color: isDark ? Colors.white10 : AppColors.lightBorder.withValues(alpha: 0.5)),
        columns: _headers.map((h) => DataColumn(label: Text(h))).toList(),
        rows: previewRows.skip(1).map((row) {
          return DataRow(
            cells: row
                .map(
                  (cell) => DataCell(
                    Text(
                      cell.toString().substring(
                        0,
                        cell.toString().length > 20
                            ? 20
                            : cell.toString().length,
                      ),
                    ),
                  ),
                )
                .toList(),
          );
        }).toList(),
      ),
    );
  }
}
