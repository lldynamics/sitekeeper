#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/release/shared_device.sh

# Test the lifecycle without consulting or modifying a real device.
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
export STATE="$fixture/state" CALLS="$fixture/calls"
cat > "$fixture/xcrun" <<'STUB'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$CALLS"
[[ "$1" == simctl ]]
case "$2" in
  list)
    if [[ -f "$STATE.released" ]]; then OTHERS=""; fi
    printf '{"devices":{"runtime":[{"udid":"phone","isAvailable":true,"state":"%s"}%s]}}\n' "$(cat "$STATE")" "${OTHERS:-}" ;;
  boot) [[ "$3" == phone ]]; echo Booted > "$STATE" ;;
  shutdown) [[ "$3" == phone ]]; echo Shutdown > "$STATE" ;;
  bootstatus) [[ "$3" == phone && -z "${FAIL_BOOT:-}" ]] ;;
  *) exit 9 ;;
esac
STUB
chmod +x "$fixture/xcrun"
export PATH="$fixture:$PATH" CODEX_SIM_IPHONE_UDID=phone CODEX_SIM_IPAD_UDID=tablet

# Mock only the held-session check. No real simulator is ever reachable here.
export SITEKEEPER_SIMULATOR_COORDINATOR="$fixture/held.py"
cat > "$SITEKEEPER_SIMULATOR_COORDINATOR" <<'STUB'
import os
import sys
if sys.argv[1:] != ["--check-held", os.environ.get("CODEX_SIM_POOL", "primary")] or os.environ.get("FAIL_LOCK"):
    raise SystemExit(2)
STUB
export CODEX_SIM_SESSION_FD=mock
if FAIL_LOCK=1 sitekeeper_require_session 2>/dev/null; then exit 1; fi
if RESET_SIMULATOR_BEFORE_TESTS=1 sitekeeper_require_session 2>/dev/null; then exit 1; fi
sitekeeper_require_session
wrapper=scripts/release/run_shared_simulator.sh
CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone bash "$wrapper" --managed iphone -- true
CODEX_SIM_POOL=ordinary-ipad CODEX_SIM_MANAGED_UDID=tablet bash "$wrapper" --managed ipad -- true
CODEX_SIM_POOL=duo CODEX_SIM_MANAGED_UDID=phone bash "$wrapper" --managed duo -- true
if CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone bash "$wrapper" --managed ipad -- true; then exit 1; fi
if FAIL_LOCK=1 CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone bash "$wrapper" --managed iphone -- true; then exit 1; fi
CODEX_SIM_POOL=primary bash "$wrapper" true
CODEX_SIM_POOL=duo bash "$wrapper" --duo true
if CODEX_SIM_POOL=primary bash "$wrapper" --duo true 2>/dev/null; then exit 1; fi
if CODEX_SIM_POOL=duo bash "$wrapper" true 2>/dev/null; then exit 1; fi
if CODEX_SIM_POOL=duo FAIL_LOCK=1 bash "$wrapper" --duo true 2>/dev/null; then exit 1; fi
[[ ! -e "$CALLS" ]]
echo Shutdown > "$STATE"
sitekeeper_start_device iphone
sitekeeper_finish_device
[[ "$(cat "$STATE")" == Shutdown ]]
[[ "$(grep -c '^simctl shutdown phone$' "$CALLS")" == 1 ]]

echo Booted > "$STATE"
sitekeeper_start_device iphone
sitekeeper_finish_device
[[ "$(cat "$STATE")" == Booted ]]

CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone sitekeeper_start_device iphone
if CODEX_SIM_POOL=ordinary-ipad CODEX_SIM_MANAGED_UDID=tablet sitekeeper_start_device iphone; then exit 1; fi
(
  SIM_ID=""
  export OTHERS=',{"udid":"tablet","isAvailable":true,"state":"Booted"}'
  for pool in ordinary-ipad ipad-mini ipad-a16 ipad-pro-11; do
    CODEX_SIM_POOL="$pool" CODEX_SIM_MANAGED_UDID=tablet sitekeeper_start_device ipad
    [[ "$RESOLVED_SIM_ID" == tablet && -z "$SITEKEEPER_STARTED_DEVICE" ]]
  done
  SIM_ID=""
  for pool in iphone-18-pro-max duo; do
    CODEX_SIM_POOL="$pool" CODEX_SIM_MANAGED_UDID=phone sitekeeper_start_device iphone
    [[ "$RESOLVED_SIM_ID" == phone && -z "$SITEKEEPER_STARTED_DEVICE" ]]
  done
)
echo Shutdown > "$STATE"
if CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone sitekeeper_start_device iphone; then exit 1; fi
[[ "$(cat "$STATE")" == Shutdown ]]

