#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:$PATH"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

fail() {
  echo "[drawing-release-boundary] FAIL: $1" >&2
  exit 1
}

source "$ROOT_DIR/scripts/lib/policy_search.sh"

require_file() {
  local description="$1"
  local path="$2"

  [[ -f "$path" ]] || fail "$description is missing: $path"
}

require_pattern() {
  local description="$1"
  local path="$2"
  local pattern="$3"

  require_file "$description" "$path"
  if ! policy_search -q --fixed-strings "$pattern" "$path"; then
    fail "$description is missing expected marker '$pattern' in $path"
  fi
}

require_pattern_in_any() {
  local description="$1"
  local pattern="$2"
  shift 2

  local existing_paths=()
  local path
  for path in "$@"; do
    if [[ -f "$path" ]]; then
      existing_paths+=("$path")
    fi
  done

  [[ "${#existing_paths[@]}" -gt 0 ]] || fail "$description has no files to scan"
  if ! policy_search -q --fixed-strings "$pattern" "${existing_paths[@]}"; then
    fail "$description is missing expected marker '$pattern' in ${existing_paths[*]}"
  fi
}

FORBIDDEN_PRODUCTION_SYMBOLS=(
  LibreDWG
  CLibreDWG
  CADMetalRenderer
  CADRendererProvider
  SiteKeeperCADKernel
)

PRODUCTION_SCAN_PATHS=()
for path in Sources Widget project.yml sitekeeper.xcodeproj/project.pbxproj Native/AcadRustBridge/src; do
  if [[ -e "$path" ]]; then
    PRODUCTION_SCAN_PATHS+=("$path")
  fi
done

if [[ "${#PRODUCTION_SCAN_PATHS[@]}" -eq 0 ]]; then
  fail "no production paths were available to scan"
fi

RG_ARGS=(-n --color=never)
for symbol in "${FORBIDDEN_PRODUCTION_SYMBOLS[@]}"; do
  RG_ARGS+=(--regexp "$symbol")
done

FORBIDDEN_MATCHES="$(policy_matches "${RG_ARGS[@]}" "${PRODUCTION_SCAN_PATHS[@]}")"
if [[ -n "$FORBIDDEN_MATCHES" ]]; then
  echo "[drawing-release-boundary] FAIL: removed CAD kernel symbols still appear in production target inputs:" >&2
  echo "$FORBIDDEN_MATCHES" >&2
  echo >&2
  echo "Keep the production app on the MPL-2.0 acadrust CAD bridge and drawing ledger; do not reintroduce removed GPL CAD kernel symbols." >&2
  exit 1
fi

require_pattern "ProjectDrawing domain model" "Sources/Shared/Models/Projects/ProjectDomainDrawingTypes.swift" "struct ProjectDrawing"
require_pattern "ProjectDrawing allowed import contract" "Sources/Shared/Models/Projects/ProjectDomainDrawingTypes.swift" "allowedFileExtensions"
require_pattern "drawing file storage" "Sources/Shared/Services/Storage/Drawings/DrawingStorage.swift" "enum DrawingStorage"
require_pattern "DataStore drawing write port" "Sources/Shared/Services/Persistence/DataStore/Projects/DataStore+ProjectDrawingOps.swift" "appendProjectDrawing"
require_pattern "DataStore drawing write port" "Sources/Shared/Services/Persistence/DataStore/Projects/DataStore+ProjectDrawingOps.swift" "removeProjectDrawings"
require_pattern "drawing library tool entry" "Sources/Features/Checklists/Toolbox/ToolboxCatalog.swift" "drawing-library"
require_pattern "drawing library screen" "Sources/Features/Checklists/Drawings/DrawingLibraryToolView.swift" "DrawingLibraryToolView"
require_pattern "backup drawing metadata contract" "Sources/Shared/Services/Backups/BackupSnapshot.swift" "projectDrawings: [ProjectDrawing]"
require_pattern "backup drawing file contract" "Sources/Shared/Services/Backups/BackupSnapshot.swift" "drawingFiles: [DrawingBackupFile]"
require_pattern_in_any \
  "backup archive drawing files" \
  "DrawingStorage.fileURL" \
  "Sources/Shared/Services/Backups/BackupArchiveService.swift" \
  "Sources/Shared/Services/Backups/BackupArchiveService+Write.swift" \
  "Sources/Shared/Services/Backups/BackupArchiveRestoreSupport.swift"
require_pattern "export option preserves drawing index" "Sources/Shared/Services/Reporting/ReportBuilderTypes.swift" "includeProjectDrawings"
require_pattern "CSV export preserves drawing index" "Sources/Shared/Services/Reporting/ReportBuilder+CSVSections.swift" "project_drawings"
require_pattern "user export flow exposes drawing index" "Sources/Features/Profile/Exports/ExportView.swift" "includeProjectDrawings"

require_file "built-in CAD XCFramework" "Vendor/AcadRustBridge/CAcadRustBridge.xcframework/Info.plist"
cmp -s \
  "Native/AcadRustBridge/include/CAcadRustBridge.h" \
  "Vendor/AcadRustBridge/CAcadRustBridge.xcframework/ios-arm64/Headers/CAcadRustBridge.h" \
  || fail "XCFramework ios-arm64 header drifted from Native/AcadRustBridge/include/CAcadRustBridge.h"
cmp -s \
  "Native/AcadRustBridge/include/CAcadRustBridge.h" \
  "Vendor/AcadRustBridge/CAcadRustBridge.xcframework/ios-arm64_x86_64-simulator/Headers/CAcadRustBridge.h" \
  || fail "XCFramework simulator header drifted from Native/AcadRustBridge/include/CAcadRustBridge.h"
python3 scripts/cad/verify_bridge.py
require_pattern "MPL-2.0 CAD parser attribution" "THIRD_PARTY_NOTICES.md" "acadrust"
require_pattern "Bundled MPL-2.0 CAD parser attribution" "Sources/Resources/Legal/THIRD-PARTY-NOTICES.txt" "acadrust"
require_pattern "CAD preview route" "Sources/Shared/Views/AppFilePreview.swift" "case cad"
require_pattern "built-in CAD document viewer" "Sources/Shared/Views/CAD/AppCADDocumentView.swift" "struct AppCADDocumentView"

echo "[drawing-release-boundary] PASS: removed GPL CAD kernel symbols are absent and built-in CAD/ledger/export contracts remain present."
