#!/usr/bin/env bash
# Mutation check: break one behaviour at a time and confirm the test that
# pins it fails. A test that passes with the behaviour broken is vacuous.
set -u
# The repository root is derived from this script's own location, so the
# check runs the same whether it is invoked from the developer's checkout or
# from CI's runner workspace (`/home/runner/work/<repo>/<repo>`).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 1
# Flutter is already on PATH in CI (the setup action installs it); this only
# helps a local shell where it is not.
export PATH="$HOME/.sdks/flutter/bin:$PATH"

PASS=0
FAIL=0

# Every mutated file is restored from a backup, even if the run is
# interrupted — a half-mutated working tree is worse than no check at all.
BACKUPS=()

# The backup directory must EXIST — `mktemp` does not create it, and a
# missing directory made every mutation fail before it started.
BACKUP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ws-mutation.XXXXXX")" || exit 1

restore_all() {
  local i
  for (( i=${#BACKUPS[@]}-1; i>=0; i-- )); do
    local entry="${BACKUPS[$i]}"
    cp "${entry%%::*}" "${entry##*::}" 2>/dev/null || true
  done
}
trap restore_all EXIT INT TERM

mutate() {
  local label="$1" file="$2" from="$3" to="$4" test_file="$5"
  local backup
  backup="$(mktemp "$BACKUP_DIR/mut.XXXXXX")"
  cp "$file" "$backup"
  BACKUPS+=("$file::$backup")

  python3 - "$file" "$from" "$to" <<'PY'
import sys
path, frm, to = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path).read()
if frm not in s:
    sys.exit(3)
open(path, 'w').write(s.replace(frm, to, 1))
PY
  if [ $? -ne 0 ]; then
    echo "SKIP  $label — pattern not found in $file"
    cp "$backup" "$file"
    rm -f "$backup"
    return
  fi

  out="$(flutter test "$test_file" 2>&1 | tail -30)"
  cp "$backup" "$file"
  rm -f "$backup"
  BACKUPS=("${BACKUPS[@]/$file::$backup}")

  if echo "$out" | grep -qE "All tests passed"; then
    echo "VACUOUS  $label — $test_file still passed with the behaviour broken"
    FAIL=$((FAIL + 1))
  else
    echo "OK       $label — $test_file failed as expected"
    PASS=$((PASS + 1))
  fi
}

# ── Budget alert thresholds ────────────────────────────────────────────────
mutate "budget warning threshold 0.9 -> 0.8" \
  "lib/Services/budget_service.dart" \
  "static const double warningThreshold = 0.9;" \
  "static const double warningThreshold = 0.8;" \
  "test/budget_service_test.dart"

# ── Notification channel mute ──────────────────────────────────────────────
mutate "notification channel check removed" \
  "lib/Services/notification_service.dart" \
  "      !featureHidden && masterEnabled && channelEnabled;" \
  "      !featureHidden && masterEnabled;" \
  "test/notification_service_test.dart"

# ── Tax summary basis ──────────────────────────────────────────────────────
mutate "tax summary spend uses the raw amount instead of netExpense" \
  "lib/Utils/tax_summary.dart" \
  "        spend: (existing?.spend ?? 0) + tx.netExpense," \
  "        spend: (existing?.spend ?? 0) + tx.amount.abs()," \
  "test/export_service_test.dart"

mutate "tax summary income uses the gross amount instead of netIncome" \
  "lib/Utils/tax_summary.dart" \
  "      totalIncome += tx.netIncome;" \
  "      totalIncome += tx.amount.abs();" \
  "test/export_service_test.dart"

# ── Geo lookup order ───────────────────────────────────────────────────────
mutate "geo lookup drops the city table" \
  "lib/Services/geo_service.dart" \
  "    final cityKey = city.toLowerCase().trim();
    if (cityKey.isNotEmpty && _cityIncome.containsKey(cityKey)) {
      return _cityIncome[cityKey]!;
    }

    // 3. Partial city match
    if (cityKey.isNotEmpty) {
      for (final entry in _cityIncome.entries) {
        if (cityKey.contains(entry.key) || entry.key.contains(cityKey)) {
          return entry.value;
        }
      }
    }" \
  "    final cityKey = city.toLowerCase().trim();" \
  "test/geo_service_test.dart"

# ── Recurring date clamping ────────────────────────────────────────────────
mutate "recurring monthly advance no longer clamps to the month end" \
  "lib/Services/recurring_service.dart" \
  "  return DateTime(targetYear, targetMonth, date.day.clamp(1, lastDay));" \
  "  return DateTime(targetYear, targetMonth, date.day);" \
  "test/recurring_service_test.dart"

mutate "recurring advance uses the stored due date, not the reference" \
  "lib/Services/recurring_service.dart" \
  "    final d = referenceDate ?? payment.nextDueDate;" \
  "    final d = payment.nextDueDate;" \
  "test/recurring_service_test.dart"

# ── Emergency fund target ──────────────────────────────────────────────────
mutate "emergency fund target is 3x income instead of 6x" \
  "lib/Services/emergency_fund_service.dart" \
  "    return result.expectedIncome * 6.0;" \
  "    return result.expectedIncome * 3.0;" \
  "test/emergency_fund_service_test.dart"

mutate "emergency fund target is 0 when signed out" \
  "lib/Services/emergency_fund_service.dart" \
  "    if (uid == null) return 0.0;" \
  "    if (uid == null) return 1.0;" \
  "test/emergency_fund_service_test.dart"

# ── Wealth asset registry ──────────────────────────────────────────────────
mutate "the insurance sum assured counts as an asset" \
  "lib/Models/wealth_data.dart" \
  "      bonds +
      foreignStocks +" \
  "      bonds +
      insurance +
      foreignStocks +" \
  "test/wealth_asset_registry_test.dart"

mutate "liabilities count towards the allocation" \
  "lib/Config/wealth_asset_registry.dart" \
  "  bool get includedInAllocation => !isLiability && !coverageStyle;" \
  "  bool get includedInAllocation => !coverageStyle;" \
  "test/wealth_asset_registry_test.dart"

# ── Offline queue ──────────────────────────────────────────────────────────
mutate "a corrupt offline queue crashes instead of reading empty" \
  "lib/Services/offline_queue.dart" \
  "    } catch (e) {
      debugPrint('Offline queue JSON decode error: \$e');
      await _writeData('[]');
      return [];
    }" \
  "    } catch (e) {
      rethrow;
    }" \
  "test/offline_queue_test.dart"

