#!/usr/bin/env bash
set -euo pipefail
# Only recursive copies take a slot. The fixture checks run after it is released.
copy_manager="${HOME}/.codex/bin/copy-session.py"
if [[ -x "$copy_manager" && -z "${CODEX_COPY_OWNER_PID:-}" && "${1:-}" != --copy-scope ]]; then
  exec "$copy_manager" --scope -- bash "$0" --copy-scope "$@"
fi
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT_DIR/scripts/lib/policy_search.sh"
source "$ROOT_DIR/scripts/lib/localization_search.sh"
TASK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sitekeeper-policy-search.XXXXXX")"
trap 'rm -rf "$TASK_DIR"' EXIT
mkdir -p "$TASK_DIR/fixture/sub folder"
# Local ignore rules must not hide a violation from either release search backend.
mkdir -p "$TASK_DIR/fixture/vacated"
printf 'Probe.swift\n' > "$TASK_DIR/fixture/.ignore"
cat > "$TASK_DIR/fixture/sub folder/Probe.swift" <<'SWIFT'
store.dailyLogs.append(value)
store.dailyLogs = []
store.dailyLogs[0] = item
projectStore.replaceProjects(items)
Text("example").font(.system(size: 12))
UserDefaults.standard
@AppStorage("literal") var value = false
ForEach(items, id: \.offset) { item in Text(item) }
struct Model: @unchecked Sendable {}
PhotoStorage.delete(fileName: name)
SWIFT
for backend in auto grep; do
  SITEKEEPER_SEARCH_BACKEND="$backend" policy_search -n --glob '*.swift' \
    --regexp '(^|[^[:alnum:]_])store\.dailyLogs\.append[[:space:]]*\(' \
    --regexp '(^|[^[:alnum:]_])projectStore\.(set|replace)[A-Z]' "$TASK_DIR/fixture" > "$TASK_DIR/$backend.txt"
  [[ "$(wc -l < "$TASK_DIR/$backend.txt" | tr -d ' ')" == 2 ]]
  [[ -z "$(SITEKEEPER_SEARCH_BACKEND="$backend" policy_search -q --fixed-strings 'store.dailyLogs = []' "$TASK_DIR/fixture")" ]]
  if SITEKEEPER_SEARCH_BACKEND="$backend" policy_search -q 'absentMarker' "$TASK_DIR/fixture"; then
    echo 'No-match query returned success' >&2; exit 1
  fi
done
cmp "$TASK_DIR/auto.txt" "$TASK_DIR/grep.txt"

# Match Xcode's resolved input list, including spaces and a vacated directory.
(
  cd "$TASK_DIR"
  export SRCROOT="$TASK_DIR" SCRIPT_INPUT_FILE_LIST_0="$TASK_DIR/resolved.xcfilelist"
  printf '%s\n' "$TASK_DIR/fixture/sub folder/Probe.swift" > "$SCRIPT_INPUT_FILE_LIST_0"
  policy_matches -n --glob '*.swift' 'UserDefaults' fixture | grep -q '^fixture/sub folder/Probe.swift:'
  policy_matches -n --glob '*.swift' 'absentMarker' fixture
  for invalid in "" "$TASK_DIR/fixture/Missing.swift" "$TASK_DIR/other/Probe.swift"; do
    printf '%s\n' "$invalid" > "$SCRIPT_INPUT_FILE_LIST_0"
    if policy_matches -n --glob '*.swift' 'UserDefaults' fixture >/dev/null 2>&1; then
      echo 'Accepted an incomplete Xcode input list' >&2
      exit 1
    fi
  done
)

cat > "$TASK_DIR/fixture/Han.swift" <<'SWIFT'
Text("中文")
Text("English")
SWIFT
for backend in auto grep; do
  SITEKEEPER_SEARCH_BACKEND="$backend" localization_search 'Text\("[^"\n]*[\p{Han}][^"\n]*"\)' "$TASK_DIR/fixture" > "$TASK_DIR/han-$backend.txt"
  [[ "$(wc -l < "$TASK_DIR/han-$backend.txt" | tr -d ' ')" == 1 ]]
