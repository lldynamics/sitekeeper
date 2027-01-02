#!/usr/bin/env bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DEVICE_FAMILY="${DEVICE_FAMILY:-iphone}"
SIM_ID="${SIM_ID:-}"
DEVELOPER_DIR_PATH="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED_DATA_PATH_INPUT="${DERIVED_DATA_PATH:-}"
RESULT_BUNDLE_PATH_INPUT="${RESULT_BUNDLE_PATH:-}"
SIM_BOOT_TIMEOUT_SECONDS="${SIM_BOOT_TIMEOUT_SECONDS:-120}"
UI_TEST_TIMEOUT_SECONDS="${UI_TEST_TIMEOUT_SECONDS:-2400}"
MIN_FREE_SPACE_KB="${MIN_FREE_SPACE_KB:-5242880}"
MIN_SIMULATOR_FREE_SPACE_KB="${MIN_SIMULATOR_FREE_SPACE_KB:-2097152}"
SIMULATOR_BUILD_TIMEOUT_SECONDS="${SIMULATOR_BUILD_TIMEOUT_SECONDS:-1800}"
OWNED_DERIVED_DATA=""

usage() {
  cat <<'EOF'
Usage: scripts/release/run_ui_smoke.sh [--device-family iphone|ipad]

Uses the shared simulator for the selected device family and runs the
release UI smoke set. RESULT_BUNDLE_PATH can be set for CI artifact upload.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device-family)
      shift
      [[ $# -gt 0 ]] || { echo "ERROR: --device-family requires iphone or ipad." >&2; exit 2; }
      DEVICE_FAMILY="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

case "$DEVICE_FAMILY" in
  iphone | ipad) ;;
  *) echo "ERROR: DEVICE_FAMILY must be iphone or ipad." >&2; exit 2 ;;
esac

source scripts/release/shared_device.sh
cleanup() {
  local status=$?
  sitekeeper_finish_test_project || status=1
  if [[ -n "$OWNED_DERIVED_DATA" ]]; then
    rm -rf -- "$OWNED_DERIVED_DATA" || status=1
  fi
  exit "$status"
}
trap cleanup EXIT
if [[ -n "$DERIVED_DATA_PATH_INPUT" ]]; then
  DERIVED_DATA_PATH="$DERIVED_DATA_PATH_INPUT"
else
  OWNED_DERIVED_DATA="$(mktemp -d "$ROOT_DIR/.DerivedDataUISmoke_${DEVICE_FAMILY}_XXXXXX")"
  DERIVED_DATA_PATH="$OWNED_DERIVED_DATA"
fi
if [[ -n "$RESULT_BUNDLE_PATH_INPUT" ]]; then
  RESULT_BUNDLE_PATH="$RESULT_BUNDLE_PATH_INPUT"
else
  RUN_ID="$$-$(date +%s)"
  RESULT_BUNDLE_PATH="$ROOT_DIR/build/UI-Smoke/sitekeeper-ui-smoke-${DEVICE_FAMILY}-${RUN_ID}.xcresult"
fi

mkdir -p "$DERIVED_DATA_PATH" "$(dirname "$RESULT_BUNDLE_PATH")"
AVAILABLE_SPACE_KB="$(df -Pk "$DERIVED_DATA_PATH" | awk 'NR == 2 {print $4}')"
if [[ -z "$AVAILABLE_SPACE_KB" || "$AVAILABLE_SPACE_KB" -lt "$MIN_FREE_SPACE_KB" ]]; then
  echo "ERROR: UI smoke build volume needs at least $((MIN_FREE_SPACE_KB / 1024 / 1024)) GiB free." >&2
  echo "Set DERIVED_DATA_PATH to a volume with more free space." >&2
  exit 4
fi
if [[ -e "$RESULT_BUNDLE_PATH" ]]; then
  echo "ERROR: RESULT_BUNDLE_PATH already exists: $RESULT_BUNDLE_PATH" >&2
  exit 4
fi

mkdir -p "$HOME/Library/Developer/CoreSimulator"
sitekeeper_check_simulator_space "$MIN_SIMULATOR_FREE_SPACE_KB"

for tool in xcodebuild xcodegen xcrun python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: Missing required tool: $tool" >&2; exit 127; }
done

DEVELOPER_DIR="$DEVELOPER_DIR_PATH" bash scripts/release/check_xcode_version.sh

sitekeeper_prepare_test_project



