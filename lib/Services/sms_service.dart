import 'package:money_control/Platform/sms_platform.dart';
import 'dart:convert';
import 'dart:developer';
import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:money_control/Platform/permission_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:money_control/Repositories/category_rules_repository.dart';
import 'package:money_control/Models/transaction.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:money_control/Utils/wealth_math.dart';

class SmsTransaction {
  final String sender;
  final String body;
  final DateTime date;
  final double amount;
  final String merchant;
  final bool isDebit; // true for Debit, false for Credit
  final String category;

  SmsTransaction({
    required this.sender,
    required this.body,
    required this.date,
    required this.amount,
    this.merchant = 'Unknown',
    required this.isDebit,
    this.category = 'Uncategorized',
  });
}

class SmsService {
  final SmsQuery? _query = kIsWeb ? null : SmsQuery();
  final CategoryRulesRepository _rulesRepository = CategoryRulesRepository();

  static Map<String, List<String>> _currentRules = Map.of(defaultRules);
  static bool _rulesLoaded = false;

  /// Exposes the currently merged rule set (defaults + user + learned rules)
  /// so background workers can parse with the same rules as the foreground.
  static Map<String, List<String>> get currentRules => _currentRules;

  // Merchant → category corrections learned from user edits (loaded on initRules)
  static Map<String, String> _correctionCache = {};
  static bool _correctionCacheLoaded = false;

  /// Add a single correction to the in-memory cache (no persistence).
  /// Callers should persist via [CategoryService.recordCorrection] separately.
  static void addCorrection(String merchant, String category) {
    _correctionCache[merchant.trim().toLowerCase()] = category;
  }

  /// Persist a keyword rule to SharedPreferences (in-memory rules are updated
  /// on the next [initRules] call; the correction cache covers instant feedback).
  /// Used by [CategoryService] when auto-promoting a correction to a keyword rule.
  static Future<void> addKeywordRule(String category, String keyword) async {
    final key = keyword.trim().toLowerCase();
    if (key.isEmpty) return;
    final existing = await loadUserCustomRules();
    existing[category] = [...(existing[category] ?? []), key];
    await saveUserCustomRules(existing);
  }

  /// Suggest a category for a merchant name (used by CSV import).
  /// Loads caches if needed, then runs through keyword rules → correction cache → history cache.
  static Future<String> suggestCategory(String merchant) async {
    await loadCorrectionCache();
    if (!_historyLoaded) await buildHistoryCache();
    return _getCategoryStatic(merchant, '', _currentRules);
  }

  /// The categories of [rows] that must trigger a budget check after an
  /// import.
  ///
  /// Only expenses count: a credit is money coming IN and can never push a
  /// category over its *spending* budget.
  ///
  /// [SmsTransaction.amount] is UNSIGNED — the direction lives in `isDebit`
  /// and is only applied to the sign at write time. Filtering on
  /// `amount < 0` therefore never selected a row, and the budget alert could
  /// never fire on a bulk SMS import.
  ///
  /// The category is canonicalised to the same display name the budget
  /// document id uses, so the check actually finds the budget.
  static Set<String> budgetCategoriesFor(Iterable<SmsTransaction> rows) {
    final out = <String>{};
    for (final row in rows) {
      if (!row.isDebit) continue;
      final category = titleCaseCategory(row.category);
      if (category.isNotEmpty) out.add(category);
    }
    return out;
  }

  // Merchant → category learned from past Firestore transactions
  static Map<String, String> _historyCache = {};
  static bool _historyLoaded = false;