mutate "a non-map row in the offline queue is fatal" \
  "lib/Services/offline_queue.dart" \
  "      if (e is! Map) return <String, dynamic>{};" \
  "      if (e is! Map) throw ArgumentError('bad row');" \
  "test/offline_queue_test.dart"

# ── Audit service ──────────────────────────────────────────────────────────
mutate "duplicate detection matches on the magnitude, not the sign" \
  "lib/Services/audit_service.dart" \
  "tx.amount.toStringAsFixed(2)}" \
  "tx.amount.abs().toStringAsFixed(2)}" \
  "test/audit_service_test.dart"

# ── Challenge presets ──────────────────────────────────────────────────────
mutate "a no-spend preset loses its category" \
  "lib/data/challenge_presets.dart" \
  "    trackedCategory: 'Food'," \
  "    trackedCategory: null," \
  "test/challenge_presets_test.dart"

# ── Architecture contracts ─────────────────────────────────────────────────
mutate "the IAP handle becomes eager" \
  "lib/Services/iap_service.dart" \
  "  late final InAppPurchase _iap = InAppPurchase.instance;" \
  "  final InAppPurchase _iap = InAppPurchase.instance;" \
  "test/architecture_contract_test.dart"

mutate "the analytics controller is registered before the profile controller" \
  "lib/main.dart" \
  "        if (!Get.isRegistered<ProfileController>()) {
          Get.put(ProfileController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<AnalyticsController>()) {
          Get.put(AnalyticsController(), permanent: true);
        }" \
  "        if (!Get.isRegistered<AnalyticsController>()) {
          Get.put(AnalyticsController(), permanent: true);
        }
        if (kIsWeb) await Future.delayed(const Duration(milliseconds: 500));
        if (authStale()) return;
        if (!Get.isRegistered<ProfileController>()) {
          Get.put(ProfileController(), permanent: true);
        }" \
  "test/architecture_contract_test.dart"

