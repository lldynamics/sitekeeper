# Source after parsing options. Re-enter the exact command under the coordinator
# when this is the outermost invocation. Nested checks inherit the same lock.
SITEKEEPER_STARTED_DEVICE=""
sitekeeper_check_session() {
  /usr/bin/python3 "${SITEKEEPER_SIMULATOR_COORDINATOR:-$HOME/.codex/bin/simulator-session.py}" --check-held "${CODEX_SIM_POOL:-primary}"
}

sitekeeper_require_session() {
  if [[ "${RESET_SIMULATOR_BEFORE_TESTS:-0}" != 0 || -n "${SIM_RUNTIME:-}${SIM_DEVICE_TYPE:-}" ]]; then
    echo "The shared pool does not support resets or device overrides." >&2
    return 2
  fi
  if [[ -z "${CODEX_SIM_SESSION_FD:-}${CODEX_SIM_IPHONE_UDID:-}${CODEX_SIM_IPAD_UDID:-}" ]]; then
    local family=iphone
    if [[ "${1:-}" == --device-family ]]; then family="${2:?}"; fi
    exec bash scripts/release/run_shared_simulator.sh --managed "$family" -- bash "$0" "$@"
  fi
  sitekeeper_check_session
}

sitekeeper_device_state() {
  xcrun simctl list devices --json | python3 -c '
import json, sys
inventory = [d for group in json.load(sys.stdin)["devices"].values() for d in group]
devices = [d for d in inventory if d["udid"] == sys.argv[1] and d.get("isAvailable")]
if len(devices) != 1:
    sys.exit("Shared device missing or unavailable")
state = devices[0]["state"]
if sys.argv[2] == "before-boot" and state == "Shutdown":
    # Count every active device, including manually started and transitioning ones.
    active = [d for d in inventory if d["state"] != "Shutdown"]
    if len(active) >= 4 or (sys.argv[3] == "duo" and active) or any(
            d.get("deviceTypeIdentifier") == "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
            for d in active):
        state = "WaitForCapacity"
print(state)' "$RESOLVED_SIM_ID" "${1:-}" "${CODEX_SIM_POOL:-primary}"
}

sitekeeper_finish_device() {
  if [[ -n "$SITEKEEPER_STARTED_DEVICE" && "$SITEKEEPER_STARTED_DEVICE" == "${RESOLVED_SIM_ID:-}" ]]; then
    sitekeeper_check_session || return 1
    local state
    state="$(sitekeeper_device_state)" || return 1
    if [[ "$state" == Booted || "$state" == Booting ]]; then
      xcrun simctl shutdown "$RESOLVED_SIM_ID" || return 1
    fi
    [[ "$(sitekeeper_device_state)" == Shutdown ]] || {
      echo "Could not verify shutdown: $RESOLVED_SIM_ID" >&2
      return 1
    }
  fi
}

sitekeeper_start_device() {
  sitekeeper_check_session || return 1
  local family="$1" state
  case "$family" in
    iphone) RESOLVED_SIM_ID="${CODEX_SIM_IPHONE_UDID:?}" ;;
    ipad) RESOLVED_SIM_ID="${CODEX_SIM_IPAD_UDID:?}" ;;
    *) return 2 ;;
  esac
  if [[ -n "${SIM_ID:-}" && "$SIM_ID" != "$RESOLVED_SIM_ID" ]]; then
    echo "SIM_ID does not match the reserved $family" >&2
    return 2
  fi
  SIM_ID="$RESOLVED_SIM_ID"
  if [[ -n "${CODEX_SIM_MANAGED_UDID:-}" || "${CODEX_SIM_POOL:-primary}" != primary ]]; then
    [[ "$SIM_ID" == "${CODEX_SIM_MANAGED_UDID:-}" ]] || return 2
    case "$family:${CODEX_SIM_POOL:-}" in
      iphone:ordinary-iphone|iphone:iphone-18-pro-max|iphone:duo|ipad:ordinary-ipad|ipad:ipad-mini|ipad:ipad-a16|ipad:ipad-pro-11) ;;
      *) return 2 ;;
    esac
    [[ "$(sitekeeper_device_state)" == Booted ]] || return 1
    SITEKEEPER_STARTED_DEVICE=""
    return 0
  fi
  state="$(sitekeeper_device_state before-boot)" || return 1
  while [[ "$state" == WaitForCapacity ]]; do
    echo "Waiting for shared simulator capacity or Duo exclusivity." >&2
    sleep 5 || return 1
    sitekeeper_check_session || return 1
    state="$(sitekeeper_device_state before-boot)" || return 1
  done
  SITEKEEPER_STARTED_DEVICE=""
  case "$state" in
    Shutdown)
      xcrun simctl boot "$SIM_ID" || return 1
      SITEKEEPER_STARTED_DEVICE="$SIM_ID" ;;
    Booted) ;;
    *) echo "Device is transitioning: $SIM_ID ($state)" >&2; return 1 ;;
  esac
  perl -e 'alarm shift; exec @ARGV' "${SIM_BOOT_TIMEOUT_SECONDS:-120}" xcrun simctl bootstatus "$SIM_ID"
}

