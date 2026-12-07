# AGENTS.md

WealthSync (package `money_control`): Flutter + GetX + Firebase personal-finance app. MVC-Service-Repository. Product context is `README.md`; this file is the operating manual — only things expensive to rediscover.

## Setup

```bash
flutter pub get
```

- Android tools are **not** on PATH: `export PATH="$HOME/Android/Sdk/platform-tools:$HOME/.sdks/flutter/bin:$PATH"`.
- `android/app/google-services.json` is gitignored — download it from the Firebase console locally; CI injects it from a secret. Android builds fail without it.
- `pubspec.yaml` and `pubspec.lock` are both tracked. A dependency edit must regenerate the lock (`flutter pub get`); a bare `version:` bump is skipped by CI's `paths-ignore` (it won't re-trigger the build).
- `lib/firebase_options.dart` is committed — it holds the Firebase project config for all platforms and is passed to `Firebase.initializeApp`. Do not treat it as per-install.
- The three `apiKey`s in `lib/firebase_options.dart` default to empty strings and are injected with `--dart-define=FIREBASE_API_KEY_WEB|ANDROID|IOS` (CI passes the secrets). A local build without those defines ships a blank API key.

## Commands

```bash
flutter pub get
flutter analyze --no-fatal-infos        # warnings fatal; infos are not
bash tool/check_ui_strings.sh --strict  # UI revamp debt caps; fails if exceeded
flutter test                            # unit + widget tests in test/ only — never integration_test/
flutter test test/wealth_math_test.dart # single file
flutter gen-l10n                        # after editing lib/l10n/*.arb (generated Dart is committed)
flutter build web --release --base-href /WealthSync/  # dart2js is stricter than the analyzer
flutter build apk --release
bash tool/rules_tests/run.sh            # Firestore+Storage rules vs emulators (Node >=24.12, JDK 21)
bash tool/run_integration_tests.sh      # E2E: fresh emulator per file; needs creds + emulator-5554
bash tool/smoke_release_apk.sh build/app/outputs/flutter-apk/app-release.apk
dart run tool/generate_test_report.dart --unit=build/report/unit.json --out=build/report/report.html  # HTML report from `flutter test --file-reporter json:<path>`
bash tool/mutation_check.sh            # breaks one behaviour at a time and proves the pinning test fails
```

`tool/rules_tests/run.sh` runs `npm ci` itself when `tool/rules_tests/node_modules` is missing; `analysis_options.yaml` excludes that directory so `flutter analyze` stays clean after it.

`tool/mutation_check.sh` temporarily mutates production code, runs the test that pins that behaviour, and restores the file (a trap restores it even on Ctrl-C). It exists because a test that passes with the behaviour broken is worse than no test — it certifies nothing. Run it after adding a behavioural test.

`E2E_FILES="a_test.dart b_test.dart"` runs a subset. `PRO_FILES` inside `tool/run_integration_tests.sh` decides which files run against the Pro account — a new Pro file missing from it silently runs free and fails on paywall copy.

**Pre-push gate, in order:** `flutter analyze --no-fatal-infos` → `check_ui_strings.sh --strict` → `flutter test` → `flutter build web --release --base-href /WealthSync/`. CI's `test` job runs all four; the `rules` job is required before a release. The CI `integration_test` job is **dispatch-only**: it runs when you dispatch `flutter_build.yml` with `run_integration_tests=true` (`gh workflow run flutter_build.yml --ref <branch> -f run_integration_tests=true`). Master-push/nightly paths stay off by design — the release job lists it in `needs`, so running the multi-hour E2E suite on every push would gate a release on it. Default branch is `master`; release and Pages jobs run only there.

CI pins Flutter **3.47.7** (pubspec only requires `^3.9.2`). Android NDK is env-overridable (`ANDROID_NDK_VERSION`, default `28.2.13676358`); any job that compiles Android needs the pin. Android CI uses JDK 17; the rules job uses JDK 21 — a newer local JBR (Java 25) breaks the Gradle build. AGP 9.1.0 / Gradle 9.3.1 / KGP 2.4.0; `android.builtInKotlin=false` and `android.newDsl=false` in `android/gradle.properties`.