# ── Seam hygiene ───────────────────────────────────────────────────────────
mutate "the offline queue seam is never reset" \
  "test/offline_queue_test.dart" \
  "  tearDown(OfflineQueueService.resetForTest);" \
  "  // tearDown removed" \
  "test/test_seam_hygiene_test.dart"

# ── Responsive grid ────────────────────────────────────────────────────────
mutate "the grid drops to one column on a phone" \
  "lib/Utils/responsive.dart" \
  "    if (width >= 1200) return 4;
    if (width >= 900) return 3;
    return 2;" \
  "    if (width >= 1200) return 4;
    if (width >= 900) return 3;
    return 1;" \
  "test/ui_helpers_test.dart"

# ── Credit-card entry validation ───────────────────────────────────────────
# The credit-card sheet used to close as if the card had been created while
# the save was rejected, so these two checks are what keep the validation
# alive: drop either one and the sheet silently loses the entry again.
mutate "a credit card without a limit is accepted" \
  "lib/Utils/liability_engine.dart" \
  "  if (limit <= 0) return CreditCardEntryError.missingLimit;" \
  "  if (limit < 0) return CreditCardEntryError.missingLimit;" \
  "test/liability_engine_test.dart"

mutate "a credit card without a name is accepted" \
  "lib/Utils/liability_engine.dart" \
  "  if (name.trim().isEmpty) return CreditCardEntryError.missingName;" \
  "  if (name.trim().isEmpty && name.trim().length > 5) return CreditCardEntryError.missingName;" \
  "test/liability_engine_test.dart"

# ── Generic asset entry validation ──────────────────────────────────────────
# The generic wealth-asset sheet used to validate with bare `return`s: it
# stayed open and NOTHING happened, so a missing required field looked like a
# dead Save button. These two checks keep the rejection alive.
mutate "an asset entry with a missing required field is accepted" \
  "lib/Utils/asset_entry_validation.dart" \
  "    if (!f.filled) {" \
  "    if (false) {" \
  "test/asset_entry_validation_test.dart"

mutate "an asset entry with an invalid amount is accepted" \
  "lib/Utils/asset_entry_validation.dart" \
  "  if (!amountValid) {" \
  "  if (false) {" \
  "test/asset_entry_validation_test.dart"

# ── The one transaction-role resolver ───────────────────────────────────────
# "A self-transfer is neither income nor spending" had been implemented in the
# Home card and the Forecast screen but NOT in the Analytics screen or the tax
# summary, which used two independent `if`s and counted such a row as income
# AND as spending at the same time. These checks keep the one resolver and its
# wiring honest.
mutate "a self-transfer is classified as an expense" \
  "lib/Utils/transaction_role.dart" \
  "  if (isSender && isRecipient) return TransactionRole.selfTransfer;" \
  "  if (isSender && isRecipient) return TransactionRole.expense;" \
  "test/export_service_test.dart"

mutate "the tax summary counts a self-transfer as income and spend" \
  "lib/Utils/tax_summary.dart" \
  "    if (role == TransactionRole.none ||
        role == TransactionRole.selfTransfer) {
      continue;
    }
    final isExpense = role == TransactionRole.expense;
    final isIncome = role == TransactionRole.income;" \
  "    if (role == TransactionRole.none) {
      continue;
    }
    final isExpense = role == TransactionRole.expense ||
        role == TransactionRole.selfTransfer;
    final isIncome = role == TransactionRole.income ||
        role == TransactionRole.selfTransfer;" \
  "test/export_service_test.dart"

mutate "a self-transfer is classified as income" \
  "lib/Utils/transaction_role.dart" \
  "  if (isSender && isRecipient) return TransactionRole.selfTransfer;" \
  "  if (isSender && isRecipient) return TransactionRole.income;" \
  "test/transaction_role_test.dart"

mutate "an empty uid is treated as a real id" \
  "lib/Utils/transaction_role.dart" \
  "  if (uid.isEmpty) return TransactionRole.none;" \
  "  if (false) return TransactionRole.none;" \
  "test/transaction_role_test.dart"

mutate "the Audit screen audits a self-transfer's amount" \
  "lib/Services/audit_service.dart" \
  "      if (role == TransactionRole.selfTransfer) continue;" \
  "      if (false) continue;" \
  "test/transaction_role_test.dart"

