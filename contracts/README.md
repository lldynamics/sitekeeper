# Sitekeeper Cross-Platform Contracts (`contracts/`)

This directory is the single source of truth for cross-platform data formats, persisted enum wire values, backup ZIP archives, and engineering calculation behavior shared between the iOS app (`Sources/`) and the Android app (`android/`).

## Directory Layout

| Path | Purpose |
| --- | --- |
| `contracts/backup/backup-contract.md` | Canonical specification of backup ZIP structure, `manifest.json`, `data/backup.json` (`BackupSnapshot` schema v2/v3), limits, path/leaf security, date/decimal/UUID rules, and all record models. |
| `contracts/backup/fixtures/generate_fixtures.py` | Deterministic Python generator for cross-platform backup ZIP test fixtures. |
| `contracts/backup/fixtures/v3-minimal-empty.zip` | Minimal valid schema v3 ZIP with empty collections. |
| `contracts/backup/fixtures/v3-full-golden.zip` | Full schema v3 ZIP covering all 21 record collections, key sets, nested objects, Chinese enum raw values, decimal strings, ISO-8601 + `yyyy-MM-dd` dates, `legacyDateProvenance`, and 4 attachment files under `files/`. |
| `contracts/backup/fixtures/v2-legacy-golden.zip` | Legacy schema v2 ZIP testing `yyyy-MM-dd HH:mm` UTC dates, missing optional arrays, missing `LaborRecord.workloadUnit`, singular `ProjectFinancialRecord.linkedDocumentId`, legacy `ConstructionMethod.steps`, unknown future fields, and ignored `paymentRecords`. |
| `contracts/enums/canonical-raw-values.json` | Complete persisted raw-value dictionary for every Codable enum in `Sources/Shared/Models/**` and `BackupArchiveManifest`. |
| `contracts/calculators/engineering-calculations-vectors.json` | Golden input/output/error vectors verified directly against `EngineeringCalculations.swift` and `SlopeHeightCalculation.swift`. |

## Source-of-Truth & Change Policy

1. **iOS `Sources/` remains authoritative** for existing backup wire compatibility (`BackupSnapshot`, `BackupArchiveService`, `Sources/Shared/Models/**`) and engineering calculation semantics (`EngineeringCalculations.swift`, `SlopeHeightCalculation.swift`).
2. **Same-commit / same-PR sync**: Any change to:
   - `BackupSnapshot.currentSchemaVersion` or supported schema versions
   - `manifest.json` fields or `metadataPath` (`"data/backup.json"`)
   - Backup ZIP prefixes (`files/photos/`, `files/drawings/`, `files/project-documents/`, `files/quick-note-attachments/`)
   - Model `CodingKeys`, persisted enum raw values, decimal/date serialization rules, or `ProjectDrawing` fields
   - Engineering calculator formulas, validation thresholds, or standard lookup tables

   **MUST** update the affected files under `contracts/`, regenerate fixtures with `generate_fixtures.py` if backup structure changed, update `docs/android-port-roadmap.md` if applicable, and verify both iOS (`release-gate.yml`) and Android (`android-ci.yml`) CI gates pass.

## Local Verification Commands

```bash
# 1. Verify release backup contract boundary guard
bash scripts/release/check_backup_contract_boundary.sh

# 2. Verify all JSON contracts parse cleanly
python3 -c '
import glob, json
for p in sorted(glob.glob("contracts/**/*.json", recursive=True)):
    with open(p, encoding="utf-8") as f:
        json.load(f)
    print("OK:", p)
'

# 3. Verify ZIP fixture integrity and expected entries
for z in contracts/backup/fixtures/*.zip; do
  unzip -t "$z"
  unzip -l "$z"
done

# 4. Run host-side Swift calculation & backup workflow contract tests (macOS)
swift test
```
