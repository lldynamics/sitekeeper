#!/usr/bin/env bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
DEVELOPER_DIR_PATH="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DEVELOPER_DIR="$DEVELOPER_DIR_PATH" bash scripts/release/check_xcode_version.sh

ALLOW_DIRTY=0
SKIP_TESTS=0
SIM_ID="${SIM_ID:-}"
SIM_BOOT_TIMEOUT_SECONDS="${SIM_BOOT_TIMEOUT_SECONDS:-120}"
SIMULATOR_BUILD_TIMEOUT_SECONDS="${SIMULATOR_BUILD_TIMEOUT_SECONDS:-1800}"
UNIT_TEST_TIMEOUT_SECONDS="${UNIT_TEST_TIMEOUT_SECONDS:-2400}"
UI_TEST_TIMEOUT_SECONDS="${UI_TEST_TIMEOUT_SECONDS:-3000}"
PRE_CLEAN_DERIVED_DATA="${PRE_CLEAN_DERIVED_DATA:-1}"
DERIVED_DATA_WAS_EXPLICIT=0
if [[ -n "${DERIVED_DATA_PATH:-}" ]]; then
  DERIVED_DATA_WAS_EXPLICIT=1
fi
RESOLVED_SIM_ID=""
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/.DerivedDataRelease_preflight_${PPID}_$(date +%s)}"


for arg in "$@"; do
  case "$arg" in
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --skip-tests) SKIP_TESTS=1 ;;
    --keep-derived-data) PRE_CLEAN_DERIVED_DATA=0 ;;
    --no-reset-simulator) : ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

source scripts/release/shared_device.sh
source scripts/release/release_workspace.sh


echo "==> Release preflight started"
echo "Project root: $ROOT_DIR"

remove_generated_project_metadata() {
  # sitekeeper.xcodeproj is regenerated from project.yml. On external volumes,
  # Xcode can add Finder sidecars while reading this disposable bundle; remove
  # only those generated sidecars, never source-tree metadata.
  find sitekeeper.xcodeproj -type f \( -name '.DS_Store' -o -name '._*' \) -delete
  find . -maxdepth 1 -type f -name '._sitekeeper.xcodeproj' -delete
}

remove_generated_project_metadata

echo "==> Checking junk files"
collect_junk_files() {
  {
    # Derived data and build directories can legitimately contain Finder
    # metadata on external volumes; they are not release inputs. Keep checking
    # the repository source and project files themselves.
    find . \
      -path './.git' -prune -o \
      -path './build' -prune -o \
      -path './.DerivedData*' -prune -o \
      -path './._.DerivedData*' -prune -o \
      -path './Native/AcadRustBridge/target' -prune -o \
      -type f \( -name '.DS_Store' -o -name '._*' \) -print
    find .git -type f -name '._*' -print
    git -c core.quotePath=false ls-files --cached -- \
      ".DS_Store" \
      ":(glob)**/.DS_Store" \
      "._*" \
      ":(glob)**/._*"
  } | sort -u
}

JUNK_FILES="$(collect_junk_files)"
if [[ -n "$JUNK_FILES" ]]; then
  echo "ERROR: Found AppleDouble or .DS_Store files. Remove junk files before release." >&2
  printf '%s\n' "$JUNK_FILES" | sed 's/^/  /' >&2
  exit 6
fi

echo "==> Checking untracked Swift sources"
collect_untracked_swift_files() {
  git -c core.quotePath=false ls-files --others --exclude-standard -- '*.swift'
}

UNTRACKED_SWIFT_FILES="$(collect_untracked_swift_files)"
if [[ -n "$UNTRACKED_SWIFT_FILES" ]]; then
  sleep 1
  UNTRACKED_SWIFT_FILES="$(collect_untracked_swift_files)"
fi
if [[ -n "$UNTRACKED_SWIFT_FILES" ]]; then
  echo "ERROR: Found untracked Swift source files. Add, remove, or ignore them before release preflight." >&2
  printf '%s\n' "$UNTRACKED_SWIFT_FILES" | sed -n '1,80p' | sed 's/^/  /' >&2
  UNTRACKED_SWIFT_COUNT="$(printf '%s\n' "$UNTRACKED_SWIFT_FILES" | wc -l | tr -d ' ')"
  if [[ "$UNTRACKED_SWIFT_COUNT" -gt 80 ]]; then
    echo "  ... and $((UNTRACKED_SWIFT_COUNT - 80)) more" >&2
  fi
  exit 7
fi

# XcodeGen accepts local resources that will be absent from a fresh checkout.
for input in Sources/Resources/{en,zh-Hans,zh-Hant}.lproj/AppShortcuts.strings \
  Vendor/AcadRustBridge/build-hashes.json scripts/cad/verify_bridge.py \
  Sources/Resources/Legal/THIRD-PARTY-NOTICES.txt contracts/backup/fixtures/v3-cad.zip; do
  if [[ ! -s "$input" ]] || ! git ls-files --error-unmatch -- "$input" >/dev/null; then
    echo "ERROR: Missing release input in worktree or Git index: $input" >&2
    exit 7
  fi
