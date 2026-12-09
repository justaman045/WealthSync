#!/usr/bin/env bash
# Runs the integration-test suite one file at a time so a single hung file
# (test-body or app-connect level) can never block the rest of the suite. Each
# file gets a hard `timeout`; screenshots are pulled from the emulator after
# every file so a later failure can't lose earlier files' images. The exit code
# is non-zero if ANY file failed or was killed — the workflow gates the release
# build on this job passing.
#
# If a file fails because the emulator's adb connection dropped (gfxstream
# wedges on this headless setup), the device is recovered once and the file is
# retried, so one emulator hiccup can't cascade into "no device found" failures
# for every remaining file. Real test failures (device still reachable, test
# events emitted) are NOT retried — a genuine bug should not silently double
# its CI time.
#
# The one exception is a launch-level failure (device still reachable): the 15m
# timeout kill (exit 124) signals the app froze/ANR'd under the software
# renderer and never printed a result, and an empty reporter file signals the
# app never connected or the tool died before any output. Both can leave the
# emulator in a bad state, so they are retried once on a fresh qemu — a genuine
# bug will just fail the retry too. A failure that also took the device offline
# flows through the recovery path instead.
#
# Recovery only helps an adb wedge — it can never revive a dead emulator
# PROCESS (qemu gone, port 5554 refused). If recovery fails once, the emulator
# is presumed dead and every remaining file is skipped fast (a ~2 min tail)
# instead of burning ~85 s of futile recovery per file.
#
# Credentials come from the environment (set as step env on the calling
# workflow), never interpolated into this file.
#
# Invoked as a single `bash tool/run_integration_tests.sh` line because
# reactivecircus/android-emulator-runner executes its `script:` input one line
# at a time via `/usr/bin/sh -c`, which cannot carry multi-line loops.
set -e