  // Default rules — also exposed statically so BackgroundWorker can use them without an instance
  static const Map<String, List<String>> defaultRules = {
    'Food': [
      'zomato',
      'swiggy',
      'kfc',
      'mcdonald',
      'pizza',
      'burger',
      'restaurant',
      'cafe',
      'dining',
      'starbucks',
      'domino',
      'biryani',
      'food',
    ],
    'Travel': [
      'uber',
      'ola',
      'rapido',
      'irctc',
      'railway',
      'flight',
      'indigo',
      'airasia',
      'petrol',
      'fuel',
      'shell',
      'hpcl',
      'bpcl',
      'toll',
      'fastag',
      'metro',
    ],
    'Shopping': [
      'amazon',
      'flipkart',
      'myntra',
      'jiomart',
      'retail',
      'store',
      'mall',
      'mart',
      'fashion',
      'clothing',
      'ajio',
      'trends',
      'zudio',
      'decathlon',
    ],
    'Groceries': [
      'bigbasket',
      'blinkit',
      'instamart',
      'zepto',
      'dmart',
      'reliance fresh',
      'vegetable',
      'fruit',
      'grocery',
      'milk',
      'dairy',
    ],
    'Entertainment': [
      'netflix',
      'spotify',
      'prime',
      'cinema',
      'movie',
      'pvr',
      'inox',
      'hotstar',
      'youtube',
      'subscription',
      'game',
      'steam',
    ],
    'Health': [
      'pharmacy',
      'hospital',
      'clinic',
      'medical',
      'dr ',
      'health',
      'medplus',
      'apollo',
      '1mg',
      'pharmeasy',
      'medicine',
    ],
    'Utilities': [
      'bill',
      'electricity',
      'water',
      'gas',
      'broadband',
      'wifi',
      'airtel',
      'jio',
      'vi',
      'bsnl',
      'recharge',
      'dth',
      'mobile',
    ],
    'Investment': [
      'zerodha',
      'groww',
      'upstox',
      'sip',
      'mutual fund',
      'stock',
      'invest',
    ],
  };

  SmsService();