## Entry points

- `lib/main.dart` — `mainCommon()`, `_handleAuthChange()`, inline `ThemeController`
- `lib/Screens/` — widgets only; `main_shell.dart` owns the name-keyed bottom nav
- `lib/Controllers/` — GetX controllers; `lib/Services/` — business logic (+ `PerformanceController`/`ConnectivityController`)
- `lib/Repositories/` — Firestore access only; `lib/Models/` — `fromMap`/`toMap`; `lib/Config/` — feature flags, asset registry, tab destinations, app strings, `app_info.dart` (About copy); `lib/Platform/` / `lib/Utils/` — helpers & platform stubs
- `lib/Platform/*_platform.dart` are conditional exports (`export 'pkg.dart' if (dart.library.html) '..._stub.dart'`) — add the web stub in the same change; don't reach for `dart:io` behind a runtime check.
- `lib/data/challenge_presets.dart` is the built-in savings-challenge library rendered by `savings_challenges_screen.dart`; starting a preset writes a Firestore challenge carrying that `presetId`.

**Two-phase controller registration — order matters.** Phase 1 in `mainCommon()`: ThemeController → PrivacyController → CurrencyController → AuthController → SubscriptionController → PaymentConfigService → FeatureFlagService → PerformanceController → ConnectivityController → IapService → BiometricService. Phase 2 in `_handleAuthChange()`: TransactionController → ProfileController → AnalyticsController → BudgetController → GoalsController → EmergencyFundService → LoanController → ChallengesController → LentMoneyController → RecurringPaymentController. `BudgetController`/`AnalyticsController` call `Get.find<TransactionController>()` in init — registering them in phase 1 crashes. Screens self-register (`Get.isRegistered()` + `Get.put()` in `initState`); onboarding runs before phase 2.

On web the phase-2 registrations are staggered with 500 ms delays so the first persistent Firestore `.snapshots()` listener precedes any transient `.get()` (Firebase JS SDK b815/ca9 corruption). `checkSubscriptionStatus()` is skipped on resume on web.

## Traps that already shipped bugs

- Never `Get.find<>()` in a field initializer — guard + `Get.put` inside `initState`.
- Own `TextEditingController`s in the `StatefulWidget`, dispose in `State.dispose()` (modals/sheets). `route.popped` completes on pop, not after the exit animation.
- Check `mounted` after every `await` before `setState`/`context`.
- Global dialogs use `Get.overlayContext!`, not `Get.context!`. Never mix `Get.dialog()` with `Navigator.pop()`/`Get.snackbar()` — use `showDialog()` + `Navigator.of(context, rootNavigator: true).pop()` + `ScaffoldMessenger`.
- A guard that loses its `return;` is invisible: `if (!guard) { }` compiles clean. `test/early_return_guard_test.dart` scans `lib/` for empty `if` bodies. In `Obx` use `return const SizedBox.shrink();`.
- **A rejected entry must be REPORTED, never dropped silently.** Two asset sheets shipped this bug: the credit-card sheet closed as if the card had been created while nothing was written, and the generic asset sheet (`AssetDetailScreen`) stayed open with a bare `return` and no message — a missing field looked like a dead Save button. Keep the rules in a pure function (`validateCreditCardInput`, `validateAssetEntry`) so a unit test can pin them, and have the sheet stay open with the reason. The same pattern applies to every form that can reject an input.
- Never build a stream in `build()` — hold it in a nullable field and use `??=`. A stream that depends on a changing filter stays inline.
- Never `.limit()` the balance stream (it sums all transactions). After restoring from cache, call `LocalCacheService.invalidate(key)`.
- `Exception("message")`, never `throw "message"`. `CurrencyController.to.currencySymbol.value`, never a literal `₹`.
- `compact()` floors, never rounds up (`wealth_math.dart`): `compact(1500)` → `"1K"`, `compact(1_000_000)` → `"10.0L"`.
- Cache O(n) getters with `Rx` + an `ever` worker (`totalBalance` iterates everything). Cache `Theme.of` results in `build()`.
- No `setState` in `TweenAnimationBuilder.onEnd`; no `ShaderMask` on animated text; `BackdropFilter` sigma ≤ 4 wrapped in `RepaintBoundary`.
- Skip `!` casts on `jsonDecode`: check `is Map`/`is List` first; use `(x as dynamic)?.toString()` for numeric casts.