# Reusing DerivedData can leave the previous test host in an otherwise new plan.
# Exercise the actual plist checks without invoking Xcode or acquiring a device.
(
  DERIVED_DATA_PATH="$fixture/reused"
  SITEKEEPER_TEST_PROJECT="$fixture/sitekeeper.xcodeproj"
  attempts=0
  run_xcodebuild_with_timeout() {
    attempts=$((attempts + 1))
    python3 -B - "$DERIVED_DATA_PATH" "$scheme" "$mode" "$attempts" "$(uname -m)" <<'PY'
import json
from pathlib import Path
import plistlib
import sys

derived, scheme, mode, count, arch = sys.argv[1:]
root = Path(derived) / "Build/Products"
app = "com.chengjinfang.sitekeeper.validation.followup.local-current"
old = app.replace("current", "previous")
(Path(derived).parent / "isolated-validation-manifest.json").write_text(json.dumps({"identity": app, "success": True}))
ui = scheme.endswith("-UITests")
target = "sitekeeperUITests" if ui else "sitekeeperTests"
host = "Runner.app" if ui else "App.app"
suffix = ".uitests.xctrunner" if ui else ""
def bundle(name, identifier):
    path = root / name
    path.mkdir(parents=True, exist_ok=True)
    (path / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": identifier}))

bundle(host, app + suffix)
bundle("App.app", old if mode == "wrong-app" else app)
bundle(f"{host}/PlugIns/{target}.xctest", app + (".uitests" if ui else ".tests"))
stale = mode == "persistent" or (mode == "cached" and count == "1")
config = {
    "TestHostBundleIdentifier": (old if stale else app) + suffix,
    "TestHostPath": "__TESTROOT__/" + host,
    "TestBundlePath": f"__TESTHOST__/PlugIns/{target}.xctest",
    "UITargetAppPath": "__TESTROOT__/App.app",
    "EnvironmentVariables": {"UITEST_VALIDATION_ISOLATED": "0" if mode == "unsafe" else "1",
                             "SITEKEEPER_PHASE2_UI_FIXTURE": "1"},
}
(root / f"{scheme}_iphonesimulator27.2-{arch}.xctestrun").write_bytes(plistlib.dumps({target: config}))
PY
  }
  for suite in sitekeeper-iOS sitekeeper-iOS-UITests; do
    for mode in fresh cached persistent wrong-app unsafe; do
      attempts=0
      result=0
      sitekeeper_build_for_testing "$suite" 2>"$fixture/plan-$mode" || result=$?
      case "$mode" in
        fresh) [[ "$attempts:$result" == 1:0 ]] ;;
        cached) [[ "$attempts:$result" == 2:0 ]] ;;
        persistent) [[ "$attempts:$result" == 2:75 ]] ;;
        *) [[ "$attempts" == 1 && "$result" == 1 ]] ;;
      esac
    done
  done
)

# Space available when the build began may be gone after waiting for a device.
(
  export HOME="$fixture" CODEX_SIM_POOL=ordinary-iphone CODEX_SIM_MANAGED_UDID=phone
  DERIVED_DATA_PATH="$fixture/derived"
  mkdir -p "$DERIVED_DATA_PATH/Build/Products" "$HOME/Library/Developer/CoreSimulator"
  touch "$DERIVED_DATA_PATH/Build/Products/Smoke_iphonesimulator27.2-$(uname -m).xctestrun"
  cat > "$fixture/df" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ "$1" == -Pk && "$2" == "$HOME/Library/Developer/CoreSimulator" ]]
printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/mock 4194304 0 %s 50%% /\n' "$FREE_KB"
STUB
  cat > "$fixture/xcodebuild" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ "$*" == *"platform=iOS Simulator,id=phone"* && "$*" == *"-only-testing:Smoke/example test-without-building" ]]