mutate "the daily-limit split counts a self-transfer as spending" \
  "lib/Utils/spending_filter.dart" \
  "    isExpenseForUser(tx, uid) &&" \
  "    tx.senderId == uid &&" \
  "test/transaction_role_test.dart"

mutate "the expected-income planner counts a self-transfer as income" \
  "lib/Utils/wealth_math.dart" \
  "  if (role != TransactionRole.income) return false;" \
  "  if (role == TransactionRole.none) return false;" \
  "test/transaction_role_test.dart"

# ── The Analytics screen's filtered cache ───────────────────────────────────
# The screen cached the filtered transaction list and only dropped the cache
# when a FILTER changed — never when the transaction list itself changed. The
# totals therefore froze at the values from the screen's first build, which is
# exactly what the E2E suite saw (income showed a new credit, expenses stayed
# at zero, so the expense breakdown chart never rendered).
mutate "the Analytics screen keeps a stale filtered cache" \
  "lib/Screens/analytics.dart" \
  "      _filteredCache = null;
      if (mounted) setState(() {});" \
  "      if (mounted) setState(() {});" \
  "test/analytics_filter_cache_test.dart"

# ── The E2E reachability band ───────────────────────────────────────────────
# The bottom nav is a FLOATING OVERLAY: the body scrolls BEHIND it, so a
# target under the pill is covered by it and the tap lands on the nav. The
# old plain `size.height - margin` band let such a target through — the CI
# screenshot showed "Outstanding" sitting under the nav pill.
#
# The exemption for the overlay's OWN children is just as important: the nav
# tab icons live inside the pill, and `tapNavTab` taps exactly those.
#
# The overlay exclusion is GEOMETRIC: the pill's background only absorbs a
# tap over its rounded rectangle, so the hit test cannot see the corner
# arcs or the margin strip around it. Without the geometric check a target
# in one of those transparent regions would be reported as "tappable" while
# the user sees the pill sitting on top of it.
mutate "a target under the floating nav bar is treated as reachable" \
  "integration_test/reachability.dart" \
  "    return tester.getRect(finder.first).center.dy > coverTop;" \
  "    return false;" \
  "test/e2e_reachability_test.dart"

mutate "the floating nav bar covers its own tab icons" \
  "integration_test/reachability.dart" \
  "    if (isWithinElement(targetEl, overlayEl)) return null;" \
  "    // mutated: the overlay's own children are no longer exempt" \
  "test/e2e_reachability_test.dart"

mutate "the floating nav bar covers a bottom sheet's fields" \
  "integration_test/reachability.dart" \
  "    if (ModalRoute.of(targetEl) != ModalRoute.of(overlayEl)) return null;" \
  "    // mutated: the modal-route exemption is gone" \
  "test/e2e_reachability_test.dart"

# The overlay check REPLACED the plain bottom bound, and on a screen with no
# nav bar (every PUSHED screen) that left the bottom bound gone entirely: a
# target 1300 px down the settings list was called "reachable", the scroll
# helper returned without scrolling, and the tap landed on nothing. The
# misc-settings E2E failed on CI with exactly that symptom.
mutate "a target below the view is treated as reachable" \
  "integration_test/reachability.dart" \
  "    if (rect.center.dy > size.height) return false;" \
  "    // mutated: the view bound is gone" \
  "test/e2e_reachability_test.dart"

# The geometric band says "on screen"; the hit test says "a tap would reach
# it". A target that is painted over is on screen but NOT tappable.
mutate "a covered target is treated as reachable" \
  "integration_test/reachability.dart" \
  "  if (!isHitTestable(tester, finder)) return false;" \
  "  // mutated: the hit test no longer excludes a covered target" \
  "test/e2e_reachability_test.dart"

mutate "the hit test always says the tap arrives" \
  "integration_test/reachability.dart" \
  "    return result.path.any(
      (entry) => isRenderObjectAncestorOfTarget(box, entry.target),
    );" \
  "    return true;" \
  "test/e2e_reachability_test.dart"

# A bottom sheet is dismissed by a DOWNWARD drag. The scroll helper must not
# drag a sheet down — that loses whatever was typed into it.
mutate "a bottom sheet is treated as a normal screen" \
  "integration_test/reachability.dart" \
  "    return find
        .byType(BottomSheet)
        .evaluate()
        .any((sheet) => isWithinElement(element, sheet));" \
  "    return false;" \
  "test/e2e_reachability_test.dart"