done
cmp "$TASK_DIR/han-auto.txt" "$TASK_DIR/han-grep.txt"
[[ -n "$(SITEKEEPER_SEARCH_BACKEND=grep localization_search '[' "$TASK_DIR/fixture" 2>/dev/null || true)" ]]

# Exercise the actual guards in a disposable source copy, including negative cases.
cad_header=Native/AcadRustBridge/include/CAcadRustBridge.h
mkdir -p "$TASK_DIR/repo/contracts/backup" "$TASK_DIR/repo/$(dirname "$cad_header")"
cp "$ROOT_DIR/contracts/backup/backup-contract.md" "$TASK_DIR/repo/contracts/backup/"
cp "$ROOT_DIR/Native/AcadRustBridge/include/module.modulemap" "$TASK_DIR/repo/Native/AcadRustBridge/include/"
cp "$ROOT_DIR/$cad_header" "$TASK_DIR/repo/$cad_header"
cp -R "$ROOT_DIR/Native/AcadRustBridge/"{Cargo.toml,Cargo.lock,src} "$TASK_DIR/repo/Native/AcadRustBridge/"
mkdir -p "$TASK_DIR/repo/contracts/backup/fixtures"
cp "$ROOT_DIR/contracts/backup/fixtures/v3-cad.zip" "$TASK_DIR/repo/contracts/backup/fixtures/"
for path in Sources Widget Tests docs scripts Vendor project.yml sitekeeper.xcodeproj THIRD_PARTY_NOTICES.md; do
  cp -R "$ROOT_DIR/$path" "$TASK_DIR/repo/"
done
GUARDS=(datastore_write_policy dynamic_type_policy file_deletion_policy swiftui_identity_policy unchecked_sendable_policy userdefaults_policy backup_contract_boundary drawing_release_boundary)
for backend in auto grep; do
  for guard in "${GUARDS[@]}"; do
    SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_$guard.sh" > "$TASK_DIR/$guard-$backend.log"
  done
done
for backend in auto grep; do
  SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/localization/check_localization_hardcoded_ui.sh" --strict > "$TASK_DIR/clean-localization-$backend.log"
  for violation in 'AppLocalization.string("hello \(world)")' 'String(localized: "hello \(world)")'; do
    echo "$violation" > "$TASK_DIR/repo/Sources/PolicyViolation.swift"
    if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/localization/check_localization_hardcoded_ui.sh" --strict > "$TASK_DIR/localization-$backend.log" 2>&1; then exit 1; fi
    grep -q 'Interpolated localized keys: 1' "$TASK_DIR/localization-$backend.log" || { cat "$TASK_DIR/localization-$backend.log"; exit 1; }
  done
  rm "$TASK_DIR/repo/Sources/PolicyViolation.swift"
  echo 'projectStore.updateProject(item)' > "$TASK_DIR/repo/Sources/Features/PolicyViolation.swift"
  if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_datastore_write_policy.sh" > "$TASK_DIR/update-$backend.log" 2>&1; then
    echo "Guard missed updateProject" >&2; exit 1
  fi
  rm "$TASK_DIR/repo/Sources/Features/PolicyViolation.swift"
  for probe in \
    'swiftui_identity_policy|ForEach(Array(rows.enumerated()), id: \.0)' \
    'swiftui_identity_policy|ForEach(rows.indices, id: \.self)' \
    'swiftui_identity_policy|ForEach(pendingIndexes, id: \.self)' \
    'swiftui_identity_policy|ForEach(Array(0..<min(rows.count, 5)), id: \.self)' \
    'file_deletion_policy|DocumentStorage.delete' \
    'file_deletion_policy|QuickNoteAttachmentStorage.clearAttachmentsDirectory()' \
    'unchecked_sendable_policy|struct X: @unchecked Sendable {} // class Foo' \
    'datastore_write_policy|store.versions.remove(at: 0)' \
    'datastore_write_policy|store.projects += other'; do
    guard="${probe%%|*}"
    echo "${probe#*|}" > "$TASK_DIR/repo/Sources/PolicyViolation.swift"
    if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_$guard.sh" > "$TASK_DIR/$guard-negative.log" 2>&1; then
      echo "Guard missed $probe" >&2; exit 1
    fi
    rm "$TASK_DIR/repo/Sources/PolicyViolation.swift"
  done