TESTS=(
  "sitekeeperUITests/SitekeeperUITests/testColdLaunchShowsPrimaryTabs"
  "sitekeeperUITests/SitekeeperUITests/testBackupScreenShowsImportAndExportActions"
  "sitekeeperUITests/SitekeeperUITests/testLocalBackupRoundTripRestoresClearedProjectAfterRestart"
  "sitekeeperUITests/SitekeeperUITests/testSwitchingFromSettingsToToolboxRefreshesDetail"
  "sitekeeperUITests/SitekeeperUITests/testCreatedProjectSurvivesRestart"
  "sitekeeperUITests/SitekeeperUITests/testCreatedDailyLogSurvivesRestart"
  "sitekeeperUITests/SitekeeperUITests/testUnfinishedDailyLogDraftSurvivesRestartCancelAndExplicitDiscard"
  "sitekeeperUITests/SitekeeperUITests/testFinancialDraftRestoresRawAmountAndNoteThenCommitsExactlyOnce"
  "sitekeeperUITests/SitekeeperUITests/testWeeklyProgressIncludesSpanningTasksAndExcludesOtherWeeks"
  "sitekeeperUITests/SitekeeperUITests/testTodoDraftRestoresTextAndBothPhotosAfterRestartCancelAndDiscard"
  "sitekeeperUITests/SitekeeperUITests/testTodoSaveCommitsOnceAndEditDraftNeedsExplicitRecovery"
  "sitekeeperUITests/SitekeeperUITests/testBusinessSearchFiltersByProjectAndTypeAndOpensExactQuote"
  "sitekeeperUITests/SitekeeperUITests/testBusinessSearchOpensExactFinancialRecord"
  "sitekeeperUITests/SitekeeperUITests/testBusinessSearchOpensExactHistoricalDrawing"
  "sitekeeperUITests/SitekeeperUITests/testBusinessSearchOpensExactDocument"
  "sitekeeperUITests/SitekeeperUITests/testCustomLaborTypesRemainEditableAfterHistoryAndRestart"
  "sitekeeperUITests/SitekeeperUITests/testAccessibilityAXXXLCoreFlowsRemainOperable"
  "sitekeeperUITests/SitekeeperUITests/testEnglishLaborEntryUsesTranslatedLabels"
  "sitekeeperUITests/SitekeeperUITests/testProjectKeyboardToolbarNavigatesFieldsAndSurvivesRotation"
  "sitekeeperUITests/SitekeeperUITests/testCalculatorKeyboardDoneDismissesAndAllowsFurtherInput"
  "sitekeeperUITests/SitekeeperUITests/testQuickNoteKeyboardDonePreservesDraft"
  "sitekeeperUITests/SitekeeperUITests/testLaborSheetKeyboardToolbarStaysWithinTheForm"
  "sitekeeperUITests/SitekeeperUITests/testFileSearchOpensFileOnlyMatchAndKeepsIPadSelectionAfterRotation"
  "sitekeeperUITests/SitekeeperUITests/testQuickNotePDFPreviewSupportsSearchCloseAndReopen"
  "sitekeeperUITests/SitekeeperUITests/testCorruptPDFShowsFailureAndAnotherAttachmentStillOpens"
  "sitekeeperUITests/SitekeeperUITests/testQuotationKeyboardNavigationUsesVisibleFieldsForBothPriceModes"
  "sitekeeperUITests/SitekeeperUITests/testMaterialLibraryRejectsZeroQuantityForSingleAndBatchAppend"
)
if [[ "$DEVICE_FAMILY" == "ipad" ]]; then
  TESTS+=("sitekeeperUITests/SitekeeperUITests/testIPadOnboardingProjectComposerDoesNotReopenAfterModuleSwitch")
fi
ONLY_TESTING_ARGS=()
for test_name in "${TESTS[@]}"; do
  ONLY_TESTING_ARGS+=("-only-testing:${test_name}")
done

echo "==> Running ${DEVICE_FAMILY} release UI smoke tests"
export DEVELOPER_DIR="$DEVELOPER_DIR_PATH"
sitekeeper_build_for_testing sitekeeper-iOS-UITests
sitekeeper_test_prebuilt "$DEVICE_FAMILY" sitekeeper-iOS-UITests "$UI_TEST_TIMEOUT_SECONDS" \
  -resultBundlePath "$RESULT_BUNDLE_PATH" "${ONLY_TESTING_ARGS[@]}"

echo "==> Checking UI test results and runtime warnings"
env DEVELOPER_DIR="$DEVELOPER_DIR_PATH" python3 scripts/release/check_ui_test_results.py \
  --result-bundle "$RESULT_BUNDLE_PATH"

echo "UI smoke tests passed for ${DEVICE_FAMILY}."
echo "Result bundle: $RESULT_BUNDLE_PATH"