# ── The typed wealth-asset sheets ──────────────────────────────────────────
# The property / vehicle / policy sheets validated inside the HOST's `onSave`
# with a bare `return`: the host returned normally, the sheet popped as if the
# entry had been created, and NOTHING was written. The user watched their
# asset vanish with no message at all.
mutate "a property without a name is accepted" \
  "lib/Screens/real_estate_detail_screen.dart" \
  "            _FieldDef(
              \"Property name / description\",
              TextInputType.text,
              required: true,
            )," \
  "            _FieldDef(
              \"Property name / description\",
              TextInputType.text,
              required: false,
            )," \
  "test/asset_sheet_validation_test.dart"

mutate "a property with a zero market value is accepted" \
  "lib/Screens/real_estate_detail_screen.dart" \
  "            _FieldDef(
              \"Current market value\",
              TextInputType.number,
              required: true,
              isAmount: true,
            )," \
  "            _FieldDef(
              \"Current market value\",
              TextInputType.number,
              required: false,
              isAmount: false,
            )," \
  "test/asset_sheet_validation_test.dart"

mutate "the property sheet closes on a rejected entry" \
  "lib/Screens/real_estate_detail_screen.dart" \
  "    if (rejection != null) {
      setState(() => _error = _errorMessage(rejection));
      return;
    }" \
  "    if (rejection != null) {
      setState(() => _error = _errorMessage(rejection));
    }" \
  "test/asset_sheet_validation_test.dart"

mutate "a vehicle without a make is accepted" \
  "lib/Screens/vehicle_detail_screen.dart" \
  "            _FieldDef(
              \"Make (e.g. Maruti, Honda)\",
              TextInputType.text,
              required: true,
            )," \
  "            _FieldDef(
              \"Make (e.g. Maruti, Honda)\",
              TextInputType.text,
              required: false,
            )," \
  "test/asset_sheet_validation_test.dart"

mutate "a policy without a name is accepted" \
  "lib/Screens/insurance_policy_screen.dart" \
  "            _FieldDef(
              \"Policy name / insurer\",
              TextInputType.text,
              required: true,
            )," \
  "            _FieldDef(
              \"Policy name / insurer\",
              TextInputType.text,
              required: false,
            )," \
  "test/asset_sheet_validation_test.dart"

mutate "a policy with a zero sum assured is accepted" \
  "lib/Screens/insurance_policy_screen.dart" \
  "            _FieldDef(
              \"Sum assured / corpus\",
              TextInputType.number,
              required: true,
              isAmount: true,
            )," \
  "            _FieldDef(
              \"Sum assured / corpus\",
              TextInputType.number,
              required: false,
              isAmount: false,
            )," \
  "test/asset_sheet_validation_test.dart"

mutate "the host rejects a property entry silently again" \
  "lib/Screens/real_estate_detail_screen.dart" \
  "            if (mounted) setState(() => _saving = true);
            try {
              final docData = {" \
  "            if (name.isEmpty || currentValue <= 0) return;
            if (mounted) setState(() => _saving = true);
            try {
              final docData = {" \
  "test/asset_sheet_validation_test.dart"

# ── The sheet body must stay reachable ──────────────────────────────────────
# A bottom sheet is sized by its CONTENT. When the content is taller than the
# space left above the keyboard, the Save button is laid out OUTSIDE the
# sheet's box, is not hit-testable, and the tap lands on the modal BARRIER —
# which dismisses the sheet. The entry is never written.
mutate "the sheet body is no longer constrained to the available space" \
  "lib/Utils/responsive.dart" \
  "    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: available),
      child: SingleChildScrollView(child: child),
    );" \
  "    return child;" \
  "test/asset_sheet_scrollability_test.dart"

mutate "the sheet body is no longer scrollable" \
  "lib/Utils/responsive.dart" \
  "    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: available),
      child: SingleChildScrollView(child: child),
    );" \
  "    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: available),
      child: child,
    );" \
  "test/asset_sheet_scrollability_test.dart"