## Money semantics

- Expense: `amount = -abs(v)`, `senderId = uid`, `recipientId = ""`. Income: `amount = +abs(v)`, `senderId = ""`, `recipientId = uid`.
- **Reporting basis**: money IN is reported NET (`TransactionModel.netIncome` = `amount - tax`, the TDS withheld at source), money OUT is reported GROSS (`TransactionModel.netExpense` = `amount.abs() + tax`, the tax charged on the purchase). The bank balance is `Σ total`, so every surface that reports a total must use these two getters — `tx.amount.abs()` is the gross figure and disagrees with the balance by exactly the tax. Pinned by `test/net_money_consistency_test.dart` (behavioural + source scan).
  - **Exception**: the BUDGET and the daily limit measure the transaction **amount** only and stay net (`insights_math.dart`, `spending_filter.dart`, `budget_service.dart`, `budget_controller.dart`). Do not "fix" them to the gross basis — that silently moves every budget, limit and alert. `wealth_math._incomeAmount` is likewise still gross: it is a planning basis (expected income → daily limit / emergency-fund target), not a money-in report.
  - Row-level tiles/details show the raw `amount` field (and the tax separately) — that is the transaction record, not a total.
- Budget aggregation filters `amount < 0` before `.abs()`. `import_service.dart` must not `.abs()` amounts. Budget alerts on bulk CSV/SMS imports need an explicit `BudgetService.checkBudgetExceeded` call, only from expense rows.
- Expected income / daily limit: `computeExpectedIncome` + `computeDailyLimit` (`wealth_math.dart`). `manual` wins only when `manualMonthly > 0`; otherwise a blend of this month and the 3-month average. Persisted as `income_mode`/`income_manual_monthly`.
- Daily-limit category role has exactly one resolver: `resolveDailyLimitRole(...)` (`fixed`/`variable`/`ignored`) in `wealth_math.dart`. Every classification site calls it — `insights_math.dart` (2 sites), `bills_math.dart`, `splitMonthlyExpenses()` (`spending_filter.dart`) — kept in sync by `test/analysis_fixed_classification_test.dart`. `Screens/analysis.dart` only consumes `DailyLimitRole`; the per-category override map is built in `Models/cateogary.dart` (filename typo is pre-existing — don't add a second `category.dart`).
- `insurance.sumAssured` is **not** an asset: excluded from `totalAssets`, allocation, net worth. Changing it is a product decision.
- Dashboard uses `streamPortfolio()`, not `getPortfolio()`; transaction-derived wealth values need the `ever` worker in `wealth_builder.dart` to stay reactive.

## Firestore, rules, backups

- Firebase free (Spark) plan: no Cloud Functions, Cloud Storage, or messaging fan-out. `test/spark_plan_guard_test.dart` fails on `cloud_functions`/`firebase_storage` imports or `httpsCallable`/`uploadBytes` calls. Offline persistence stays on (`persistenceEnabled: true` in `main.dart`).
- One listener per collection: `TransactionController` owns transactions, `RecurringPaymentController` owns recurring payments; a screen never calls a repository stream directly.
- Adding an asset type: add to `UserService.subcollections` **and** the `firestore.rules` wildcard (writes are denied otherwise), plus a `WealthAssetRegistry` descriptor and either an `AssetConfigs` entry or a hand-written screen.
- `firestore.indexes.json` is the required set, not a production mirror. 3 composite indexes (`challenges`, `loans`, `transactions`), each pinned to its querying file by `test/firestore_indexes_test.dart`. Live orphan indexes are expected — do not paste them in. Never `--force`.
- Rules deploy is manual/dispatch-only (`deploy_firebase`), Firestore only: Storage can't be provisioned on Spark, and `--only storage` aborts the Firestore deploy. `--dry-run` proves compilation, not completeness.
- **The live ruleset CAN be read back** (the CLI has no rules-read command): `GET https://firebaserules.googleapis.com/v1/projects/<project>/releases` lists the release and its `rulesetName`, and `GET .../v1/projects/<project>/rulesets/<id>` returns the source (`source.files[].content`). That is the only way to tell whether production matches the repo — a repo-only `firestore.rules` says nothing about what is actually enforced. A local deploy (same OAuth login as the CLI) is `firebase deploy --only firestore:rules --project moneycontroljustaman045 --non-interactive` (dry-run first); it is a production change, so ask before running it.
- `allow update` ORs its branches — every branch checks ownership and its own field set. Free-Pro paths (`isTrialStart`, `isReferralApplication`, `isClaimPayout`) are bounded by `firestore.rules`; read `docs/THREAT_MODEL_entitlement.md` before "fixing" a bound.
- Referral writes are transactions, with the code doc read **inside** the transaction (`txn.get(codeRef)`); `runTransaction<bool>` returns `false` for invalid/already referred. Payout math is `debugComputeTrialEnd`.
- `LocalBackupService.backupUserTransactions(email, reportErrors: false)` runs after *every* transaction write (add/edit/delete, CSV, SMS, audit fix, recurring) — the throttle makes extras free. Both on-device copies are AES-GCM sealed (`backup_cipher.dart`); a missing keystore **fails closed** (the plaintext write is refused, the previous sealed copy is kept); an unauthenticated payload reads as "no backup", never a crash.
- A smaller backup must never overwrite the larger one: it goes to the preserved slot (`backup preserved <email>` / `txprev_<email>.json`); `restoreUserTransactions`/`hasUserBackup` consider both. This sequence lost 791 live transactions.
- `FullBackupService` captures `UserService.subcollections` + profile + wealth summary. Restore is merge-only into the **currently signed-in** account, with identity remapped (`remapIdentityForRestore`); profile restore strips `serverAuthoritativeProfileFields`, file redacts `purchaseToken`. Format is version 2 (records source uid); a build older than the file refuses it. Daily snapshot keeps a 7-day `safetyCopyTtl` copy and rejects shrinkage (`shouldRunDailySnapshot`).
- Account deletion writes a `users/{email}/meta/deletion` tombstone *before* wiping data, so `AuthController.resumeInterruptedDeletion` finishes an interrupted delete on next sign-in. `meta` is deliberately **not** in `subcollections`.

## Auth & session teardown

- `AuthController.disposeUserScopedState()` is the **one** teardown list: nine user-scoped controllers + `AuditController`, SMS/recurring caches, `IncomeSettings`/`SavingsSettings`/`EmergencyFundSettings`, `OfflineQueueService.clearPending()`, `WidgetActionQueue.reset()`, `AppAnalytics` user id, awaited `LocalCacheService.clearAll()`. Both sign-out paths call it; a second list already drifted and leaked audit state.
- `EmergencyFundService` is user-scoped too: it watches `TransactionController`, runs the one-shot legacy bank-seed migration and reads the account's income settings. It is deleted **first** (before the controllers it depends on) with `force: true` even though it is registered `permanent: true`, and its `ever` workers are disposed in `onClose()`. Left registered across a sign-out, its workers stayed bound to the deleted controller and the seed was counted twice in Net worth. Its opt-out key holds no email, so `EmergencyFundSettings.reset()` is device-global and must be cleared too.
- A failed `signOut()` aborts teardown; a Firestore failure after a successful sign-in signs back out. A throw in `_handleAuthChange` resets `_handledUid` so the next emission retries.
- Sign-up sets `signupInProgress`, checked at the top of `_handleAuthChange` **before** the uid dedupe, then does its own `signOut()`.
- `AuthController.routeAfterSignIn(user)` is the only post-sign-in routing decision; asks `OnboardingStatus.isOnboardedFor`. `is_onboarded` is device-wide, stamped with `is_onboarded_email`.
- `deleteAccount` pre-flights auth freshness (5-min window) before touching data and refuses first; the screen must `signOut()` after deletion.
- `SubscriptionController.resetForSignOut()` clears trial state, or the next user on a shared device inherits Pro.

## Feature flags

- Registry `lib/Config/feature_flags.dart` (`all` + `groups`); global doc `app_config/feature_flags`, missing ⇒ `enabled`. Statuses: `enabled`, `comingSoon` (non-admins get the placeholder), `hidden` (removed for everyone).
- `test/feature_flags_test.dart` scans `lib/` and fails if a registered key is never gated or a gate key is unregistered — **register and wire the gate in the same change**.
- **A registered flag must have a real test, not just a registry entry.** `test/feature_coverage_test.dart` fails if a flag is not referenced by a unit/E2E test file (comments stripped; `feature_flags_test.dart` and the coverage file itself are excluded — a registry check is not coverage) or if it is never mentioned in `lib/` outside the registry. `test/feature_flag_sweep_test.dart` carries an **explicit** list of all 59 keys: adding a flag breaks the sweep until it is added deliberately, so a new feature cannot silently ship untested. Three flags (`emergency_fund`, `ai_other_items`, `full_backup`) had zero coverage until they were given behavioural tests.
- A flag that hides one card must not be nested inside another flag's `FeatureSection`: the section collapses when *its* keys are hidden, which removed the `ai_other_items` card while the admin UI still showed the feature as on. Sibling blocks, not nested ones.
- Gate tiers: `ensureFeatureVisible(context, key)` before navigation; `ensureFeatureUsable` when the surface stays but taps die; `FeatureGate(flagKey:, child:)` on bodies; `FeatureVisible`/`SliverFeatureVisible` for sub-components (a plain box inside a sliver crashes); `FeatureSection(flagKeys: [...])` for settings groups.
- Bottom nav is **name-keyed** via `tab_destinations.dart`, not index.
- Background flags read `app_config/feature_flags` per tick and are fail-closed via the `bg_feature_flags` mirror; only `hidden` halts work.
- `FeatureFlagService` and `PaymentConfigService` use the auth-gated listener (`Utils/auth_gated_listener.dart`). Do not "simplify" to bare `.snapshots()` (they register pre-login and the read is denied); do not move them to phase 2.

## Observability

- `lib/Services/app_analytics.dart` is the only entry point for Analytics/Crashlytics. Add event names to `AnalyticsEvent` first — a typo splits a funnel silently. `log`/`recordError`/`setUserId` never throw or block; `recordError`'s `context` is `Map<String, Object?>` (narrowing passes `analyze` and fails the web build).
- Caught errors do not reach Crashlytics unless you call `AppAnalytics.recordError` next to the `debugPrint`. `feature_gate_hit` fires from tap guards only, never `visibleToMe`. `AppAnalytics.init` is gated on `!isTest`.

## Platform & release

- `google_sign_in` stays on `^6.2.2` (v7's stream API races). One client in `google_auth_service.dart`; `obtainCredential()` calls `signOut()` before `signIn()`, or Android returns the cached account with no UI.
- Android-only capabilities go through `isAndroidPlatform` (`Utils/platform_support.dart`), never `dart:io` `Platform` (breaks web) and never `defaultTargetPlatform` alone.
- `InAppPurchase.instance` is a **side-effecting** handle on Android: it registers the platform implementation, whose constructor opens a Play Billing connection. `IapService._iap` is therefore `late final` — the store is touched only from `init()`/the purchase calls, never from the constructor (`Get.put(IapService())` runs at startup, so an eager handle made every launch on a Play-Billing-less device raise an unhandled async `PlatformException` — a false startup crash). `init()` fails closed to `isAvailable = false`.
- Web: Firebase JS SDK b815/ca9 corruption shapes the auth flow — `enableNetwork()` deferred until after login, phase-2 registrations delayed on web, `ThemeController.resubscribe()` re-invoked, `checkSubscriptionStatus()` skipped on resume. Any reordering can re-trigger a full-page reload crash.
- R8 minify is on for release (`isMinifyEnabled = true`); unit/E2E tests run debug, so a release-only crash is invisible. `android/app/proguard-rules.pro` keeps `* extends androidx.room.RoomDatabase` with its constructor (WorkManager builds `WorkDatabase_Impl` reflectively). After touching minify/proguard/AGP/deps, build **and launch** a release APK.
- Release ships exactly **one universal APK**. Do not re-add `--split-per-abi` (splits get `versionCode = abiVersion * 1000 + n`, so the in-app updater's universal download is rejected with `INSTALL_FAILED_VERSION_DOWNGRADE`).
- The release job commits the version metadata (`pubspec.yaml` + `app_version.json`) **before** it publishes the GitHub release. Publishing is the one irreversible, user-visible step, so it goes last: a failed version commit (a rejected push, a rebase that did not apply) must publish nothing rather than leave a public release out while `master` still carries the old version. Pinned by `test/ci_workflow_contract_test.dart`.
- **The version commit never rebase-pulls.** It resets to `origin/master`, re-applies the bump and retries the push — `git pull --rebase` conflicted on `pubspec.yaml`/`app_version.json` and silently cost a release. A `SKIP_STALE_RELEASE` guard skips the publish when `master` already carries a newer version, so an old build can never overwrite a newer one.
- `UpdateChecker.downloadAndInstallApk` is checksum-first and streams: fetches `SHA256SUMS` before the APK (missing checksum fails closed as `checksumUnavailable`), hashes through `sha256.bind(file.openRead())` — never `readAsBytes()` (OOMs on a ~128 MB APK). A verified APK stays in cache so a retry doesn't re-download. `test/update_checker_download_test.dart` pins it, including a source guard against `readAsBytes`.
- `android/` uses Gradle 9.3.1 / AGP 9.1.0 / KGP 2.4.0, with `android.builtInKotlin=false` + `android.newDsl=false`. Android CI pins JDK 17; a newer local JBR (Java 25) has broken the Gradle build. Don't lower Firebase/geocoding versions.
- iOS: the Workmanager `uniqueName` must equal the identifier in `BGTaskSchedulerPermittedIdentifiers` (`Info.plist`) or every schedule fails with Code 3. The Dart `registerPeriodicTask` only *schedules*; the BGTaskScheduler **launch handler** is installed only by `WorkmanagerPlugin.registerPeriodicTask(withIdentifier:frequency:)` from `ios/Runner/AppDelegate.swift` — without it the task is scheduled but never dispatched.
- The Workmanager callback must accept **both** names: Android hands back the `taskName`, iOS ignores it and hands back the `uniqueName`. `isPeriodicTask(task)` (`background_worker.dart`) accepts both, and the scheduled `uniqueName` is the named constant `periodicTaskUniqueName` — a guard on the task name alone rejects every iOS dispatch, so no background work runs on iOS and nothing errors.
- The **web** build cannot install the Android APK the release workflow publishes: `UpdateChecker.supportsInAppUpdate` is false on web, so both update checks no-op and the Settings row says the web app updates on reload. Comparing the deployed web version against the Android release tag used to offer every web user a `.apk` download.

## L10n, copy, UI debt

- Generated l10n Dart is **committed** (`lib/l10n/app_localizations*.dart`): an ARB edit ships with its regenerated pair.
- Copy asserted by integration tests belongs in `lib/Config/app_strings.dart`; tests assert `find.text(AppStrings.x)`, never the literal. A section title must describe where its tap goes.
- About-screen copy (features, acknowledgements, legal labels) lives in `lib/Config/app_info.dart` and is pinned by `test/about_content_test.dart` — edit the list, not the screen.
- Tokens live in `lib/Components/colors.dart` (`AppColors.primary` = `0xFF4F46E5`, `AppRadius`, `AppShadows`, `chartSeries`). Pre-revamp cyan/purple/navy/mint/pink hexes are fully rebranded — never reintroduce them. Category data colors stay inline.
- Lower caps in `tool/revamp_baseline.env` after each revamp wave; **never raise**.

## Integration tests

Every file starts with `launchAndSignIn(account: TestAccount.free|pro)` and wraps its body in `testWidgetsWithScreenshots`. Credentials come from `--dart-define=TEST_EMAIL=…` (`String.fromEnvironment`, so an empty default fails auth with a channel error).

- The account wipe is opt-in: `clearAccountData` no-ops unless `--dart-define=E2E_ALLOW_WIPE=true`. CI opts in against disposable accounts; never point the runner at a real account. `launchAndSignIn` also seeds `age: 30` (Wealth tab is age-gated).
- Use the helpers (`waitFor*`, `tapNavTab`, `scrollUntilVisible`, `createTransaction`, `completeOnboardingIfNeeded`, `pumpAndSettleSafe`). Hand-rolled pumps are the main source of new flakes.
- `flutter test` uninstalls the app after an integration run and wipes cached screenshots — always pass `--no-uninstall` (CI does).
- A freshly booted emulator can report `sys.boot_completed=1` with dead DNS; Firebase then fails with `NETWORK_REQUEST_FAILED`. Check `adb shell ping firestore.googleapis.com` before suspecting auth code.
- `run_integration_tests.sh` restarts the emulator between files (host-GL accumulation kills the second app launch). On a hardware-accelerated local AVD set `E2E_NO_RESTART=1`; `E2E_AVD_NAME` overrides the AVD name (default `test`).
- **`E2E_GPU_MODE` is one variable for both boots.** The workflow's `emulator-options` and the runner script's per-file restarts read the same env var, so the action's launch and the restarts can never disagree. `swiftshader_indirect` is the emulator's legacy software-renderer alias (it still resolves to `swiftshader`) and is CI's default — but the software renderer **SIGSEGVs on some desktop graphics stacks** (exit 139, the emulator never registers with adb, and the runner then reports "0 failed, 22 skipped" instead of the truth). A machine with a usable GPU must set `E2E_GPU_MODE=host`. `E2E_BOOT_TRIES` (default 45) bounds the boot wait; a real hardware-accelerated AVD needs more than CI's software-rendered one.
- **Do not edit `lib/` while an E2E suite is running.** The runner rebuilds the APK per file, so a half-applied edit lands as a build error in a file that has nothing to do with it — the run is then invalid from that point on.
- **The device-side screenshot files are 0 bytes after an emulator restart** — the emulator's disk write-back is lost when the runner kills qemu between files. The images are fine: `pull_screenshots` copies them to `build/report/screenshots/` *before* the restart, and that host-side copy is the one the report uses. Do not "fix" the capture code because the device copies look empty.
- E2E must not depend on the production feature-flag rollout: `enableFeatureForTest()` (in `test_helpers.dart`) forces a flag's status through the existing `@visibleForTesting applyRaw` seam so a hidden feature gets real coverage instead of being skipped.
- **`WidgetTester.enterText` is SILENTLY BROKEN under `integration_test` — use `enterTextInField()`.** The integration binding disables the fake keyboard (`registerTestTextInput == false`), so the REAL Android IME owns `SystemChannels.textInput`; `showKeyboard` only asks the field to request focus programmatically, which does **not** open an input connection in the live binding, and Flutter routes `TextInputClient.updateEditingState` to the *current* connection (`TextInput._currentConnection`). With no connection open the injected text is dropped: the field keeps its prefilled value, the test "types" nothing, and the save persists the OLD value (this is how the profile-rename E2E saved "Free Account" instead of "UpdatedName"). `enterTextInField(tester, finder, text)` (in `test_helpers.dart`) taps the field first — a real gesture is the only thing the live IME reacts to — then injects and **verifies** the text landed, failing loudly instead of writing the wrong value to Firestore. Never call `tester.enterText` in an E2E file.
- **The profile doc is shared state that `clearAccountData` never resets.** A leftover `firstName`/`lastName`/`phone`/`dob` from an earlier (failed) run leaks into the form's prefill and makes the assertions depend on the account's history. `resetUserProfileFields()` clears the editable fields (keeping `age`, the Wealth-tab gate) and `restoreUserProfile()` **deletes** every mutable field the snapshot does not contain — a plain merge leaves the test's values behind, which is exactly how the fixture accumulated "UpdatedName"/"UpdatedLast"/"1234567890".
- **Address E2E form fields by key, not by index.** The edit-profile form inserts a conditional "Age: N years" row once a date of birth is picked; an index-based `find.byType(TextFormField).at(i)` then points at a different field. The profile fields carry `ValueKey('edit_profile_first_name')` etc.
- **A barrier tap at `(10, 10)` does NOT dismiss a sheet on a device.** The Android status bar owns the top ~24 logical pixels, so the gesture never reaches the Flutter view and the sheet stays open. A sheet left open blocks every tap that follows: the widgets behind it are still in the tree, so a finder matches them and the tap lands on the sheet instead of the button (the loan-tracker E2E "tapped" the card's Remove button through the open schedule sheet and waited for a dialog that could never appear). Use `closeTopSheet(tester)` (drag the sheet down, barrier tap as fallback) and assert with `waitForGone`. `dismissDialogs()` is best-effort only — it cannot close a sheet on a device.
- **A finder whose predicate depends on the field's own content stops matching the moment you type.** `find.byWidgetPredicate((w) => w is TextField && double.tryParse(w.controller?.text) == 800)` matches the "amount = 800" field — and stops matching after the helper writes 950, which made a *successful* injection look like a failure. `enterTextInField` captures the `EditableTextState` before typing and verifies through it, so it survives a self-invalidating finder; keep the finder's content predicate out of the verification path.
- **The E2E suite is written for ONE viewport: 1080×2400 @ 420dpi (411×914 logical).** A viewport mismatch is **silent** — the app runs, the tests launch, and the failures look like app bugs: a field that scrolls out of view makes the tap miss it (→ *"The IME never attached to the field"*), and a card that never renders makes the file time out waiting for it. The first CI dispatch produced **14 such failures out of 26 files**, all from the runner image's 320×640 mdpi AVD. `tool/ci_emulator_config.sh` pins the AVD's `config.ini` and `assert_viewport()` in `tool/run_integration_tests.sh` fails the run loudly on a mismatch — **do not remove the assertion**: it turns a 14-file mystery into a one-line diagnosis. Two traps: (a) an AVD with an SDK **hardware profile** (`hw.device.name`/`hw.device.hash2`/`hw.device.manufacturer`) ignores `hw.lcd.*` — the profile wins, so the script strips the triple; (b) a `wm size`/`wm density` **override** changes what the app sees and persists across emulator restarts — the assertion clears it. The size must live in the AVD config, not a command-line flag: the runner restarts the emulator per file with `-avd <name>` and no skin flags.
- **An E2E file that touches the app's private storage must start from a clean device — the storage survives an emulator restart.** `clearAccountData` wipes Firestore; it does **not** touch the app's files. `full_backup_test` wrote an automatic snapshot into the app's documents directory, then the *next* run found that stale snapshot still there: the shrink-guard correctly refused to overwrite the "more complete" copy (overwriting it is what destroyed the only local backup on 2026-10-21), so the write returned false and the file failed on its second run while passing on the first. The fix belongs in the **test**, not in the guard — clear the storage (`FullBackupService.clearLocalSnapshot`) before and after the assertions. Never weaken a data-loss guard to make a test pass.

## When in doubt

Tests are contracts — read the relevant one before changing control flow, CI, rules, or backup code: `early_return_guard_test`, `feature_flags_test`, `feature_gate_test`, `ci_workflow_contract_test`, `firestore_indexes_test`, `platform_contract_test`, `architecture_contract_test`, `test_seam_hygiene_test`, `net_money_consistency_test`, `app_analytics_test`, `local_backup_*`, `backup_identity_remap_test`. Security/entitlement reasoning: `docs/THREAT_MODEL_entitlement.md`, `docs/LEARNINGS_security_review.md`. Goal savings / emergency-fund cash / CI green-state reasoning: `docs/LEARNINGS_goal_savings_and_emergency_fund.md`.

**A global test seam is global state.** A `@visibleForTesting` static field that a test assigns must be put back in that test file's `tearDown` — otherwise the next test in the file inherits it and fails on a line that has nothing to do with the seam. `test/test_seam_hygiene_test.dart` checks every seam: it fails if a seam is added without being listed, and if a test file assigns one without resetting it. Add new seams to `_seams` in that file in the same change.