# Keep all UI reset fixtures, widget writes and recovery tests out of the
# installed app's sandbox. Build the release product from the original sources.
SITEKEEPER_TEST_STAGE=""
sitekeeper_prepare_test_project() {
  # Copying sources and compiling a generic simulator binary need no device.
  if [[ "${RESET_SIMULATOR_BEFORE_TESTS:-0}" != 0 || -n "${SIM_RUNTIME:-}${SIM_DEVICE_TYPE:-}" ]]; then
    echo "The shared pool does not support resets or device overrides." >&2
    return 2
  fi
  SITEKEEPER_TEST_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/sitekeeper-regression.XXXXXX")"
  local suffix
  suffix="local-$(basename "$SITEKEEPER_TEST_STAGE" | awk -F . '{print tolower($NF)}')"
  python3 -B scripts/tests/prepare_phase2_runtime_validation.py \
    --source "$PWD" --output "$SITEKEEPER_TEST_STAGE/source" --xcodegen "$(command -v xcodegen)" \
    --suffix "$suffix" --full-regression
  SITEKEEPER_TEST_PROJECT="$SITEKEEPER_TEST_STAGE/source/sitekeeper.xcodeproj"
}

sitekeeper_finish_test_project() {
  local result=0
  sitekeeper_finish_device || result=1
  if [[ -n "$SITEKEEPER_TEST_STAGE" ]]; then
    rm -rf "$SITEKEEPER_TEST_STAGE" || result=1
  fi
  return "$result"
}