mkdir -p build/report/parts build/report/screenshots
# Purge stale per-file reporter JSON. A file skipped because the emulator died
# writes no new JSON, so last run's file would otherwise be parsed by
# generate_test_report.dart and rendered as a green PASS for a run that never
# happened. The parts dir must be empty at the start.
# The per-file logs are purged for the same reason: a stale log would make
# file_hit_network_failure misread a fresh run as a network failure.
rm -f build/report/parts/*.json build/report/parts/*.log

# Purge stale screenshots — BOTH on the host and on the device.
#
# The host copy used to be kept across runs and pull_screenshots skipped any
# file that already existed and was non-empty. That made a re-run show the
# PREVIOUS run's image: a failure in run 4 rendered run 3's screenshot, which
# hid the real failure and sent the diagnosis in the wrong direction. The
# device copy has the same problem for a different reason — the emulator is
# restarted between files, and a killed qemu loses its disk write-back, so the
# device may still hold an image from an earlier file of THIS run.
rm -f build/report/screenshots/*.png
# The device-side cache lives in the app's private storage, so it is only
# reachable through `run-as` (and only while the app package exists). A
# failure here is not fatal: the pull just finds nothing to copy.
adb shell run-as "app.vercel.justaman045.money_control" \
  rm -rf cache/screenshots 2>/dev/null || true
adb shell run-as "app.vercel.justaman045.money_control" \
  mkdir -p cache/screenshots 2>/dev/null || true

# True when the emulator is reachable AND not offline ("adb: device offline"
# shows up in `adb devices` as the state "offline").
device_ok() {
  adb devices 2>/dev/null | grep -qE '^emulator-5554[[:space:]]+device$'
}

# Re-establishes the adb connection to a wedged emulator and waits for Android
# to fully boot. Returns 0 on success, 1 if the device never comes back.
recover_device() {
  echo "Recovering emulator adb connection..."
  adb reconnect 2>/dev/null || true
  sleep 3
  if ! device_ok; then
    adb kill-server 2>/dev/null || true
    adb start-server 2>/dev/null || true
  fi
  # wait-for-device can block forever on a dead emulator — bound it and let the
  # poll loop below decide whether the device actually came back.
  timeout 20 adb wait-for-device 2>/dev/null || true
  for _ in $(seq 1 30); do
    if device_ok && [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
      echo "Emulator back online."
      return 0
    fi
    sleep 2
  done
  echo "Emulator did not recover."
  return 1
}

# Kills the emulator process and launches a fresh one. Host-side gfxstream/GL
# state accumulates across app launches and deterministically killed the qemu
# process in three consecutive CI runs — a fresh qemu process resets all of it
# so every file runs as the first app instance. (The worst offenders were the
# Analytics / AI Insights screens; those tests are split into short per-screen
# files so no file renders the heavy charts long enough to hit the crash.) Flags
# mirror the action's emulator-options in flutter_build.yml (plus -no-snapshot
# for a deterministic cold boot). Only useful when a qemu process actually
# exists to restart; on a truly dead emulator this can revive it, so the caller
# can retry the current file after a full restart.
#
# GPU mode: `swiftshader_indirect` is the emulator's legacy software-renderer
# alias (it resolves to `swiftshader`; `emulator -help-gpu` on emulator 37
# still accepts it) and is what CI has always booted with, so it stays the
# default here too.
#
# It is an env var because it is NOT portable: the software renderer
# segfaults on some desktop graphics stacks. Verified on a workstation with
# KVM: the emulator died with SIGSEGV before it ever registered with adb, so
# EVERY remaining file was skipped as "emulator dead" and the run reported
# "0 failed, 22 skipped" instead of the truth. A machine with a usable GPU
# must set E2E_GPU_MODE=host — the workflow's emulator-options and this script
# read the same variable, so the action's launch and these per-file restarts
# can never disagree.
E2E_GPU_MODE="${E2E_GPU_MODE:-swiftshader_indirect}"

# The viewport the E2E suite is written against: 1080x2400 @ 420dpi is
# 411x914 logical pixels. The same numbers are used by
# tool/ci_emulator_config.sh, which pins the AVD's config.ini, so the
# runner and the AVD config cannot drift apart.
E2E_EXPECT_WIDTH="${E2E_EXPECT_WIDTH:-1080}"
E2E_EXPECT_HEIGHT="${E2E_EXPECT_HEIGHT:-2400}"
E2E_EXPECT_DENSITY="${E2E_EXPECT_DENSITY:-420}"

# Fails loudly when the emulator's screen is not the viewport the suite was
# written against.
#
# WHY: a viewport mismatch is SILENT. The app still runs, the tests still
# launch, and the failures look like app bugs:
#
#   * a form field that scrolls out of view makes the tap miss it, the IME
#     never attaches, and the file dies with "Could not enter ... The IME
#     never attached to the field";
#   * a card that never renders makes the file time out waiting for it.
#
# The first CI dispatch produced 14 such failures out of 26 files — all of
# them caused by the runner image's 320x640 mdpi AVD against a suite written
# for 411x914. One loud line here turns that class of mystery into a
# one-line diagnosis.
#
# A `wm size`/`wm density` OVERRIDE is reported and then cleared: the
# override is what the app actually sees (the effective display is the
# override, not the physical one), and it persists in the device's settings
# across emulator restarts — so a stale override from an earlier session
# silently changes the layout. Clearing it makes the numbers below describe
# what the app will really get.
assert_viewport() {
  # No device means no viewport to assert. The runner does not boot the
  # emulator itself for the first file (the CI action boots it; locally the
  # developer's own emulator is already running), so an unreachable device
  # here is normal — the per-file device-recovery path handles it. Failing
  # with a viewport error would be a misleading diagnosis.
  if ! device_ok; then
    echo "Viewport check skipped: no emulator reachable yet."
    return 0
  fi

  local raw_size raw_density
  raw_size="$(adb shell wm size 2>/dev/null | tr -d '\r')"
  raw_density="$(adb shell wm density 2>/dev/null | tr -d '\r')"

  if echo "$raw_size" | grep -qi 'override' || echo "$raw_density" | grep -qi 'override'; then
    echo "::warning::the emulator had a wm size/density override, which silently changes the layout the app sees. Clearing it."
    echo "::warning::$raw_size"
    echo "::warning::$raw_density"
  fi
  # `wm size reset` / `wm density reset` are no-ops when nothing is
  # overridden, and they fail harmlessly on a device that does not support
  # them.
  adb shell wm size reset >/dev/null 2>&1 || true
  adb shell wm density reset >/dev/null 2>&1 || true

  local size density
  size="$(adb shell wm size 2>/dev/null | tr -d '\r')"
  density="$(adb shell wm density 2>/dev/null | tr -d '\r')"

  # "Physical size: 1080x2400" -> "1080x2400"
  local got_w got_h got_d
  got_w="$(echo "$size" | grep -i 'physical size' | head -1 | sed -nE 's/.*: *([0-9]+)x([0-9]+).*/\1/p')"
  got_h="$(echo "$size" | grep -i 'physical size' | head -1 | sed -nE 's/.*: *([0-9]+)x([0-9]+).*/\2/p')"
  got_d="$(echo "$density" | grep -i 'physical density' | head -1 | sed -nE 's/.*: *([0-9]+).*/\1/p')"

  if [ "$got_w" = "$E2E_EXPECT_WIDTH" ] && [ "$got_h" = "$E2E_EXPECT_HEIGHT" ] \
     && [ "$got_d" = "$E2E_EXPECT_DENSITY" ]; then
    echo "Viewport OK: ${got_w}x${got_h} @ ${got_d}dpi "\