  /// Reset all static caches (call on signOut to prevent cross-user data leak).
  ///
  /// Also clears the two *persistent* learning caches — `user_custom_sms_rules`
  /// and `category_corrections` — which are device-global prefs keys, not
  /// user-scoped. Left on disk, the next account's `initRules()` /
  /// `loadCorrectionCache()` merge the previous account's local rules/corrections
  /// with its own Firestore copy and classify its SMS with them (and re-persist
  /// the merged map). Both are re-fetched from Firestore per user on login, so
  /// clearing them costs nothing.
  static Future<void> resetCache() async {
    _currentRules = Map.from(defaultRules);
    _correctionCache.clear();
    _correctionCacheLoaded = false;
    _historyCache.clear();
    _historyLoaded = false;
    _rulesLoaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_userRulesKey);
      await prefs.remove('category_corrections');
    } catch (e) {
      debugPrint('SmsService.resetCache prefs clear error: $e');
    }
  }

  /// Per-user scan watermark: only SMS received AFTER this timestamp are
  /// auto-imported. Also used as the key by the background worker, so the
  /// enable-time seed and the background scan point can never drift apart.
  static String autoImportWatermarkKey(String email) =>
      'last_sms_scan_ms_$email';

  /// Master pref for background SMS auto-import (also read by
  /// `background_worker.dart`); the general-settings toggle writes through
  /// [setAutoImportEnabled].
  static const String autoImportEnabledKey = 'sms_auto_import_enabled';

  /// Master toggle for the background SMS auto-import. Enabling seeds the
  /// per-user watermark to `now` (SMS received before enabling are never
  /// backfilled, and re-enabling restarts from the new enable time); disabling
  /// just flips the flag and leaves the watermark untouched. The email comes
  /// from the `user_email` pref — the same source the background isolate uses.
  static Future<void> setAutoImportEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoImportEnabledKey, value);
    if (value) {
      await seedAutoImportWatermark(email: prefs.getString('user_email'));
    }
  }

  /// Seeds the auto-import watermark to right now. Called every time the user
  /// enables Auto-Import SMS: historical SMS (received before enabling) are
  /// never backfilled, and re-enabling restarts from the new enable time (SMS
  /// received while the feature was off stay un-imported). [email] comes from
  /// the `user_email` pref (same source the background isolate uses); falls
  /// back to the signed-in user's email. No-op when no email is resolvable.
  static Future<void> seedAutoImportWatermark({String? email}) async {
    var resolved = email;
    if (resolved == null || resolved.isEmpty) {
      try {
        resolved = FirebaseAuth.instance.currentUser?.email;
      } catch (_) {
        return;
      }
    }
    if (resolved == null || resolved.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      autoImportWatermarkKey(resolved),
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  // ---- Static helpers used by BackgroundWorker (no plugin/Firebase deps) ----

  static bool isBankSms(String body) {
    if (body.isEmpty) return false;
    final lower = body.toLowerCase();
    if (lower.contains('otp')) return false;
    return lower.contains('debited') ||
        lower.contains('credited') ||
        lower.contains('spent') ||
        lower.contains('sent') ||
        lower.contains('paid') ||
        lower.contains('received') ||
        lower.contains('txn') ||
        lower.contains('withdraw') ||
        lower.contains('purchase') ||
        lower.contains('alert') ||
        lower.contains('transferred');
  }

  static String _getCategoryStatic(
    String merchant,
    String body,
    Map<String, List<String>> rules,
  ) {
    return categorizeWith(
      merchant: merchant,
      body: body,
      rules: rules,
      corrections: _correctionCache,
      history: _historyCache,
    );
  }

  /// Pure, testable category resolution. Priority:
  ///   1. User's explicit merchant→category corrections (exact, then substring)
  ///   2. History learned from the user's past transactions (exact, then substring)
  ///   3. Keyword rules — merchant name only when the merchant is known;
  ///      full body scan only as a fallback when the merchant is unknown.
  ///   4. 'Uncategorized'
  static String categorizeWith({
    required String merchant,
    required String body,
    Map<String, List<String>> rules = defaultRules,
    Map<String, String> corrections = const {},
    Map<String, String> history = const {},
  }) {
    final lowerBody = body.toLowerCase();
    final lowerMerchant = merchant.toLowerCase().trim();

    // 1. User corrections win over everything.
    final corrected = _matchExactOrSubstring(lowerMerchant, corrections);
    if (corrected != null) return corrected;

    // 2. Learned history beats generic keyword rules.
    final historyCategory = _matchExactOrSubstring(lowerMerchant, history);
    if (historyCategory != null) return historyCategory;

    // 3. Keyword rules.
    final isUnknownMerchant = lowerMerchant == 'unknown';
    for (final entry in rules.entries) {
      for (final keyword in entry.value) {
        final kw = keyword.toLowerCase();
        if (isUnknownMerchant) {
          if (lowerBody.contains(kw)) return entry.key;
        } else {
          if (lowerMerchant.contains(kw)) return entry.key;
        }
      }
    }

    return 'Uncategorized';
  }

  /// Exact merchant match first, then substring containment between keys.
  /// Substring fallback requires both sides to be ≥4 chars to avoid
  /// short-key false positives (e.g. "my" matching "myntra").
  static String? _matchExactOrSubstring(
    String lowerMerchant,
    Map<String, String> map,
  ) {
    if (lowerMerchant.isEmpty || map.isEmpty) return null;
    if (map.containsKey(lowerMerchant)) return map[lowerMerchant]!;
    for (final entry in map.entries) {
      final key = entry.key.toLowerCase().trim();
      if (key.length < 4 || lowerMerchant.length < 4) continue;
      if (lowerMerchant.contains(key) || key.contains(lowerMerchant)) {
        return entry.value;
      }
    }
    return null;
  }

  /// Build a merchant→category cache from past Firestore transactions.
  /// Called during initRules (foreground) or by background worker before parsing.
  static Future<void> buildHistoryCache() async {
    if (_historyLoaded) return;
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.email == null) return;
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.email)
          .collection('transactions')
          .orderBy('date', descending: true)
          .limit(500)
          .get();

      final frequency = <String, Map<String, int>>{};
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final category = data['category'] as String?;
        final recipientName = data['recipientName'] as String?;
        if (category == null || category.isEmpty) continue;
        if (recipientName == null || recipientName.isEmpty || recipientName == 'Unknown' || recipientName == kExternalCounterparty || recipientName == 'Self') continue;
        if (category == 'Income' || category == 'Refund' || category == 'Transfer' || category == 'Loan/EMI' || category == 'Salary') continue;
        final key = recipientName.toLowerCase().trim();
        frequency[key] ??= {};
        frequency[key]![category] = (frequency[key]![category] ?? 0) + 1;
      }

      _historyCache = {};
      frequency.forEach((merchant, catCounts) {
        // Pick the most frequent category for this merchant
        String? bestCat;
        int bestCount = 0;
        catCounts.forEach((cat, cnt) {
          if (cnt > bestCount) {
            bestCount = cnt;
            bestCat = cat;
          }
        });
        if (bestCat != null && bestCount >= 2) {
          _historyCache[merchant] = bestCat!;
        }
      });
      _historyLoaded = true;
    } catch (e) {
      log("Error building history cache: $e");
    }
  }

  static String _getCreditCategory(String body) {
    final lower = body.toLowerCase();
    const loanKeywords = [
      'emi', 'loan', 'payoff', 'pay off', 'installment',
      'lender', 'towards loan', 'loan repay', 'mortgage',
      'noc', 'settlement', 'disburs', 'advance emi',
    ];
    for (final kw in loanKeywords) {
      if (lower.contains(kw)) return 'Loan/EMI';
    }
    const transferKeywords = ['neft', 'imps', 'rtgs', 'self transfer'];
    for (final kw in transferKeywords) {
      if (lower.contains(kw)) return 'Transfer';
    }
    if (lower.contains('refund') || lower.contains('cashback')) return 'Refund';
    const salaryKeywords = ['salary', 'sal ', 'payroll', 'wages', 'stipend', 'remuneration'];
    for (final kw in salaryKeywords) {
      if (lower.contains(kw)) return 'Salary';
    }
    return 'Income';
  }

  static SmsTransaction? parseMessage(
    String body,
    String sender,
    DateTime date, {
    Map<String, List<String>> rules = defaultRules,
  }) {
    final lower = body.toLowerCase();

    // A balance/statement alert is not a transaction. "alert" is a bank-SMS
    // signal, so "Balance alert: Avl Bal Rs. 5,000" reaches this parser, the
    // amount regex matches the balance, and with no debit/credit wording the
    // direction would default to debit — importing the entire balance as an
    // expense. Require a real movement signal before any amount is trusted.
    final hasMovementSignal = lower.contains('debited') ||
        lower.contains('credited') ||
        lower.contains('deducted') ||
        lower.contains('withdraw') ||
        lower.contains('spent') ||
        lower.contains('sent') ||
        lower.contains('paid') ||
        lower.contains('received') ||
        lower.contains('refund') ||
        lower.contains('cashback') ||
        lower.contains('deposit') ||
        lower.contains('purchase') ||
        lower.contains('transferred') ||
        lower.contains('txn');

    final mentionsBalance = lower.contains('avl bal') ||
        lower.contains('avail bal') ||
        lower.contains('available balance') ||
        lower.contains('a/c balance') ||
        lower.contains('account balance') ||
        lower.contains('closing balance') ||
        lower.contains('opening balance') ||
        lower.contains('balance as on') ||
        lower.contains('lim bal') ||
        lower.contains('total balance');

    if (mentionsBalance && !hasMovementSignal) return null;

    final amountRegex = RegExp(
      r'(?:Rs\.?|INR|MRP|Amt|Amount|debited by|credited by|by Rs\.?)\W*(\d+(?:,\d+)*(?:\.\d{1,2})?)',
      caseSensitive: false,
    );
    var match = amountRegex.firstMatch(body);

    // Fallback: match bare amount if no currency prefix found. Skip candidates
    // that look like OTPs/ref numbers (8+ digit runs) or card numbers (4-digit),
    // and keep scanning so a trailing real amount is still found. Only trusted
    // when a movement signal is present, otherwise a stray number ("OTP 123456
    // for your card", "order 4471 delivered") becomes a transaction.
    if (match == null && hasMovementSignal) {
      final bareAmountRegex = RegExp(r'(?:^|[^\d])(\d{2,}(?:\.\d{1,2})?)(?:\b|$)');
      for (final m in bareAmountRegex.allMatches(body)) {
        final digits = (m.group(1) ?? '').replaceAll(RegExp(r'[^0-9]'), '');
        if (digits.length >= 8 || digits.length == 4) continue;
        match = m;
        break;
      }
    }

    if (match == null) return null;

    String amountStr = (match.group(1) ?? '0').replaceAll(',', '');
    final double amount = double.tryParse(amountStr) ?? 0;
    if (amount == 0) return null;

    bool isDebit = true;

    // Explicit debit signals — check first so they win over ambiguous keywords
    final hasDebitSignal = lower.contains('debited') ||
        lower.contains('deducted') ||
        lower.contains('withdrawn') ||
        lower.contains('spent') ||
        lower.contains('sent');

    // Unambiguous credit signals
    final hasCreditSignal = lower.contains('credited') ||
        lower.contains('deposit');

    if (lower.contains('refund') || lower.contains('cashback')) {
      isDebit = false;
    } else if (hasDebitSignal) {
      isDebit = true;
    } else if (hasCreditSignal) {
      isDebit = false;
    } else if (lower.contains('received')) {
      // "received by MERCHANT" → debit (merchant received money FROM you)
      // "received by you" / "received in/to/into/from" → credit (money came INTO your account)
      if (lower.contains('received by')) {
        final afterBy = lower.split('received by').last.trimLeft();
        final creditSelf = afterBy.startsWith('you') ||
            afterBy.startsWith('your') ||
            afterBy.startsWith('me');
        isDebit = !creditSelf;
      } else if (lower.contains('received in') ||
          lower.contains('received to') ||
          lower.contains('received into') ||
          lower.contains('received from')) {
        isDebit = false;
      } else {
        // bare "received" → credit (you received money)
        isDebit = false;
      }
    }

    String merchant = 'Unknown';

    String? findEntity(List<String> prepositions, {bool allowGenerics = false}) {
      final pattern =
          '(?:${prepositions.join('|')}|@)\\s+([A-Za-z0-9\\s\\.\\*\\-&]{3,25})(?:\\s+(?:on|via|using|ref)|\\.|\\,|\$|\\;)';
      final reg = RegExp(pattern, caseSensitive: false);
      for (final m in reg.allMatches(body)) {
        final val = m.group(1)?.trim();
        if (val != null &&
            !val.toLowerCase().contains('rs.') &&
            !val.toLowerCase().contains('inr') &&
            !val.startsWith(RegExp(r'[0-9]'))) {
          if (!allowGenerics) {
            if (val.toLowerCase().contains(' card') ||
                val.toLowerCase().contains(' account') ||
                val.toLowerCase().contains(' a/c') ||
                val.toLowerCase().contains(' bank')) {
              continue;
            }
          }
          return val;
        }
      }
      return null;
    }

    if (isDebit) {
      final bMatch = RegExp(
        r'([A-Za-z0-9\s\.\*\-&]{3,25})\s+(?:credited|received)',
        caseSensitive: false,
      ).firstMatch(body);
      if (bMatch != null) {
        final c = bMatch.group(1)?.trim();
        if (c != null &&
            !c.toLowerCase().contains('account') &&
            !c.toLowerCase().contains('you') &&
            !c.toLowerCase().contains('msg')) {
          merchant = c;
        }
      }
      merchant = merchant == 'Unknown'
          ? findEntity(['to', 'at', 'via', 'for']) ?? 'Unknown'
          : merchant;
      merchant = merchant == 'Unknown'
          ? findEntity(['using', 'via'], allowGenerics: true) ?? 'Unknown'
          : merchant;
    } else {
      merchant = findEntity(['from', 'by'], allowGenerics: true) ?? 'Unknown';
    }

    if ((merchant == 'Unknown') &&
        !RegExp(r'\d').hasMatch(sender) &&
        sender.length > 2) {
      merchant = sender;
    }
    if (merchant.length > 20) merchant = merchant.characters.take(20).toString();

    final category = isDebit
        ? _getCategoryStatic(merchant, body, rules)
        : _getCreditCategory(body);

    return SmsTransaction(
      sender: sender,
      body: body,
      date: date,
      amount: amount,
      merchant: merchant,
      isDebit: isDebit,
      category: category,
    );
  }

  static const String _userRulesKey = 'user_custom_sms_rules';

  /// Pure merge of local and remote manual keyword rule maps (remote wins;
  /// keywords are unioned per category so cross-device edits accumulate).
  static Map<String, List<String>> mergeCustomRules(
    Map<String, List<String>> local,
    Map<String, List<String>> remote,
  ) {
    final merged = <String, List<String>>{};
    local.forEach((k, v) {
      merged[k] = [...v];
    });
    remote.forEach((k, v) {
      final current = merged[k] ?? <String>[];
      for (final kw in v) {
        if (!current.contains(kw)) current.add(kw);
      }
      merged[k] = current;
    });
    return merged;
  }

  static Future<Map<String, List<String>>> loadUserCustomRules() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = prefs.getString(_userRulesKey);
      final local = <String, List<String>>{};
      if (json != null) {
        final decoded = jsonDecode(json);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((k, v) {
            local[k] = List<String>.from(v is List ? v : <String>[]);
          });
        }
      }
      // Merge synced rules from Firestore (source of truth).
      final user = FirebaseAuth.instance.currentUser;
      if (user?.email != null) {
        final remote = await CategoryRulesRepository().fetchUserCustomRules(
          user!.email!,
        );
        final merged = mergeCustomRules(local, remote);
        await prefs.setString(_userRulesKey, jsonEncode(merged));
        return merged;
      }
      return local;
    } catch (e) {
      debugPrint('Custom rules load error: $e');
      return {};
    }
  }

  static Future<void> saveUserCustomRules(Map<String, List<String>> rules) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userRulesKey, jsonEncode(rules));
    // Push to Firestore so the same rules apply on every device.
    final user = FirebaseAuth.instance.currentUser;
    if (user?.email != null) {
      try {
        await CategoryRulesRepository().saveUserCustomRules(user!.email!, rules);
      } catch (e) {
        debugPrint('Custom rules sync error: $e');
      }
    }
  }

  /// Pure merge of local and remote merchant→category correction maps
  /// (remote wins per merchant; counts are preserved from the winning side).
  static Map<String, dynamic> mergeCorrections(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final merged = Map<String, dynamic>.from(local);
    remote.forEach((k, v) {
      merged[k] = v;
    });
    return merged;
  }

  /// Load merchant→category corrections from local storage merged with the
  /// cross-device copy in Firestore (Firestore wins per merchant).
  /// Safe to call from anywhere (static, no instance needed).
  static Future<void> loadCorrectionCache({bool force = false}) async {
    if (_correctionCacheLoaded && !force) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('category_corrections');
      final local = raw != null && jsonDecode(raw) is Map
          ? Map<String, dynamic>.from(jsonDecode(raw))
          : <String, dynamic>{};

      // Merge synced corrections from Firestore (source of truth).
      final user = FirebaseAuth.instance.currentUser;
      Map<String, dynamic> merged = local;
      if (user?.email != null) {
        final remote = await CategoryRulesRepository().fetchUserCorrections(
          user!.email!,
        );
        merged = mergeCorrections(local, remote);
        // Persist merged map so prefs-based readers (pending suggestions)
        // see cross-device data while preserving counts.
        await prefs.setString('category_corrections', jsonEncode(merged));
      }

      final cache = <String, String>{};
      for (final entry in merged.entries) {
        // Guard the shape: a corrupt/non-map value used to throw here and left
        // the cache permanently unloaded (corrections silently stopped).
        final value = entry.value;
        if (value is! Map) continue;
        final category = value['category']?.toString();
        if (category != null && category.isNotEmpty) {
          cache[entry.key.toLowerCase()] = category;
        }
      }
      _correctionCache = cache;
      _correctionCacheLoaded = true;
    } catch (e) {
      log("Error loading correction cache: $e");
    }
  }

  Future<void> initRules({bool force = false}) async {
    if (_rulesLoaded && !force) return;
    try {
      // On a forced reload, reset to defaults so re-merging is idempotent
      // (prevents duplicate keywords accumulating across refreshes).
      if (force) _currentRules = Map.of(defaultRules);
      final fetched = await _rulesRepository.fetchRules();
      if (fetched.isNotEmpty) {
        fetched.forEach((key, value) {
          _currentRules[key] = value;
        });
      }
      // Merge user custom rules (stored locally, no Firebase cost)
      final userRules = await loadUserCustomRules();
      userRules.forEach((key, keywords) {
        _currentRules[key] = [...(_currentRules[key] ?? []), ...keywords];
      });
      // Merge user auto-rules from Firestore (learned & synced)
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && user.email != null) {
        final autoRules = await _rulesRepository.fetchUserAutoRules(user.email!);
        autoRules.forEach((key, keywords) {
          _currentRules[key] = [...(_currentRules[key] ?? []), ...keywords];
        });
      }
      // Load correction cache for merchant-level fallback
      await loadCorrectionCache(force: force);
      // Build category cache from past transactions
      await buildHistoryCache();
      _rulesLoaded = true;
    } catch (e) {
      log("Error initializing rules: $e");
    }
  }

  /// Request permissions and fetch SMS. Returns parsed transactions.
  /// Returns null if permission is denied (caller should show settings prompt).
  Future<List<SmsTransaction>?> scanMessages({int limit = 50}) async {
    if (kIsWeb) return [];
    // force: true re-fetches synced rules, custom rules and corrections so
    // edits made on other devices apply to this scan without an app restart.
    await initRules(force: true);

    var status = await Permission.sms.status;
    if (!status.isGranted) {
      if (status.isPermanentlyDenied) {
        return null;
      }
      status = await Permission.sms.request();
      if (!status.isGranted) {
        return status.isPermanentlyDenied ? null : [];
      }
    }

    try {
      final messages = await _query!.querySms(
        kinds: [SmsQueryKind.inbox],
        count: limit,
      );

      final List<SmsTransaction> transactions = [];
      for (final msg in messages) {
        if (isBankSms(msg.body ?? '')) {
          final tx = parseMessage(
            msg.body ?? '',
            msg.sender ?? 'Unknown',
            msg.date ?? DateTime.now(),
            rules: _currentRules,
          );
          if (tx != null) transactions.add(tx);
        }
      }
      return transactions;
    } catch (e) {
      log("Error scanning SMS: $e");
      return [];
    }
  }
}