sitekeeper_check_simulator_space() {
  local required_kb="$1" available_kb
  if [[ ! "$required_kb" =~ ^[0-9]+$ ]]; then
    echo "ERROR: MIN_SIMULATOR_FREE_SPACE_KB must be a nonnegative integer." >&2
    return 2
  fi
  available_kb="$(df -Pk "$HOME/Library/Developer/CoreSimulator" | awk 'NR == 2 {print $4}')" || return 4
  if [[ ! "$available_kb" =~ ^[0-9]+$ ]] || (( 10#$available_kb < 10#$required_kb )); then
    echo "ERROR: The system volume needs at least $required_kb KiB free to install the UI test runner (available: ${available_kb:-unknown} KiB)." >&2
    return 4
  fi
}

run_xcodebuild_with_timeout() {
  python3 -B scripts/release/run_with_timeout.py "$@"
}

sitekeeper_test_run_path() {
  local scheme="$1"
  local runs=("$DERIVED_DATA_PATH"/Build/Products/"${scheme}"_iphonesimulator*-"$(uname -m)".xctestrun)
  if [[ "${#runs[@]}" != 1 || ! -f "${runs[0]}" ]]; then
    echo "Expected a single simulator test product for $scheme." >&2
    return 1
  fi
  printf '%s\n' "${runs[0]}"
}

sitekeeper_check_test_host() {
  python3 -B - "$SITEKEEPER_TEST_PROJECT" "$1" "$2" <<'PY'
import json
from pathlib import Path
import plistlib
import re
import sys

project, scheme, run = sys.argv[1:]
manifest = json.loads((Path(project).parent / "isolated-validation-manifest.json").read_text())
identity = manifest["identity"]
isolated = r"com\.chengjinfang\.sitekeeper\.validation\.followup\.[a-z][a-z0-9-]{3,40}"
if manifest.get("success") is not True or not re.fullmatch(isolated, identity):
    raise SystemExit("Missing successful isolated validation manifest")
ui = {"sitekeeper-iOS": False, "sitekeeper-iOS-UITests": True}[scheme]
target = "sitekeeperUITests" if ui else "sitekeeperTests"
run = Path(run)
config = plistlib.loads(run.read_bytes())[target]
environment = config["EnvironmentVariables"]
if environment.get("UITEST_VALIDATION_ISOLATED") != "1" or (ui and environment.get("SITEKEEPER_PHASE2_UI_FIXTURE") != "1"):
    raise SystemExit("Missing isolated test environment")

def bundle(path, expected):
    if plistlib.loads((path / "Info.plist").read_bytes()).get("CFBundleIdentifier") != expected:
        raise SystemExit(f"Wrong isolated product identity: {path.name}")

def product(key):
    root = run.parent.resolve()
    path = (root / config[key].removeprefix("__TESTROOT__/")).resolve()
    if not config[key].startswith("__TESTROOT__/") or root not in path.parents:
        raise SystemExit(f"Unexpected {key}")
    return path

host = product("TestHostPath")
expected = identity + (".uitests.xctrunner" if ui else "")
bundle(host, expected)
if ui:
    bundle(product("UITargetAppPath"), identity)
if config["TestBundlePath"] != f"__TESTHOST__/PlugIns/{target}.xctest":
    raise SystemExit("Unexpected test bundle path")
bundle(host / "PlugIns" / (target + ".xctest"), identity + (".uitests" if ui else ".tests"))
if config["TestHostBundleIdentifier"] != expected:
    if not re.fullmatch(isolated + (r"\.uitests\.xctrunner" if ui else ""), config["TestHostBundleIdentifier"]):
        raise SystemExit("Unexpected non-isolated host in test plan")
    print(f"{scheme}: stale TestHostBundleIdentifier in {run.name}", file=sys.stderr)
    sys.exit(75)
print(f"{scheme}: isolated test host verified")
PY
}

sitekeeper_build_for_testing() {
  local scheme="$1" attempt status run
  shift
  # Xcode may read the previous host's Info.plist when reusing DerivedData.
  # Regenerate the plan once, only if all built bundles already match this run.
  for attempt in 1 2; do
    run_xcodebuild_with_timeout "${SIMULATOR_BUILD_TIMEOUT_SECONDS:-1800}" "simulator build-for-testing ($scheme)" \
      xcodebuild -quiet -project "$SITEKEEPER_TEST_PROJECT" -scheme "$scheme" \
      -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED_DATA_PATH" \
      "$@" ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" CODE_SIGNING_ALLOWED=NO build-for-testing || return $?
    run="$(sitekeeper_test_run_path "$scheme")" || return 1
    sitekeeper_check_test_host "$scheme" "$run" && return 0
    status=$?
    if [[ "$status" != 75 || "$attempt" != 1 ]]; then return "$status"; fi
    echo "Regenerating the simulator test plan for the current isolated host." >&2
  done
}

# Acquire a physical simulator channel only for the foreground test invocation.
sitekeeper_test_prebuilt() {
  local family="$1" scheme="$2" timeout="$3"
  shift 3
  local run device
  run="$(sitekeeper_test_run_path "$scheme")" || return 1
  case "$family" in
    iphone) device="${SITEKEEPER_IPHONE_ALIAS:-}" ;;
    ipad) device="${SITEKEEPER_IPAD_ALIAS:-}" ;;
    *) return 2 ;;
  esac
  if [[ -z "$device" ]]; then
    case "${CODEX_SIM_POOL:-}" in
      ""|primary|ordinary-iphone|ordinary-ipad) device="$family" ;;
      *) device="$CODEX_SIM_POOL" ;;
    esac
  fi
  case "$family:$device" in
    iphone:iphone|iphone:iphone-18-pro-max|iphone:duo|ipad:ipad|ipad:ipad-mini|ipad:ipad-a16|ipad:ipad-pro-11) ;;
    *) echo "Invalid managed device for $family" >&2; return 2 ;;
  esac
  local wrapper=(bash scripts/release/run_shared_simulator.sh --managed "$device" --)
  if [[ "${CODEX_SIM_POOL:-}" == primary && -n "${CODEX_SIM_SESSION_FD:-}" ]]; then
    wrapper=(bash scripts/release/run_shared_simulator.sh)
  fi
  "${wrapper[@]}" bash -euc '
    source scripts/release/shared_device.sh
    trap sitekeeper_finish_device EXIT
    SIM_ID="$2"
    sitekeeper_start_device "$1"
    # Recheck the space requirement after waiting in the device queue.
    if [[ -n "$4" ]]; then sitekeeper_check_simulator_space "$4"; fi
    family="$1"
    timeout="$3"
    # A shared DerivedData path can change while this device is queued.
    # Recheck the exact selected plan here. Never rebuild under a device lock.
    SITEKEEPER_TEST_PROJECT="$5"
    if [[ -n "$SITEKEEPER_TEST_PROJECT" ]]; then sitekeeper_check_test_host "$6" "$7"; fi
    run="$7"
    shift 7
    run_xcodebuild_with_timeout "$timeout" "test-without-building ($family)" xcodebuild \
      -destination "platform=iOS Simulator,id=$RESOLVED_SIM_ID" \
      -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
      -xctestrun "$run" "$@" test-without-building
  ' test-prebuilt "$family" "${SIM_ID:-}" "$timeout" "${MIN_SIMULATOR_FREE_SPACE_KB:-}" \
      "${SITEKEEPER_TEST_PROJECT:-}" "$scheme" "$run" "$@"
}
