#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$repo/scripts/release/shared_device.sh"
source "$repo/scripts/release/release_workspace.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/sitekeeper-release-check.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
ROOT_DIR="$work/project"
RUNNER_TEMP="$work/runner space"
export RUNNER_TEMP
mkdir -p "$ROOT_DIR/sitekeeper.xcodeproj" "$RUNNER_TEMP" "$work/other"
ln -s "$work/other" "$RUNNER_TEMP/sitekeeper-link"
ln -s "$work/other" "$RUNNER_TEMP/nested"
for DERIVED_DATA_PATH in "$RUNNER_TEMP" "$RUNNER_TEMP/sitekeeper-link" "$RUNNER_TEMP/unrelated" \
  "$RUNNER_TEMP/nested/sitekeeper-escape" "$work/other/.DerivedDataTest" /tmp /private/tmp; do
  if release_derived_path >/dev/null 2>&1; then
    echo "Unsafe path accepted: $DERIVED_DATA_PATH" >&2
    exit 1
  fi
done
DERIVED_DATA_PATH="$RUNNER_TEMP/sitekeeper-841-2-release-derived-data"
DERIVED_DATA_WAS_EXPLICIT=1
PRE_CLEAN_DERIVED_DATA=0
mkdir "$DERIVED_DATA_PATH"
touch "$DERIVED_DATA_PATH/preserved"
( prepare_derived_data )
[[ -f "$DERIVED_DATA_PATH/preserved" ]]
DERIVED_DATA_WAS_EXPLICIT=0
PRE_CLEAN_DERIVED_DATA=1
DERIVED_DATA_PATH="$ROOT_DIR/.DerivedDataRelease_fixture"
outcome=0
( prepare_derived_data && exit 46 ) || outcome=$?
[[ "$outcome" == 46 && ! -d "$DERIVED_DATA_PATH" ]]
# The one-click outer job owns its working directory. Its nested preflight
# keeps that directory, cleans the isolated sources and retains test evidence.
DERIVED_DATA_PATH="$ROOT_DIR/.DerivedDataRelease_one_click_fixture"
stage="$work/isolated"
results="$ROOT_DIR/build/Verification/preflight.fixture"
(
  prepare_derived_data
  touch "$DERIVED_DATA_PATH/outer"
  (
    source "$repo/scripts/release/release_workspace.sh"
    DERIVED_DATA_WAS_EXPLICIT=1
    PRE_CLEAN_DERIVED_DATA=0
    prepare_derived_data
    SITEKEEPER_TEST_STAGE="$stage"
    mkdir -p "$stage/source" "$results/ui.xcresult"
  )
  [[ -f "$DERIVED_DATA_PATH/outer" && ! -e "$stage" ]]
)
[[ ! -e "$DERIVED_DATA_PATH" && -d "$results/ui.xcresult" ]]
PRE_CLEAN_DERIVED_DATA=0
( prepare_derived_data )
[[ -d "$DERIVED_DATA_PATH" ]]
cd "$ROOT_DIR"
git init --quiet
printf 'v1' >project.yml
printf 'draft A' >sitekeeper.xcodeproj/project.pbxproj
first="$(release_project_fingerprint)"
printf 'draft B' >sitekeeper.xcodeproj/project.pbxproj
[[ "$first" != "$(release_project_fingerprint)" ]]
echo "[release-workspace] PASS"
