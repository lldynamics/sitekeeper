#!/usr/bin/env bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
DEVELOPER_DIR_PATH="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DEVELOPER_DIR="$DEVELOPER_DIR_PATH" bash scripts/release/check_xcode_version.sh

ALLOW_DIRTY=0
RUN_PREFLIGHT_TESTS=0

SIM_ID="${SIM_ID:-}"
SIM_BOOT_TIMEOUT_SECONDS="${SIM_BOOT_TIMEOUT_SECONDS:-120}"
SIMULATOR_BUILD_TIMEOUT_SECONDS="${SIMULATOR_BUILD_TIMEOUT_SECONDS:-1800}"
UNIT_TEST_TIMEOUT_SECONDS="${UNIT_TEST_TIMEOUT_SECONDS:-2400}"

DERIVED_DATA_WAS_EXPLICIT=0
if [[ -n "${DERIVED_DATA_PATH:-}" ]]; then
  DERIVED_DATA_WAS_EXPLICIT=1
fi
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$ROOT_DIR/.DerivedDataRelease_one_click_${PPID}_$(date +%s)}"
RESOLVED_SIM_ID=""


usage() {
  cat <<'EOF'
Usage: scripts/release/one_click_release_check.sh [--allow-dirty] [--run-preflight-tests]

Runs one-click release checks in fixed order:
  1) XcodeGen
  2) SwiftFormat (lint mode)
  3) SwiftLint
  4) Generic iOS build
  5) Simulator build-for-testing
  6) Unit tests (test-without-building)
  7) Isolated backup integration tests
  8) Release preflight
  9) Untracked Swift file check

Flags:
  --allow-dirty          Allow running with a dirty worktree.
  --run-preflight-tests  Let preflight run its own test phase (default skips tests there).
EOF
}

for arg in "$@"; do
  case "$arg" in
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --run-preflight-tests) RUN_PREFLIGHT_TESTS=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

source scripts/release/shared_device.sh
source scripts/release/release_workspace.sh

check_junk_files() {
  local junk_files
  junk_files="$({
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
  } | sort -u)"
  if [[ -n "$junk_files" ]]; then
    echo "ERROR: Found AppleDouble or .DS_Store files. Remove junk files before release." >&2
    printf '%s\n' "$junk_files" | sed 's/^/  /' >&2
    exit 6
  fi
}

remove_generated_project_metadata() {
  # On external volumes, XcodeGen can recreate Finder sidecar metadata inside
  # the generated project bundle. The full repository check above has already
  # rejected pre-existing source metadata; only clean this disposable output.
  find sitekeeper.xcodeproj -type f \( -name '.DS_Store' -o -name '._*' \) -delete
  find . -maxdepth 1 -type f -name '._sitekeeper.xcodeproj' -delete
}

echo "==> Checking junk files"
check_junk_files


check_tool() {
  local tool_name="$1"
  if ! command -v "$tool_name" >/dev/null 2>&1; then
    echo "ERROR: Missing required tool: $tool_name" >&2
    exit 127
  fi
}

collect_untracked_swift_files() {
  git -c core.quotePath=false ls-files --others --exclude-standard -- '*.swift'
}

check_untracked_swift_files() {
  local phase="$1"
  local untracked_files
  untracked_files="$(collect_untracked_swift_files)"
  if [[ -n "$untracked_files" ]]; then
    echo "ERROR: Found untracked Swift files during ${phase}." >&2
    printf '%s\n' "$untracked_files" | sed -n '1,80p' | sed 's/^/  /' >&2
    local count
    count="$(printf '%s\n' "$untracked_files" | wc -l | tr -d ' ')"
    if [[ "$count" -gt 80 ]]; then
      echo "  ... and $((count - 80)) more" >&2
    fi
    exit 7
  fi
}

remove_derived_data_metadata() {
  # External volumes can create AppleDouble sidecars for build products. A
  # simulator treats an .appex sidecar as a real extension and rejects install.
  find "$DERIVED_DATA_PATH" -type f \( -name '.DS_Store' -o -name '._*' \) -delete
}

run_preflight() {
  set -- --keep-derived-data
  if [[ "$ALLOW_DIRTY" -eq 1 ]]; then
    set -- "$@" --allow-dirty
  fi
  if [[ "$RUN_PREFLIGHT_TESTS" -eq 0 ]]; then
    set -- "$@" --skip-tests
  fi

  echo "==> Step 8/9: preflight (${*:-no extra args})"
  remove_generated_project_metadata
  DEVELOPER_DIR="$DEVELOPER_DIR_PATH" \
  DERIVED_DATA_PATH="$DERIVED_DATA_PATH" \
  scripts/release/preflight.sh "$@"
}

echo "==> One-click release check started"

check_tool xcodegen
check_tool swiftformat
check_tool swiftlint
check_tool xcodebuild

if [[ "$ALLOW_DIRTY" -ne 1 ]]; then
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "ERROR: Working tree is dirty. Commit or stash changes, or pass --allow-dirty." >&2
    git status --short | sed -n '1,80p' >&2
    exit 2
  fi
fi

echo "==> Step 1/9: xcodegen generate"
before_project_status="$(release_project_fingerprint)"
xcodegen generate
remove_generated_project_metadata
after_project_status="$(release_project_fingerprint)"
if [[ "$before_project_status" != "$after_project_status" ]]; then
  echo "ERROR: xcodegen changed project files. Commit regenerated project before release." >&2
  git -c core.quotePath=false status --short -- project.yml sitekeeper.xcodeproj >&2
  git -c core.quotePath=false --no-pager diff -- sitekeeper.xcodeproj/project.pbxproj >&2
  exit 4
fi

echo "==> Step 2/9: SwiftFormat lint"
scripts/dev/check_swift_format.sh Sources Widget Tests UITests

echo "==> Step 3/9: SwiftLint"
scripts/dev/check_swift_lint.sh

prepare_derived_data

echo "==> Step 4/9: generic iOS build"
DEVELOPER_DIR="$DEVELOPER_DIR_PATH" \
xcodebuild \
  -quiet \
  -project sitekeeper.xcodeproj \
  -scheme sitekeeper-iOS \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  -configuration Debug \
  build

echo "==> Step 5/9: simulator build-for-testing"
sitekeeper_prepare_test_project
export DEVELOPER_DIR="$DEVELOPER_DIR_PATH"
sitekeeper_build_for_testing sitekeeper-iOS
remove_derived_data_metadata

echo "==> Step 6/9: unit test"
sitekeeper_test_prebuilt iphone sitekeeper-iOS "$UNIT_TEST_TIMEOUT_SECONDS"

echo "==> Step 7/9: isolated backup integration tests"
backup_result_bundle="${BACKUP_INTEGRATION_RESULT_BUNDLE_PATH:-$ROOT_DIR/build/Verification/backup-integration-$$-$(date +%s).xcresult}"
SIMULATOR_BUILD_TIMEOUT_SECONDS="$SIMULATOR_BUILD_TIMEOUT_SECONDS" UNIT_TEST_TIMEOUT_SECONDS="$UNIT_TEST_TIMEOUT_SECONDS" \
  bash scripts/release/run_backup_integration_tests.sh "${SIM_ID:-managed}" "$backup_result_bundle"

run_preflight

echo "==> Step 9/9: check untracked Swift files"
check_untracked_swift_files "final gate"

echo "==> One-click release check passed"