echo "test started" >> "$CALLS"
STUB
  chmod +x "$fixture/df" "$fixture/xcodebuild"
  echo Booted > "$STATE"
  MIN_SIMULATOR_FREE_SPACE_KB=2097152
  export FREE_KB=2097151
  result=0
  sitekeeper_test_prebuilt iphone Smoke 60 -only-testing:Smoke/example 2>"$fixture/low-space" || result=$?
  [[ "$result" == 4 ]] && grep -q 'free to install' "$fixture/low-space" || {
    echo "Expected a low-space error before installing the test runner, got $result" >&2
    exit 1
  }
  export FREE_KB=unknown
  result=0
  sitekeeper_test_prebuilt iphone Smoke 60 -only-testing:Smoke/example 2>"$fixture/no-reading" || result=$?
  [[ "$result" == 4 ]]
  if grep -q '^test started$' "$CALLS"; then exit 1; fi
  export FREE_KB=2097152
  # The previous fixture left a mismatched test environment in the UI plan.
  # Even under the device lock it must be rejected before invoking Xcode.
  result=0
  DERIVED_DATA_PATH="$fixture/reused" SITEKEEPER_TEST_PROJECT="$fixture/sitekeeper.xcodeproj" \
    sitekeeper_test_prebuilt iphone sitekeeper-iOS-UITests 60 -only-testing:Smoke/example 2>"$fixture/changed-plan" || result=$?
  [[ "$result" == 1 ]] && grep -q 'Missing isolated test environment' "$fixture/changed-plan" || exit 1
  if grep -q '^test started$' "$CALLS"; then exit 1; fi
  sitekeeper_test_prebuilt iphone Smoke 60 -only-testing:Smoke/example
  [[ "$(grep -c '^test started$' "$CALLS")" == 1 && "$(cat "$STATE")" == Booted ]]
  # Callers without a smoke threshold keep forwarding all test arguments.
  unset MIN_SIMULATOR_FREE_SPACE_KB
  export FREE_KB=unknown
  sitekeeper_test_prebuilt iphone Smoke 60 -only-testing:Smoke/example
  [[ "$(grep -c '^test started$' "$CALLS")" == 2 ]]
)
echo Booting > "$STATE"
if sitekeeper_start_device iphone 2>/dev/null; then exit 1; fi
SIM_ID=""
if sitekeeper_start_device ipad 2>/dev/null; then exit 1; fi
SIM_ID=wrong
if sitekeeper_start_device iphone 2>/dev/null; then exit 1; fi

echo Shutdown > "$STATE"
SIM_ID=""
export FAIL_BOOT=1
if sitekeeper_start_device iphone; then exit 1; fi
sitekeeper_finish_device
[[ "$(cat "$STATE")" == Shutdown ]]
[[ "$(grep -c '^simctl shutdown phone$' "$CALLS")" == 2 ]]
unset FAIL_BOOT
export OTHERS=',{"udid":"a","state":"Booted"},{"udid":"b","state":"Booted"},{"udid":"c","state":"Booting"}'
[[ "$(sitekeeper_device_state before-boot)" == Shutdown ]]
[[ "$(CODEX_SIM_POOL=duo sitekeeper_device_state before-boot)" == WaitForCapacity ]]
OTHERS+=',{"udid":"d","state":"Booted"}'
[[ "$(sitekeeper_device_state before-boot)" == WaitForCapacity ]]
[[ "$(sitekeeper_device_state)" == Shutdown ]]
# Simulate another owner finishing naturally. No boot until the inventory changes.
cat > "$fixture/sleep" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ "$1" == 5 && ! -e "$STATE.released" && "$(grep -c '^simctl boot phone$' "$CALLS")" == 2 ]]
touch "$STATE.released"
STUB
chmod +x "$fixture/sleep"
sitekeeper_start_device iphone
sitekeeper_finish_device
[[ -e "$STATE.released" ]]
[[ "$(grep -c '^simctl shutdown phone$' "$CALLS")" == 3 ]]
mv "$STATE.released" "$STATE.done"
OTHERS=',{"udid":"duo","state":"Booting","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}'
[[ "$(sitekeeper_device_state before-boot)" == WaitForCapacity ]]
if grep -Eq '^simctl (delete|erase|create)' "$CALLS"; then exit 1; fi
echo "PASS shared lifecycle, busy device, mismatch, boot failure, disk space after queuing, four-device limit and Duo exclusivity"