"($(python3 -c "print(f'{${got_w}/(${got_d}/160):.0f}x{${got_h}/(${got_d}/160):.0f}')") logical)."
    return 0
  fi

  echo "::error::emulator viewport is ${got_w}x${got_h} @ ${got_d}dpi, but the E2E suite expects ${E2E_EXPECT_WIDTH}x${E2E_EXPECT_HEIGHT} @ ${E2E_EXPECT_DENSITY}dpi."
  echo "::error::A viewport mismatch makes form fields scroll out of view and cards never render, which surfaces as bogus app failures (a missed tap -> \"The IME never attached to the field\", or a timeout waiting for a card)."
  echo "::error::Fix: run tool/ci_emulator_config.sh against the AVD, or export E2E_EXPECT_WIDTH/HEIGHT/DENSITY to match the screen the suite was written for."
  return 1
}

# Turns the device's location service OFF.
#
# WHY: the Wealth Builder resolves the user's city before it draws ANY
# content (the targets must not be derived from the national baseline and
# then patched). That lookup asks for the runtime location permission when it
# has not been granted yet, and the permission prompt is MODAL: until the
# user answers it the lookup never completes, so the screen stays on its
# skeleton grid — forever, because an automated test has nobody to tap
# "Allow". On CI that made every wealth file fail with "Timed out waiting
# for ... 'FD / RD'" while the screen was still showing skeletons.
#
# With the location service off there is no position to obtain, so the app
# never asks for the permission and falls back to the national baseline
# immediately. The geo resolution itself is covered by the unit tests
# (test/geo_service_test.dart); no E2E file asserts on the detected city.
#
# The setting lives in the device's settings database and therefore survives
# the per-file emulator restarts. Applying it again after every boot keeps
# that guarantee explicit.
disable_location_service() {
  adb shell settings put secure location_mode 0 >/dev/null 2>&1 || true
}

# Makes sure the app package EXISTS on the device.
#
# `adb shell pm grant` only works on an installed package, and `flutter test`
# installs the APK as part of running a file — i.e. AFTER the moment we would
# want to grant the permissions. So the package has to be there first.
#
# The install is a placeholder: `flutter test` rebuilds and reinstalls the
# same APK (with `--no-uninstall`, i.e. `adb install -r`, which PRESERVES the
# runtime permissions — verified on the emulator). Only the package's
# existence matters here, not its code.
ensure_app_installed() {
  local pkg="app.vercel.justaman045.money_control"
  if adb shell pm path "$pkg" 2>/dev/null | grep -q '^package:'; then
    return 0
  fi
  local apk="build/app/outputs/flutter-apk/app-debug.apk"
  if [ ! -f "$apk" ]; then
    echo "Preparing the app: building the debug APK so the package can be installed..."
    flutter build apk --debug >/dev/null 2>&1 || {
      echo "::warning::could not build the debug APK for the pre-install; the permissions may have to be granted by the app itself."
      return 1
    }
  fi
  adb install -r "$apk" >/dev/null 2>&1 || {
    echo "::warning::could not pre-install the debug APK; the permissions may have to be granted by the app itself."
    return 1
  }
  return 0
}

# Grants the runtime permissions the app would otherwise ask for at runtime.
#
# WHY: the location permission prompt is MODAL. An automated test has nobody
# to tap "Allow", so the app's first render — which waits for the geo lookup
# — never completes and the whole Wealth Builder stays on its skeleton grid.
# That is what failed 6 of the 26 CI files.
#
# The app no longer depends on the grant (it checks whether the location
# service is even on, and bounds the permission request), but a granted
# permission removes the prompt entirely, which is deterministic instead of
# timing-dependent.
#
# `pm clear` (the launch-retry path) resets the runtime permissions, so this
# has to run again after it.
grant_runtime_permissions() {
  local pkg="app.vercel.justaman045.money_control"
  adb shell pm grant "$pkg" android.permission.ACCESS_FINE_LOCATION >/dev/null 2>&1 || true
  adb shell pm grant "$pkg" android.permission.ACCESS_COARSE_LOCATION >/dev/null 2>&1 || true
}

# Prepares the device for a file: the app is installed, its runtime
# permissions are granted and the location service is off.
#
# Called for EVERY file (and every retry) rather than once: the per-file
# emulator restart and the `pm clear` on the launch-retry path both undo the
# grant.
prepare_app() {
  disable_location_service
  ensure_app_installed || true
  grant_runtime_permissions
}