mutate "a wealth-asset sheet stops using the constrained body" \
  "lib/Screens/asset_detail_screen.dart" \
  "        child: Responsive.scrollableSheetBody(" \
  "        child: SingleChildScrollView(
            child: Column(" \
  "test/asset_sheet_scrollability_test.dart"

mutate "the property sheet stops using the constrained body" \
  "lib/Screens/real_estate_detail_screen.dart" \
  "        child: Responsive.scrollableSheetBody(" \
  "        child: SingleChildScrollView(
            child: Column(" \
  "test/asset_sheet_scrollability_test.dart"

mutate "the vehicle sheet stops using the constrained body" \
  "lib/Screens/vehicle_detail_screen.dart" \
  "        child: Responsive.scrollableSheetBody(" \
  "        child: SingleChildScrollView(
            child: Column(" \
  "test/asset_sheet_scrollability_test.dart"

mutate "the policy sheet stops using the constrained body" \
  "lib/Screens/insurance_policy_screen.dart" \
  "        child: Responsive.scrollableSheetBody(" \
  "        child: SingleChildScrollView(
            child: Column(" \
  "test/asset_sheet_scrollability_test.dart"

mutate "the credit-card sheet stops using the constrained body" \
  "lib/Screens/credit_card_detail_screen.dart" \
  "        child: Responsive.scrollableSheetBody(" \
  "        child: SingleChildScrollView(
            child: Column(" \
  "test/asset_sheet_scrollability_test.dart"

# ── A failed write must be REPORTED ─────────────────────────────────────────
# The sheet used to leave the spinner running (or close as if the entry had
# been created), so a failed save was indistinguishable from a dead button.
mutate "a failed asset write is swallowed" \
  "lib/Screens/asset_detail_screen.dart" \
  "    } catch (e) {
      // A FAILED write must be REPORTED: the sheet stays open with the
      // reason instead of leaving a spinner running forever (which looks
      // exactly like a dead Save button).
      if (mounted) setState(() => _error = AppStrings.assetEntrySaveFailed);
      return;
    } finally {" \
  "    } finally {" \
  "test/asset_sheet_validation_test.dart"

mutate "the generic asset host drops the write silently again" \
  "lib/Screens/asset_detail_screen.dart" \
  "            if (mounted) setState(() => _saving = true);
            try {
              if (id != null) {" \
  "            if (!mounted) return;
            setState(() => _saving = true);
            try {
              if (id != null) {" \
  "test/asset_sheet_validation_test.dart"

# ── The remaining silent-rejection forms ────────────────────────────────────
mutate "the category dialog swallows an empty name again" \
  "lib/Screens/category_management.dart" \
  "                if (_nameController.text.trim().isEmpty) {
                  setState(() => _error = AppStrings.categoryNameRequired);
                  return;
                }" \
  "                if (_nameController.text.trim().isEmpty) return;" \
  "test/form_rejection_reporting_test.dart"

mutate "the auto-tag keyword dialog swallows an empty keyword again" \
  "lib/Screens/auto_tag_rules_screen.dart" \
  "                if (kw.isEmpty) {
                  setDialogState(() => error = AppStrings.keywordRequired);
                  return;
                }" \
  "                if (kw.isEmpty) return;" \
  "test/form_rejection_reporting_test.dart"

mutate "the auto-tag category dialog swallows an empty name again" \
  "lib/Screens/auto_tag_rules_screen.dart" \
  "                if (name.isEmpty) {
                  setDialogState(() => error = AppStrings.categoryNameRequired);
                  return;
                }" \
  "                if (name.isEmpty) return;" \
  "test/form_rejection_reporting_test.dart"

mutate "the transaction editor swallows an empty category name again" \
  "lib/Screens/edit_transaction.dart" \
  "                          if (text.isEmpty) {
                            setDialogState(
                              () => error = AppStrings.categoryNameRequired,
                            );
                            return;
                          }" \
  "                          if (text.isEmpty) return;" \
  "test/form_rejection_reporting_test.dart"

mutate "the custom-challenge sheet swallows an empty name again" \
  "lib/Screens/savings_challenges_screen.dart" \
  "    if (_nameCtrl.text.trim().isEmpty) {
      setState(() => _error = AppStrings.challengeNameRequired);
      return;
    }" \
  "    if (_nameCtrl.text.trim().isEmpty) return;" \
  "test/form_rejection_reporting_test.dart"

echo
echo "mutation checks: $PASS proved, $FAIL vacuous"
[ "$FAIL" -eq 0 ]
