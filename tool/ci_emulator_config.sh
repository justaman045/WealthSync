#!/usr/bin/env bash
# Pins the CI emulator's screen to the viewport the E2E suite is written
# against: 1080x2400 @ 420dpi -> 411x914 logical pixels.
#
# WHY: the GitHub runner image's AVD is created WITHOUT a hardware profile
# (the action's `profile` input is unset), so it gets the Android SDK's
# default 320x640 mdpi screen. That is 411x914 on a developer machine and
# 320x640 in CI — a completely different layout, and the E2E suite had never
# run in CI before, so the mismatch was invisible until the first CI
# dispatch:
#
#   * the Add-Transaction form's Amount row scrolls out of view (the test
#     taps the Category chip first, which scrolls the form down). The scroll
#     helper could only ever scroll DOWN, so it could not bring the Amount
#     field back, the tap missed it, the IME never attached and the file
#     died with "Could not enter ... The IME never attached to the field";
#   * the Wealth grid's asset cards never came into view, so four more files
#     timed out waiting for "FD / RD" / "PPF" / "Loans / Liabilities".
#
# WHY THE AVD CONFIG AND NOT A COMMAND-LINE FLAG: the size has to apply to
# EVERY launch, not just the first one. `tool/run_integration_tests.sh`
# restarts the emulator between files with `-avd <name>` and no skin flags,
# so a flag on the action's launch would leave the rest of the suite on a
# different screen than the first file.
#
# WHY hw.device.* IS STRIPPED: when an AVD carries an SDK hardware profile
# (hw.device.name / hw.device.hash2 / hw.device.manufacturer), the profile
# wins over hw.lcd.* — editing hw.lcd.* then has NO effect and the emulator
# silently boots at the profile's size. CI's AVD has no profile, but a
# developer running this script against a profile-based AVD would hit that
# trap, so the triple is dropped to make the script correct in both cases.
#
# VERIFIED on both AVD kinds (a plain one and a `medium_phone`-profiled one):
# after stripping the triple, config.ini's hw.lcd.* decides the screen and
# the emulator regenerates hardware-qemu.ini from it. The emulator binary
# has no `-density` option; `-skin <WxH>` works but only for the launch it
# is passed to, and the runner restarts the emulator per file — hence the
# AVD config.
#
# The values are read from the environment so the runner script can assert
# the same numbers after every boot (see E2E_EXPECT_WIDTH/HEIGHT/DENSITY in
# tool/run_integration_tests.sh) — one source of truth for both.
set -euo pipefail

AVD_NAME="${E2E_AVD_NAME:-test}"
AVD_HOME="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
CONFIG="$AVD_HOME/$AVD_NAME.avd/config.ini"

WIDTH="${E2E_EXPECT_WIDTH:-1080}"
HEIGHT="${E2E_EXPECT_HEIGHT:-2400}"
DENSITY="${E2E_EXPECT_DENSITY:-420}"

if [ ! -f "$CONFIG" ]; then
  echo "::warning::no AVD config at $CONFIG — leaving the screen size alone."
  echo "::warning::the E2E suite may fail on a viewport it was not written for."
  exit 0
fi

python3 - "$CONFIG" "$WIDTH" "$HEIGHT" "$DENSITY" <<'PY'
import sys

path, width, height, density = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
lines = open(path).read().splitlines()

# hw.lcd.* drives the screen when no named skin is set; a leftover
# skin.name/skin.path would override it, so both are dropped.
#
# hw.device.* is the SDK hardware-profile triple. When it is present the
# profile's own resolution wins over hw.lcd.*, so it has to go too — an
# AVD with no profile simply keeps its plain hw.lcd.* values.
drop = (
    'hw.lcd.width', 'hw.lcd.height', 'hw.lcd.density',
    'skin.name', 'skin.path',
    'hw.device.name', 'hw.device.hash2', 'hw.device.manufacturer',
)
out = [l for l in lines if not any(l.startswith(k + '=') for k in drop)]
out += [
    'hw.lcd.width=' + width,
    'hw.lcd.height=' + height,
    'hw.lcd.density=' + density,
]
open(path, 'w').write('\n'.join(out) + '\n')
PY

echo "CI emulator screen pinned for AVD '$AVD_NAME':"
grep -E '^(hw\.lcd\.|hw\.initialOrientation)' "$CONFIG" || true