# Boots one qemu and waits for it to report boot_completed. Returns 0 on
# success. Split out so restart_emulator can retry a transient boot failure.
_launch_and_wait() { # avd_name emulator_bin
  local avd_name="$1"
  local emulator_bin="$2"
  nohup "$emulator_bin" -port 5554 -avd "$avd_name" \
    -no-snapshot -no-window -gpu "$E2E_GPU_MODE" -noaudio -no-boot-anim \
    -camera-back none -no-metrics -cores 4 >/tmp/emulator-restart.log 2>&1 &
  # 45*2s (90s) was tuned for CI's headless software-rendered AVD. A real
  # hardware-accelerated AVD (a developer's own) takes noticeably longer to
  # reach boot_completed, so it was declared dead while still booting and every
  # remaining file got skipped. Allow an env-overridable window instead.
  local boot_tries="${E2E_BOOT_TRIES:-45}"
  for _ in $(seq 1 "$boot_tries"); do
    if device_ok && [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
      echo "Emulator restarted and booted."
      disable_location_service
      if [ "${E2E_SKIP_VIEWPORT_CHECK:-0}" != "1" ]; then
        assert_viewport || return 2
      fi
      return 0
    fi
    sleep 2
  done
  return 1
}

restart_emulator() {
  echo "Restarting emulator (fresh qemu process, gpu=$E2E_GPU_MODE)..."
  adb -s emulator-5554 emu kill 2>/dev/null || true
  # Wait for the old process to fully exit and release port 5554.
  for _ in $(seq 1 15); do
    if ! adb devices 2>/dev/null | grep -q '^emulator-5554'; then
      break
    fi
    sleep 2
  done
  sleep 2
  # Clear stale AVD/qemu locks left behind by a crashed boot. Without this the
  # new qemu fails to bind port 5554 and every remaining file is skipped — the
  # exact cascade this function exists to prevent.
  #
  # The AVD name is env-overridable because CI's runner image ships an AVD named
  # `test` while a developer's machine almost never does (e.g. Medium_Phone).
  # Hard-coding it meant a local run killed the emulator, failed to find `test`,
  # and then SKIPPED every remaining file as "emulator dead".
  local avd_name="${E2E_AVD_NAME:-test}"
  rm -f "$HOME/.android/avd/$avd_name.avd/multiinstance.lock" \
        "$HOME/.android/avd/$avd_name.avd/hardware-qemu.ini.lock" 2>/dev/null || true
  rm -rf "/run/user/$(id -u)/avd/running" 2>/dev/null || true
  # The emulator binary location varies by machine; honour the SDK root env vars
  # the Android tooling exports, the common per-user SDK install, and PATH before
  # giving up. A bare `command -v emulator` alone was why a local restart bailed.
  local emulator_bin="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}/emulator/emulator"
  if [ ! -x "$emulator_bin" ]; then
    emulator_bin="$HOME/Android/Sdk/emulator/emulator"
  fi
  if [ ! -x "$emulator_bin" ]; then
    emulator_bin="$(command -v emulator || true)"
  fi
  if [ -z "$emulator_bin" ] || [ ! -x "$emulator_bin" ]; then
    echo "Emulator binary not found (looked under \$ANDROID_SDK_ROOT/\$ANDROID_HOME, \$HOME/Android/Sdk, and \$PATH)."
    return 1
  fi
  if ! "$emulator_bin" -list-avds 2>/dev/null | grep -qx "$avd_name"; then
    echo "AVD '$avd_name' not found (set E2E_AVD_NAME to override). Available:"
    "$emulator_bin" -list-avds 2>/dev/null | sed 's/^/  /'
    return 1
  fi
  # Two attempts: a cold boot can lose a race with a dying qemu that still
  # holds port 5554, and giving up there skipped every remaining file.
  local attempt
  for attempt in 1 2; do
    _launch_and_wait "$avd_name" "$emulator_bin"
    local rc=$?
    if [ "$rc" -eq 0 ]; then
      return 0
    fi
    if [ "$rc" -eq 2 ]; then
      # The viewport is wrong. Retrying the boot cannot fix it (the screen
      # comes from the AVD config), and every file would fail the same way,
      # so stop instead of burning the rest of the run.
      echo "Emulator booted but the viewport is wrong — aborting the suite."
      return 2
    fi
    echo "Emulator boot attempt $attempt failed."
    adb -s emulator-5554 emu kill 2>/dev/null || true
    sleep 3
    rm -f "$HOME/.android/avd/$avd_name.avd/multiinstance.lock" \
          "$HOME/.android/avd/$avd_name.avd/hardware-qemu.ini.lock" 2>/dev/null || true
  done
  echo "Emulator restart failed."
  return 1
}

# Waits for the emulator to actually reach the internet before a test file runs.
#
# A cold-booted AVD (and `restart_emulator`, which boots a new qemu per file)
# can report `sys.boot_completed=1` while DNS is still unpopulated. The app then
# fails EVERY Firebase call with `UnknownHostException: Unable to resolve host
# "firestore.googleapis.com"`, surfacing as `AuthErrorCodes.NETWORK_REQUEST_FAILED`
# on the login call — which looks like an auth bug but is pure infrastructure.
# Resolving the name (not just pinging an IP) is the check that matters, since
# plain IP reachability succeeds while DNS is still broken.
#
# BOTH hosts are probed. Firestore alone is not enough: the auth endpoint
# (www.googleapis.com) is a different name and can fail on its own — a run
# failed with "Failed to connect to www.googleapis.com/2001:4860:4841:400:::443"
# (an IPv6 route the emulator has no path for) while Firestore resolved fine.
# Probing only Firestore let that file start and fail 11 minutes later with an
# "Unhandled auth error" that looked like an app bug.
#
# Returns 0 once resolvable; non-zero after [tries] attempts. Callers warn
# rather than hard-fail, because a genuinely offline device should still run
# the offline-capable files instead of skipping the whole suite.
wait_for_connectivity() { # [tries]
  local tries="${1:-15}"
  local host
  for _ in $(seq 1 "$tries"); do
    local ok=1
    # `ping -c1 <hostname>` performs both a DNS lookup and a reachability test.
    for host in firestore.googleapis.com www.googleapis.com; do
      if ! adb shell ping -c 1 -W 2 "$host" >/dev/null 2>&1; then
        ok=0
        break
      fi
    done
    if [ "$ok" = "1" ]; then
      return 0
    fi
    sleep 2
  done
  return 1
}

# Nudges the device's connectivity back on. A fresh AVD sometimes comes up with
# the radio/wifi datapath down; toggling data forces Android to re-evaluate.
ensure_connectivity() {
  if wait_for_connectivity 3; then
    return 0
  fi
  echo "Connectivity not ready — re-enabling data and retrying..."
  adb shell svc wifi enable >/dev/null 2>&1 || true
  adb shell svc data enable >/dev/null 2>&1 || true
  adb shell cmd connectivity airplane-mode disable >/dev/null 2>&1 || true
  if wait_for_connectivity 15; then
    echo "Connectivity restored."
    return 0
  fi
  echo "WARNING: emulator cannot resolve firestore.googleapis.com /"
  echo "WARNING: www.googleapis.com — Firebase-backed tests in this file will"
  echo "WARNING: likely fail with NETWORK_REQUEST_FAILED."
  return 1
}

# Test files that exercise Pro feature flows must run against the PRO account
# (PRO_TEST_EMAIL/PRO_TEST_PASSWORD); everything else runs against the FREE
# account (TEST_EMAIL/TEST_PASSWORD). The two accounts are never shared — the
# free account is force-reset by the harness, the pro account is configured
# out-of-band in the Firebase console. Add new *pro* files to this list.
#
# Matched as whole words ("$name" surrounded by spaces), NOT substring: a
# substring match made any future file whose name is contained in a Pro entry
# (e.g. features_test inside pro_features_test) silently run as PRO.
PRO_FILES="subscription_flow_test budget_categories_test goals_challenges_test lent_money_split_bill_test subscription_screen_test pro_features_test"

is_pro_file() { # name
  case " $PRO_FILES " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

run_file() {
  local f="$1"
  local name="$2"
  local email="$TEST_EMAIL"
  local password="$TEST_PASSWORD"
  if is_pro_file "$name"; then
    email="$PRO_TEST_EMAIL"
    password="$PRO_TEST_PASSWORD"
    echo "=== $name: PRO account ($PRO_TEST_EMAIL)"
  else
    echo "=== $name: free account"
  fi
  # E2E_ALLOW_WIPE enables the harness's destructive clearAccountData. It is
  # opt-in and defaults to OFF because the same code path runs against the Pro
  # account, which holds real data — an implicit wipe once destroyed 791 live
  # transactions with no restore path. CI sets it explicitly (its accounts are
  # disposable); a developer pointing this at a real account must not.
  #
  # The output is teed into a per-file log so a NETWORK/auth-transport failure
  # can be told apart from a genuine assertion failure (see
  # file_hit_network_failure). tee keeps the console output live.
  #
  # The device is prepared BEFORE the run: the app package must exist so the
  # runtime permissions can be granted, and a granted location permission
  # means the app never raises the MODAL permission prompt that would
  # otherwise leave the Wealth Builder on its skeleton grid forever.
  prepare_app
  # The per-file timeout has to cover the SLOWEST file on the slowest
  # renderer. `wealth_sweep_1/2/3_test` each drive seven add-verify-delete
  # round trips through the Wealth Builder; on CI's software renderer that
  # took 14+ minutes, and the 15-minute kill landed DURING the finalization
  # of a test that had already passed ("##[group***✅" then
  # "🎉 0 tests passed.") — the runner then reported a launch-level failure
  # for a green test. The timeout is therefore generous and overridable.
  timeout "${E2E_FILE_TIMEOUT_MIN:-25}m" flutter test "$f" -d emulator-5554 --no-uninstall \
    --dart-define=TEST_EMAIL="$email" \
    --dart-define=TEST_PASSWORD="$password" \
    --dart-define=PRO_TEST_EMAIL="$PRO_TEST_EMAIL" \
    --dart-define=PRO_TEST_PASSWORD="$PRO_TEST_PASSWORD" \
    --dart-define=E2E_ALLOW_WIPE="${E2E_ALLOW_WIPE:-false}" \
    --dart-define=FIREBASE_API_KEY_WEB="${FIREBASE_API_KEY_WEB:-}" \
    --dart-define=FIREBASE_API_KEY_ANDROID="${FIREBASE_API_KEY_ANDROID:-}" \
    --dart-define=FIREBASE_API_KEY_IOS="${FIREBASE_API_KEY_IOS:-}" \
    --file-reporter "json:build/report/parts/$name.json" \
    2>&1 | tee "build/report/parts/$name.log"
  return "${PIPESTATUS[0]}"
}

# True when the file's log shows a transport-level failure (the emulator could
# not reach Firebase) rather than an assertion failure.
#
# A freshly (re)booted emulator sometimes has no route to the AUTH endpoint
# even though Firestore resolves: a run failed with "Failed to connect to
# www.googleapis.com/2001:4860:4841:400:::443" (an IPv6 route the emulator has
# no path for) and then reported "Home screen (Total Balance) was not reached.
# auth=null verified=null uid=null" after eleven minutes — which reads like an
# app bug but is pure infrastructure. Those files are retried on a fresh qemu
# exactly like a launch-level failure; a genuine bug fails the retry too.
file_hit_network_failure() {
  local name="$1"
  local log="build/report/parts/$name.log"
  [ -f "$log" ] || return 1
  grep -qE 'Unhandled auth error|NETWORK_REQUEST_FAILED|Failed to connect to|Unable to resolve host|auth=null verified=null' "$log"
}

pull_screenshots() {
  local pkg="app.vercel.justaman045.money_control"
  adb shell run-as "$pkg" ls -1 cache/screenshots 2>/dev/null | while read -r g; do
    # Always re-pull: the host copy may be from an earlier run (the stale
    # image masked a real failure), and the device copy is the newer one.
    #
    # Pull to a temp file first: the redirection creates the destination before
    # adb runs, so a wedged device would leave an empty file in place. An
    # empty pull is discarded and the previous host image is left alone.
    local tmp="build/report/screenshots/.$g.tmp"
    if adb exec-out run-as "$pkg" cat "cache/screenshots/$g" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
      mv "$tmp" "build/report/screenshots/$g"
    else
      rm -f "$tmp"
    fi
  done
  echo "--- screenshots pulled so far: $(ls build/report/screenshots/*.png 2>/dev/null | wc -l)"
}

# Optional subset filter: a space-separated list of `integration_test/` file
# names. The release gate uses it to run the four session/data-loss-critical
# files on every master push (~35 min) instead of the full 25-file suite, which
# stays nightly. Unset/empty keeps the whole-suite behaviour.
#
# Validated up front: a typo in E2E_FILES must fail the job, not silently run
# zero files and report success (the exact false-green this runner exists to
# prevent).
if [ -n "${E2E_FILES:-}" ]; then
  TEST_FILES=""
  for wanted in $E2E_FILES; do
    if [ ! -f "integration_test/$wanted" ]; then
      echo "ERROR: E2E_FILES names a missing test file: $wanted"
      exit 2
    fi
    TEST_FILES="$TEST_FILES integration_test/$wanted"
  done
  echo "E2E_FILES subset: $E2E_FILES"
else
  TEST_FILES=$(ls integration_test/*_test.dart)
fi

# Record EXACTLY which files this run was scoped to, BEFORE the first file
# runs, so the report generator can tell the two apart:
#
#   * a file that was NOT selected  -> not a failure, just not in this run
#   * a file that WAS selected but produced no result -> an ERROR
#
# The report used to assume the run covered every file in integration_test/,
# so a subset run (the master-push release gate) marked the 22 unselected
# files as INTERRUPTED — a false red — while still reporting "0 failed,
# 0 skipped" and exiting 0. The manifest gives the report the real scope.
#
# It is written here, before anything can fail, so even an aborted run leaves
# the scope behind for the report to read.
#
# `$TEST_FILES` is expanded WITHOUT quotes on purpose: the helper takes one
# file per argument, and a single joined string would become one line.
bash tool/write_e2e_scope_manifest.sh build/report/selected_files.txt $TEST_FILES
echo "Scope manifest: build/report/selected_files.txt ($(wc -l < build/report/selected_files.txt) file(s))"

FLUTTER_EXIT=0
EMULATOR_DEAD=0
DEAD_SINCE=""
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
FIRST_FILE=1

# The first file runs on the emulator that was already up when this script
# started (the CI action boots it; locally the developer's own emulator is
# running). Every later file gets a fresh qemu, and `_launch_and_wait`
# asserts the viewport after each of those boots — so the FIRST file needs
# its own check here, or a wrong screen would only be caught from the
# second file onwards.
#
# A mismatch aborts the whole run: every file would fail the same way, and
# the failures look like app bugs (a missed tap -> "The IME never attached
# to the field", or a timeout waiting for a card that never rendered). One
# clear line here beats 14 mysterious ones.
if [ "${E2E_SKIP_VIEWPORT_CHECK:-0}" != "1" ]; then
  if ! assert_viewport; then
    echo "ERROR: aborting the suite — the emulator viewport is not the one the E2E suite was written for."
    exit 2
  fi
fi
# The first file runs on the emulator the CI action booted; the per-file
# restarts re-apply this in _launch_and_wait. `prepare_app` (called from
# `run_file`) is what installs the app and grants the runtime permissions
# for EVERY file and every retry.

for f in $TEST_FILES; do
  name=$(basename "$f" .dart)
  if [ "$EMULATOR_DEAD" = "1" ]; then
    echo "SKIP: $name (emulator confirmed dead after $DEAD_SINCE — no recovery attempt)."
    FLUTTER_EXIT=1
    SKIP_COUNT=$((SKIP_COUNT + 1))
    continue
  fi
  # Host GL state accumulates across app launches and killed the emulator at
  # the second file in three consecutive runs — give every file after the first
  # a fresh qemu process so each runs as a first app instance. The action's
  # emulator (booted fresh before the script runs) covers the first file.
  #
  # E2E_NO_RESTART=1 skips the per-file restart. That is the right choice on a
  # hardware-accelerated local emulator, where the host-GL accumulation this
  # guards against does not occur — and where restarting would destroy the
  # developer's own booted AVD and its login session.
  if [ "$FIRST_FILE" = "0" ] && [ "${E2E_NO_RESTART:-0}" != "1" ]; then
    restart_emulator
    restart_rc=$?
    if [ "$restart_rc" -ne 0 ]; then
      FLUTTER_EXIT=1
      if [ "$restart_rc" -eq 2 ]; then
        # The viewport is wrong: every remaining file would fail the same
        # way. Stop with one clear message instead of 14 mysterious ones.
        echo "ERROR: aborting the suite — the emulator viewport is not the one the E2E suite was written for."
        exit 2
      fi
      EMULATOR_DEAD=1
      DEAD_SINCE="$name"
      SKIP_COUNT=$((SKIP_COUNT + 1))
      echo "FAIL: $name (emulator restart failed — treating emulator as dead; remaining files will be skipped fast)."
      continue
    fi
  fi
  FIRST_FILE=0
  # Gate every file on real connectivity: a freshly booted qemu can report
  # boot_completed while DNS is still dead, and the resulting Firebase failures
  # look like auth bugs. Warn (don't skip) — offline-capable files still run.
  ensure_connectivity || true
  echo "=== Running $name ==="
  RC=0
  run_file "$f" "$name" || RC=$?
  if [ "$RC" -eq 0 ]; then
    PASS_COUNT=$((PASS_COUNT + 1))
  elif device_ok && { [ "$RC" = "124" ] || [ ! -s "build/report/parts/$name.json" ]; }; then
    # Launch-level failure: either the per-file timeout killed the file (the
    # app froze/ANR'd under the software renderer and never printed a result)
    # or the run ended without a single test event (the app never connected or
    # the tool died before any output). Both can leave the emulator in a bad
    # state, so retry once on a fresh qemu — a genuine bug will just fail the
    # retry too. A hang where the device ALSO went offline falls through to
    # the offline-recovery path below.
    if [ "$RC" = "124" ]; then
      launch_reason="${E2E_FILE_TIMEOUT_MIN:-25}m timeout, device reachable (hang)"
    else
      launch_reason="no test events, device reachable"
    fi
    echo "FAIL: $name ($launch_reason — restarting emulator and retrying once)."
    if restart_emulator; then
      pull_screenshots
      # Wipe the app's PRIVATE storage before the retry. A launch-level
      # failure can be caused by state the previous file left in the app's
      # own storage (a half-written local backup, a stale snapshot, a
      # SharedPreferences entry): the storage survives the emulator restart,
      # so a retry without this inherits exactly the state that broke the
      # launch. `pm clear` only touches the app's sandbox — the Firestore
      # account data is unaffected, and the test signs in again.
      adb shell pm clear app.vercel.justaman045.money_control >/dev/null 2>&1 || true
      # `pm clear` resets the runtime permissions too, so `prepare_app` (in
      # `run_file`) has to grant them again before the retry launches.
      RC2=0
      run_file "$f" "$name" || RC2=$?
      if [ "$RC2" -eq 0 ]; then
        PASS_COUNT=$((PASS_COUNT + 1))
        echo "PASS on launch-retry: $name"
      else
        FLUTTER_EXIT=1
        FAIL_COUNT=$((FAIL_COUNT + 1))
        echo "FAIL on launch-retry: $name"
      fi
    else
      EMULATOR_DEAD=1
      DEAD_SINCE="$name"
      FLUTTER_EXIT=1
      echo "FAIL: $name (emulator restart failed after launch-level failure — treating emulator as dead; remaining files will be skipped fast)."
    fi
  elif device_ok; then
    # Device reachable and the run produced real test events. Before calling
    # it a genuine test failure, check whether the log shows a transport-level
    # failure (the emulator could not reach Firebase): those are retried on a
    # fresh qemu, exactly like a launch-level failure.
    if file_hit_network_failure "$name"; then
      echo "FAIL: $name (network/auth transport failure — restarting emulator and retrying once)."
      if restart_emulator; then
        pull_screenshots
        RC2=0
        run_file "$f" "$name" || RC2=$?
        if [ "$RC2" -eq 0 ]; then
          PASS_COUNT=$((PASS_COUNT + 1))
          echo "PASS on network-retry: $name"
        else
          FLUTTER_EXIT=1
          FAIL_COUNT=$((FAIL_COUNT + 1))
          echo "FAIL on network-retry: $name"
        fi
      else
        EMULATOR_DEAD=1
        DEAD_SINCE="$name"
        FLUTTER_EXIT=1
        FAIL_COUNT=$((FAIL_COUNT + 1))
        echo "FAIL: $name (emulator restart failed after a network failure — treating emulator as dead; remaining files will be skipped fast)."
      fi
    else
      # Device reachable and the run produced real test events → this is a
      # genuine test failure, not emulator loss.
      FLUTTER_EXIT=1
      FAIL_COUNT=$((FAIL_COUNT + 1))
      echo "FAIL: $name (test failure, device reachable — no retry)."
    fi
  else
      echo "FAIL: $name (device offline — attempting one recovery + retry)."
      if recover_device; then
        pull_screenshots
        if run_file "$f" "$name"; then
          PASS_COUNT=$((PASS_COUNT + 1))
          echo "PASS on retry: $name"
        else
          FLUTTER_EXIT=1
          FAIL_COUNT=$((FAIL_COUNT + 1))
          echo "FAIL on retry: $name"
        fi
      elif restart_emulator; then
        pull_screenshots
        if run_file "$f" "$name"; then
          PASS_COUNT=$((PASS_COUNT + 1))
          echo "PASS on restart-retry: $name"
        else
          FLUTTER_EXIT=1
          FAIL_COUNT=$((FAIL_COUNT + 1))
          echo "FAIL on restart-retry: $name"
        fi
      else
        EMULATOR_DEAD=1
        DEAD_SINCE="$name"
        FLUTTER_EXIT=1
        echo "FAIL: $name (emulator unreachable after recovery and restart — treating emulator as dead; remaining files will be skipped fast)."
      fi
  fi
  pull_screenshots
done

echo "=== Suite finished ==="
echo "Integration passed: $PASS_COUNT -- failed: $FAIL_COUNT -- skipped: $SKIP_COUNT"
exit $FLUTTER_EXIT