done

if [[ "$ALLOW_DIRTY" -ne 1 ]]; then
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "ERROR: Working tree is dirty. Commit or stash changes before release preflight." >&2
    git status --short | sed -n '1,80p' >&2
    exit 2
  fi
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "ERROR: xcodegen is required but not installed." >&2
  exit 3
fi

echo "==> Running xcodegen generate"
python3 -B scripts/release/build_guard_inputs.py --check
# In an explicitly allowed dirty worktree, preserve the caller's existing
# project-file status and only fail if this invocation of XcodeGen changes it.
before_project_status="$(release_project_fingerprint)"
xcodegen generate
remove_generated_project_metadata
after_project_status="$(release_project_fingerprint)"
if [[ "$before_project_status" != "$after_project_status" ]]; then
  echo "ERROR: xcodegen changed project files. Commit regenerated project before release." >&2
  git status --short -- project.yml sitekeeper.xcodeproj >&2
  exit 4
fi

echo "==> Checking file deletion policy"
scripts/release/check_file_deletion_policy.sh

echo "==> Checking DataStore write policy"
scripts/release/check_datastore_write_policy.sh

echo "==> Checking backup contract boundary"
scripts/release/check_backup_contract_boundary.sh

echo "==> Checking drawing release boundary"
scripts/release/check_drawing_release_boundary.sh

echo "==> Checking Dynamic Type font policy"
scripts/release/check_dynamic_type_policy.sh

echo "==> Checking UserDefaults direct access policy"
scripts/release/check_userdefaults_policy.sh

echo "==> Checking SwiftUI ForEach identity policy"
scripts/release/check_swiftui_identity_policy.sh

echo "==> Checking @unchecked Sendable policy"
scripts/release/check_unchecked_sendable_policy.sh

echo "==> Checking App Store archive configuration"
scripts/release/check_appstore_archive_config.sh

echo "==> Checking build guard failure propagation"
python3 scripts/release/check_build_guard_contract.py

echo "==> Checking Swift formatting and lint"
scripts/dev/check_swift_format.sh
scripts/dev/check_swift_lint.sh

echo "==> Checking localized source coverage"
scripts/localization/check_localization_hardcoded_ui.sh --strict

echo "==> Checking unused localization keys"
python3 scripts/localization/check_unused_keys.py --strict

echo "==> Checking legal policy generated copies"
python3 scripts/legal/export_privacy_policy.py --check

BUILD_CMD=(
  xcodebuild
  -project sitekeeper.xcodeproj
  -scheme sitekeeper-iOS
  -destination "generic/platform=iOS"
  -derivedDataPath "$DERIVED_DATA_PATH"
  CODE_SIGNING_ALLOWED=NO
)
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  BUILD_CMD+=(SWIFT_STRICT_CONCURRENCY=complete SWIFT_TREAT_WARNINGS_AS_ERRORS=YES)
else
  BUILD_CMD+=(-quiet)
fi


remove_derived_data_metadata() {
  # External volumes can create AppleDouble sidecars for build products. A
  # simulator treats an .appex sidecar as a real extension and rejects install.
  find "$DERIVED_DATA_PATH" -type f \( -name '.DS_Store' -o -name '._*' \) -delete
}

prepare_derived_data

echo "==> Debug build"
DEVELOPER_DIR="$DEVELOPER_DIR_PATH" "${BUILD_CMD[@]}" -configuration Debug build

echo "==> Release build"
DEVELOPER_DIR="$DEVELOPER_DIR_PATH" "${BUILD_CMD[@]}" -configuration Release build

if [[ "$SKIP_TESTS" -ne 1 ]]; then
  sitekeeper_prepare_test_project
  export DEVELOPER_DIR="$DEVELOPER_DIR_PATH"
  for scheme in sitekeeper-iOS sitekeeper-iOS-UITests; do
    echo "==> Simulator build-for-testing ($scheme)"
    sitekeeper_build_for_testing "$scheme"
    remove_derived_data_metadata
  done

  mkdir -p "$ROOT_DIR/build/Verification"
  results="$(mktemp -d "$ROOT_DIR/build/Verification/preflight.XXXXXX")"
  echo "==> Unit tests (results in $results)"
  sitekeeper_test_prebuilt iphone sitekeeper-iOS "$UNIT_TEST_TIMEOUT_SECONDS" \
    -resultBundlePath "$results/unit.xcresult"
  echo "==> UI tests"
  sitekeeper_test_prebuilt iphone sitekeeper-iOS-UITests "$UI_TEST_TIMEOUT_SECONDS" \
    -resultBundlePath "$results/ui.xcresult"
  python3 -B scripts/release/check_ui_test_results.py --full-suite --result-bundle "$results/ui.xcresult"
fi

remove_generated_project_metadata

echo "==> Release preflight passed"