done
cp "$TASK_DIR/fixture/sub folder/Probe.swift" "$TASK_DIR/repo/Sources/PolicyViolation.swift"
for backend in auto grep; do
  for guard in "${GUARDS[@]:0:6}"; do
    if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_$guard.sh" > "$TASK_DIR/negative-$guard-$backend.log" 2>&1; then
      echo "Guard failed to reject injected violation: $guard ($backend)" >&2; exit 1
    fi
  done
done
rm "$TASK_DIR/repo/Sources/PolicyViolation.swift"
(
  cd "$TASK_DIR/repo"
  for module in Native/AcadRustBridge/include/module.modulemap Vendor/AcadRustBridge/CAcadRustBridge.xcframework/*/Headers/module.modulemap; do
    printf 'changed' >> "$module"
    if python3 scripts/cad/verify_bridge.py 2>/dev/null; then exit 1; fi
    cp "$ROOT_DIR/$module" "$module"
    python3 scripts/cad/verify_bridge.py
  done
  printf 'changed' >> Vendor/AcadRustBridge/CAcadRustBridge.xcframework/ios-arm64/libacadrust_bridge.a
  if python3 scripts/cad/verify_bridge.py 2>/dev/null; then exit 1; fi
  cp "$ROOT_DIR/Vendor/AcadRustBridge/CAcadRustBridge.xcframework/ios-arm64/libacadrust_bridge.a" Vendor/AcadRustBridge/CAcadRustBridge.xcframework/ios-arm64/
)
# A different byte limit or syntax budget must also break the contract guard.
spec=contracts/backup/backup-contract.md
for mutation in 's/134,217,728/134,217,729/g' 's/8,000,000/8,000,001/g'; do
  sed "$mutation" "$ROOT_DIR/$spec" > "$TASK_DIR/repo/$spec"
  for backend in auto grep; do
    if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_backup_contract_boundary.sh" > "$TASK_DIR/budget-$backend.log" 2>&1; then
      echo "Guard accepted a modified backup budget ($backend)" >&2; exit 1
    fi
    grep -q 'FAIL: Shared metadata' "$TASK_DIR/budget-$backend.log"
  done
done
cp "$ROOT_DIR/$spec" "$TASK_DIR/repo/$spec"
rm "$TASK_DIR/repo/Sources/Shared/Services/Fixtures/SampleDataFixture.swift"
rm "$TASK_DIR/repo/Sources/Features/Checklists/Drawings/DrawingLibraryToolView.swift"
for backend in auto grep; do
  for guard in backup_contract_boundary drawing_release_boundary; do
    if SITEKEEPER_SEARCH_BACKEND="$backend" bash "$TASK_DIR/repo/scripts/release/check_$guard.sh" > "$TASK_DIR/negative-$guard-$backend.log" 2>&1; then
      echo "Guard failed to reject missing contract input: $guard ($backend)" >&2; exit 1
    fi
  done
done
# Even a search failure producing no matches must fail the whole pipeline.
echo 'policy_search() { return 2; }' >> "$TASK_DIR/repo/scripts/lib/policy_search.sh"
for guard in "${GUARDS[@]}"; do
  if bash "$TASK_DIR/repo/scripts/release/check_$guard.sh" > "$TASK_DIR/error-$guard.log" 2>&1; then
    echo "Guard hid a search failure: $guard" >&2; exit 1
  fi
done
# A backend read/regex error must produce a diagnostic even when collected with || true.
[[ -n "$(SITEKEEPER_SEARCH_BACKEND=grep policy_search '[' "$TASK_DIR/fixture" 2>/dev/null || true)" ]]
echo 'PASS: search equivalence, quiet/fixed/no-match queries, 16 clean guards, rejected violations, module maps, and search-error handling.'
