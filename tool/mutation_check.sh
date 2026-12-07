#!/usr/bin/env bash
# Mutation check: break one behaviour at a time and confirm the test that
# pins it fails. A test that passes with the behaviour broken is vacuous.
set -u
export PATH="$HOME/.sdks/flutter/bin:$PATH"
cd /home/athena/Development/WealthSync || exit 1

PASS=0
FAIL=0

# Every mutated file is restored from a backup, even if the run is
# interrupted — a half-mutated working tree is worse than no check at all.
BACKUPS=()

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
  backup="$(mktemp /tmp/opencode/mut.XXXXXX)"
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
mutate "a target under the floating nav bar is treated as reachable" \
  "integration_test/reachability.dart" \
  "      if (coverTop != null && rect.center.dy > coverTop) return false;" \
  "      // mutated: the overlay no longer excludes its covered band" \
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

echo
echo "mutation checks: $PASS proved, $FAIL vacuous"
[ "$FAIL" -eq 0 ]
