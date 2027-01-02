# Android Port Roadmap

The Android client is being rebuilt in a separate private repository. This roadmap describes target behavior. It does not certify any feature of the new client. This iOS repository owns the shared contracts and synthetic fixtures.

## Decision

- Keep native Android sources, tests, dependencies and builds in the standalone project. Track compatibility against reviewed versions of `contracts/`.
- Target **Overseas Google Play**:
  - Application ID: `com.chengjinfang.sitekeeper`
  - Check SDK levels and release configuration in the Android project.
  - Release artifact: Android App Bundle (`.aab`)
  - Localization: `zh-Hans` and `en` (matching iOS `AppLanguage` options)
- Use Kotlin, Jetpack Compose, Material 3, Room, DataStore, WorkManager, CameraX, Android **Photo Picker**, and **Storage Access Framework (SAF)**.
- Integrate Google Play Services (**FusedLocation** for optional jobsite watermark metadata, **ML Kit** document/receipt scanning, and **Google Drive** cloud backup) in P1/P2 without introducing broad all-files permissions.
- Reuse product concepts, workflows, model names, calculation rules (`contracts/calculators/engineering-calculations-vectors.json`), enum raw values (`contracts/enums/canonical-raw-values.json`), and backup ZIP contracts (`contracts/backup/backup-contract.md`). Do not attempt SwiftUI source-level reuse.
- Treat the current iOS backup ZIP contract as the exchange contract: `manifest.json` (`metadataPath == "data/backup.json"`), `data/backup.json` (`BackupSnapshot`), `README.txt`, and attachment directories `files/photos/`, `files/drawings/`, `files/project-documents/`, and `files/quick-note-attachments/`.
- Preview local PDF, image, basic text DXF and embedded DWG thumbnails. Keep the external viewer action for full DWG/DXF geometry and unsupported files.

Reference docs:
- Jetpack Compose: https://developer.android.com/compose
- Android architecture: https://developer.android.com/topic/architecture
- Room: https://developer.android.com/training/data-storage/room
- Android data and file storage: https://developer.android.com/training/data-storage
- Photo Picker: https://developer.android.com/training/data-storage/shared/photopicker
- WorkManager: https://developer.android.com/reference/androidx/work/WorkManager.html
- CameraX: https://developer.android.com/media/camera/camerax

## Current iOS & Shared Contract Anchors

- `project.yml` defines iOS targets (`sitekeeper-iOS`, widget extension, unit tests, UI tests); `Package.swift` defines host-side Swift contract validation targets.
- `Sources/App/RootView.swift` defines the main product modules: dashboard, records, checklist, quick note, profile (plus calculators).
- `Sources/Shared/Services/Backups/BackupSnapshot.swift` defines schema v3 (and v2 -> v3 date provenance migration).
- `Sources/Shared/Services/Backups/BackupArchiveService.swift` and `+Validation.swift` / `+Write.swift` / `+Read.swift` define `manifest.json`, `data/backup.json`, `README.txt`, and `files/...` prefixes.
- `Sources/Shared/Core/Sources/SitekeeperCalc/` contains the engineering calculator formulas, slope and height conversions, and validation limits.
- `Sources/Shared/Models/**` defines persisted `CodingKeys`, enum raw values, `BusinessDateValue`, and `DecimalFieldStorage` (`MoneyValue` / `QuantityValue`).
- `contracts/` holds the canonical backup spec, golden ZIP fixtures (`v3-minimal-empty.zip`, `v3-full-golden.zip`, `v2-legacy-golden.zip`), canonical enum raw values, and calculator golden vectors.
- iOS ships an offline local CAD viewer (`Native/AcadRustBridge` + Metal `AppCADDocumentView`) for DWG/DXF preview alongside external viewer sharing. The Android preview and external viewer flows need separate verification.

## MVP Scope

### P0: First Android Release

The first release supports the jobsite workflows that matter offline without platform lock-in:

- Local project list and project detail.
- Project create, edit, archive, and status tracking (including `paymentPlans`/`installments` and `changeOrders` awareness).
- Daily logs, photos metadata, safety/material/tomorrow-plan fields.
- Site todos with priority, issue type, due date, before/after photo references, completion state, and `SiteTodo.review` closure state.
- Progress tasks with start date, due date, completion, and note.
- Contacts linked to one or more projects.
- Materials, quotes, labor records (with `workloadUnit`), and project financial records (with `linkedDocumentIds`, `origin`, and `paymentAllocation`).
- Project documents as metadata (including `statusHistory` and versioning) plus imported local files.
- Project drawing metadata and imported local files with PDF/image previews, limited DXF and DWG previews and external viewer dispatch.
- Quick notes with text and basic attachments.
- **Engineering calculators** (`core:calc` + `feature:calculators`: unit converter, circuit current & breaker/wire ampacity sizing, voltage drop, conduit fill, cable tray fill, three-phase load balancing, tile estimation, slope/height calculator) with `historyRecords` logging.
- Local backup import/export compatible with the iOS v2/v3 backup ZIP contract (`manifest.json` + `data/backup.json` + `README.txt` + `files/...`).
- Settings needed for language (`zh-Hans` / `en`), appearance, local backup, and data import.

### P1: Field Productivity

- CameraX-based watermark camera (with optional Play Services FusedLocation location tag).
- Photo/video import via Android Photo Picker and SAF for daily logs, material sheets, warehouse movements, and quick notes.
- Audio recording and playback for quick notes.
- Material price database, suppliers, user materials, and construction methods.
- Warehouse inbound/outbound movements.
- Document scan / receipt OCR using Google ML Kit Document Scanner & Text Recognition.
- Android tablet/foldable adaptive layouts.

### P2: Advanced / Separate Track

- Google Drive appDataFolder / user-selected cloud backup sync with `cloudBackupScope` (`"complete"` / `"partial"`).
- Android home-screen Glance widgets.
- Full DWG/DXF geometry and CAD measurement evaluation.
- Deep app-to-app shortcuts and Android-specific integrations.

## Non-Goals For MVP

- No direct SwiftUI conversion.
- No wrapped `payload` backup format that iOS cannot read.
- No production DWG rendering promise until an Android CAD engine is selected and validated.
- No all-files storage permission (`MANAGE_EXTERNAL_STORAGE`) unless a Play Store policy review proves it is unavoidable.
- No attempt to clone every iPad detail before phone workflows are useful.

### Android CAD preview limits

The retired Compose attachment viewer drew the model space LINE, LWPOLYLINE, CIRCLE, ARC, TEXT and MTEXT subset from text DXF. It approximates arcs, ignores polyline bulges and omits blocks and complex formatting. Files over 16 MiB, more than 100,000 segments or more than 2,000 labels use the external viewer fallback. A DWG needs an embedded PNG or supported BMP preview. Its preview can be out of date. Neither preview is used for quantities.

The current Rust bridge exports an iOS XCFramework. Reusing the native geometry parser on Android would require Android ABI builds, JNI lifetime handling, render buffers and a separate validation pass with representative drawings. The prior preview did not require an NDK installation.

## Android Architecture

Start with the Android app module in its own repository. The previous module layout and native bridge are retired. Future changes can introduce separate domain, persistence or UI modules as needed. Keep the interoperability requirements below independent of those choices.

## Backup Contract Sync

### Compatibility Rules

- Use the iOS backup ZIP shape:
  - `manifest.json`: `schemaVersion`, `appVersion`, `appBuild`, `appName`, `exportedAt`, `metadataPath` (**must equal `"data/backup.json"`**), optional `cloudBackupScope` (`"complete"` / `"partial"`).
  - `data/backup.json`: flat `BackupSnapshot` metadata JSON (with `photoFiles`, `drawingFiles`, `documentFiles`, `quickNoteAttachmentFiles` encoded as `[]` inside ZIP packages).
  - `README.txt`: UTF-8 archive summary written on export, ignored on import.
  - Attachment directories:
    - `files/photos/`
    - `files/drawings/`
    - `files/project-documents/`
    - `files/quick-note-attachments/`
- Match `BackupSnapshot.currentSchemaVersion` (`3`); schema `2` remains readable with v2->v3 date provenance capture; unsupported schemas, schema-less JSON, plain `.json` files, and ZIP packages without `manifest.json` or with `metadataPath != "data/backup.json"` are rejected.
- Android must accept missing optional arrays as empty and reject duplicate `id` values within any collection.
- Android must ignore unknown keys at top level and record level (including legacy `paymentRecords`).
- Android must preserve UUID strings case-insensitively on decode and export canonical hyphenated UUID strings.
- Android must preserve enum raw values exactly (see `contracts/enums/canonical-raw-values.json`), including Chinese raw strings such as `进行中`, `高`, `收入` and ASCII keys such as `unknown`, `hour`, `workday`, `legacyUnspecified`, `confirmed`, `closed`.
- Android must preserve money and quantity fields as strings (`DecimalFieldStorage` / `MoneyValue` / `QuantityValue`), keeping empty `""` distinct from `"0"` and preserving fractional precision (e.g., `"12500.50"`).
- Dates stay as strings preserving iOS `BusinessDateValue` formats:
  - Civil day (date-only): `yyyy-MM-dd` (and tolerate legacy `yyyy/M/d`).
  - V3 clock instants: ISO-8601 UTC (`yyyy-MM-dd'T'HH:mm:ss.SSSZ` / `yyyy-MM-dd'T'HH:mm:ssZ`).
  - Snapshot/manifest timestamps: `yyyy-MM-dd HH:mm:ss'Z'` (UTC) or ISO-8601.
  - Legacy v2 zone-less timestamps: `yyyy-MM-dd HH:mm` / `yyyy-MM-dd HH:mm:ss` (interpreted as UTC).
- Attachment fields keep single-leaf file names (never `/` or `..` or absolute paths); actual file bytes live under `files/...` inside the ZIP package.
- New metadata must be optional top-level fields, never a wrapper that hides existing keys from iOS.
- When `BackupSnapshot.currentSchemaVersion`, manifest rules, or backup paths change in `Sources/`, update `contracts/`, regenerate `contracts/backup/fixtures/`, and verify the iOS checks locally. Validate the same reviewed fixtures in the separate Android project before claiming compatibility. Keep GitHub Actions disabled.

### Root Collections

| JSON key | iOS source model | Proposed Android storage |
| --- | --- | --- |
| `legacyDateProvenance` | `LegacyDateProvenance` | Room audit table / JSON blob (emitted when non-empty) |
| `projects` | `Project` | Room table (`paymentPlans`/`installments` & `changeOrders` child tables or JSON) |
| `dailyLogs` | `DailyLog` | Room table + photo child entries |
| `historyRecords` | `HistoryRecord` | Room table |
| `siteTodos` | `SiteTodo` | Room table (includes `review` & `review.history`) |
| `progressTasks` | `ProgressTask` | Room table |
| `projectContacts` | `ProjectContact` | Room table |
| `projectDrawings` | `ProjectDrawing` | Room table + file storage |
| `projectDocuments` | `ProjectDocument` | Room table + file storage (includes `statusHistory`) |
| `projectFinancialRecords` | `ProjectFinancialRecord` | Room table (includes `origin` & `paymentAllocation`) |
| `projectWarehouseMovements` | `ProjectWarehouseMovement` | Room table (includes `origin`) |
| `materialItems` | `MaterialItem` | Room table |
| `quoteItems` | `QuoteItem` | Room table |
| `laborRecords` | `LaborRecord` | Room table (includes `workloadUnit`) |
| `quickNotes` | `QuickNote` | Room table + attachment table |
| `templates` | `ProjectTemplate` | Room table |
| `materialPriceEntries` | `MaterialPriceEntry` | Room table |
| `materialSheetDrafts` | `MaterialSheetDraft` | Room table + child item table |
| `supplierProfiles` | `SupplierProfile` | Room table |
| `constructionMethods` | `ConstructionMethod` | Room table + child list tables or JSON columns |
| `userMaterials` | `UserMaterial` | Room table |
| `deletedUserMaterials` | `UserMaterial` | Room table or tombstone table |
| `favoriteMaterialKeys` | `[String]` | DataStore or Room table |
| `recentMaterialKeys` | `[String]` | DataStore or Room table |
| `hiddenPresetKeys` | `Set<String>` | DataStore or Room table |
| `photoFiles` | `PhotoBackupFile` | backup package only |
| `drawingFiles` | `DrawingBackupFile` | backup package only |
| `documentFiles` | `ProjectDocumentBackupFile` | backup package only |
| `quickNoteAttachmentFiles` | `QuickNoteAttachmentBackupFile` | backup package only |

### Key Nested & Migration Structures

- `Project.paymentPlans` (`ProjectPaymentPlan`) and `ProjectPaymentPlan.installments` (`ProjectPaymentInstallment`), paired with `ProjectFinancialRecord.paymentAllocation` (`ProjectPaymentAllocation`: `planID`, `installmentID`).
- `Project.changeOrders` (`ProjectChangeOrder` with `confirmationState`: `draft`, `pendingConfirmation`, `confirmed`, `declined`, and `documentIDs`).
- `SiteTodo.review` (`SiteTodoReview`: `status` in `rectifying`/`awaitingReview`/`closed`, `reviewer`, `history` of `passed`/`returned` records, `pendingNote`) with closure normalization (`isDone` synchronized to `hasValidClosure`).
- `ProjectDocument.statusHistory` (`ProjectDocumentStatusHistoryEntry`: `fromStatus`, `toStatus`, `operatorName`, `changedAt`, `reason`) plus `versionNumber`, `versionState`, `replacesDocumentId`, `replacedByDocumentId`.
- `LaborRecord.workloadUnit` (`LaborWorkloadUnit`: `hour`, `workday`, `legacyUnspecified`; missing key in legacy/v2 backups decodes as `legacyUnspecified`).
- `ProjectFinancialRecord.linkedDocumentIds` (falls back to legacy singular `linkedDocumentId` when `linkedDocumentIds` is missing) and optional `origin` (`BusinessRecordOrigin`).
- `ConstructionMethod` legacy `steps`/`qualityStandard`/`safetyNotes` strings map into `procedureSteps`/`qualityChecklist`/`safetyChecklist` arrays on decode and are omitted on v3 encode.

### ProjectDrawing Contract Fields

`ProjectDrawing` is the cross-platform drawing register record. Android must keep these iOS field names and raw values stable in Room and backup JSON:

| JSON key | Meaning | Android handling |
| --- | --- | --- |
| `fileName` | Logical file reference inside drawing storage / backup package | Preserve single leaf name exactly; do not store absolute paths in backups |
| `fileType` | Drawing original type such as `pdf`, `dwg`, or `dxf` | Preserve lowercase extension semantics |
| `version` | Version label such as `V1` | Preserve string |
| `isCurrentVersion` | Current drawing version flag | Preserve boolean |
| `fileAvailabilityStatus` | Original file state: `unknown`, `available`, or `missing` | Preserve raw value and default missing field to `unknown` |
| `fileAvailabilityCheckedAt` | Last local availability scan/open check time | Preserve string, allow empty |
| `externalOpenFailureReason` | Last external viewer failure/cancel reason | Preserve string, allow empty |
| `externalOpenFailedAt` | Last external viewer failure/cancel time | Preserve string, allow empty |
| `linkedTodoIDs`, `linkedLogIDs`, `linkedDocumentIDs` | Cross-record links | Preserve UUID strings |
| `cadWorkspace` | Optional drawing annotations, scales, surveys, references and material links | Preserve the entire object and numeric precision |

The optional site to-do `cadAnchor` follows the same preservation rule. Use `v3-cad.zip` to verify these fields on each platform.

Update `contracts/backup/fixtures/` whenever this table changes. DWG/DXF viewer availability is UI behavior; it must not change the backup shape.

### Core Entity Priorities

P0 entities:
- `Project` (including `paymentPlans`/`installments` and `changeOrders`)
- `DailyLog`
- `SiteTodo` (including `review`)
- `ProgressTask`
- `ProjectContact`
- `ProjectDocument` (including `statusHistory`)
- `ProjectDrawing`
- `ProjectFinancialRecord` (including `origin` & `paymentAllocation`)
- `MaterialItem`
- `QuoteItem`
- `LaborRecord` (including `workloadUnit`)
- `QuickNote`
- `HistoryRecord`

P1 entities:
- `ProjectWarehouseMovement`
- `MaterialPriceEntry`
- `MaterialSheetDraft`
- `SupplierProfile`
- `ConstructionMethod`
- `UserMaterial` / `deletedUserMaterials`
- preference arrays (`favoriteMaterialKeys`, `recentMaterialKeys`, `hiddenPresetKeys`)

Removed compatibility:
- Legacy backups without `schemaVersion`, schema versions other than 2 or 3, plain JSON backups, and ZIP packages without `manifest.json` or with `metadataPath != "data/backup.json"` are rejected.

### Enum Strategy

Keep raw values stable in the backup contract (authoritative mapping in `contracts/enums/canonical-raw-values.json`). Android exposes localized UI labels via `strings.xml` (`values` / `values-zh-rCN`), while persisted Room columns and exported JSON use exact iOS raw values.

Examples:

| Enum | Values |
| --- | --- |
| `ProjectStatus` | `进行中`, `暂停`, `已完成`, `已结算`, `已归档` |
| `PaymentStatus` | `未收款`, `部分收款`, `已收款` |
| `TodoPriority` | `高`, `中`, `低` |
| `TodoIssueType` | `安全`, `质量`, `材料`, `进度`, `其他` |
| `ProjectFinancialDirection` | `收入`, `支出` |
| `ProjectFinancialStatus` | `正式`, `草稿`, `已归档` |
| `ProjectDocumentCategory` | `请款资料`, `施工资料`, `施工技术`, `施工物资`, `施工测量`, `施工记录`, `施工试验`, `施工管理`, `过程验收`, `竣工验收`, `发票`, `收据`, `合同`, `验收资料`, `其他资料` |
| `PhotoTag` | `现场`, `整改前`, `整改后`, `隐蔽工程`, `材料进场`, `完工验收` |

### File Storage Rules

- Store app-owned imported files in app-specific internal storage (`context.filesDir`).
- Use Android Photo Picker and Storage Access Framework (SAF) for user-selected import/export destinations.
- Store Room records with single-leaf `fileName` references, never absolute paths or content URIs.
- Maintain separate directories for `photos`, `drawings`, `project-documents`, and `quick-note-attachments`.
- Export packages `manifest.json`, `data/backup.json`, `README.txt`, and referenced file bytes under `files/...`.
- Import validates ZIP paths/leaf names, verifies checksums & limits, stages files transactionally, and writes atomic Room + file replacements without altering logical `fileName` identifiers.

## Migration Milestones

### M0: Contract Freeze & Shared Infrastructure

Deliverables:
- `contracts/` directory with `backup-contract.md`, `canonical-raw-values.json`, `engineering-calculations-vectors.json`, and deterministic ZIP fixtures (`v3-minimal-empty.zip`, `v3-full-golden.zip`, `v2-legacy-golden.zip`).
- Matching versions of the reviewed contract fixtures for local checks on each platform.
- A clean Android build with no dependency on the iOS working tree.

Done when:
- All golden ZIP fixtures validate against both Swift and Android backup tests.
- All categories in `engineering-calculations-vectors.json` pass the Android calculator tests.

### M1: Core Persistence & Calculators

Deliverables:
- Room database, DAOs, and repositories for P0 entities.
- DataStore settings for language (`zh-Hans` / `en`), appearance, and preferences.
- Navigation shell (`Dashboard`, `Projects`/`Records`, `Checklist`, `QuickNote`, `Calculators`, `Profile`).
- MVP Engineering Calculators (`feature:calculators`) backed by `core:calc` and `historyRecords`.

Done when:
- Android unit tests and a debug build pass in the separate project.
- App launches on emulator, reads/writes Room, and runs calculators accurately.

### M2: Project Workflow MVP

Deliverables:
- Project list, filters, create/edit, status changes.
- Project detail with logs, todos (including review workflow), progress tasks, contacts, and finance summary (`paymentPlans`, `changeOrders`).
- Material items, quote items, labor records (`workloadUnit`), documents, and drawings register.

Done when:
- A user can create a project and manage daily logs, todos, progress tasks, contacts, documents, drawings, and finance records with restart persistence.

### M3: Backup Interop & Field Media

Deliverables:
- SAF import/export of ZIP backup packages (`manifest.json`, `data/backup.json`, `README.txt`, `files/...`) with merge/overwrite modes and progress/cancellation.
- Photo Picker / SAF media import, PDF/image preview, and external viewer dispatch for DWG/DXF.

Done when:
- Android imports `v3-full-golden.zip` and `v2-legacy-golden.zip`, and exports a ZIP archive that iOS `BackupArchiveService` imports cleanly.

### M4: Play Store Readiness & P1 Productivity

Deliverables:
- CameraX watermark camera, quick-note audio recording/playback, warehouse/price-list/construction-method modules, and ML Kit OCR evaluation.
- Google Play Data Safety declarations, store listing (`zh-Hans` + `en`), release signing config (outside VCS), and AAB internal testing track (`com.chengjinfang.sitekeeper`).

## Risk Register

| Risk | Impact | Mitigation |
| --- | --- | --- |
| CAD rendering is not portable | Full fidelity depends on a validated geometry engine | Keep limits visible and retain external DWG/DXF opening |
| iOS and Android backup formats drift | Import/export breaks | Compare the same synthetic fixtures and metadata limits in both repositories |
| Enum raw values are Chinese strings | Localization changes can corrupt data | Persist canonical raw values from `contracts/enums/canonical-raw-values.json`; localize UI labels separately |
| Numeric strings become numeric types | Precision/empty-field semantics change | Keep money, quantity, hours, and rates as decimal strings in JSON |
| Android scoped storage surprises | File import/export bugs | Use app-specific storage plus Photo Picker and SAF; avoid broad storage permission |
| Calculator floating-point or rounding drift | Engineering results mismatch iOS | Verify `core:calc` against Swift-generated `engineering-calculations-vectors.json` |
| Cloud backup before local parity | Debug surface grows too early | Finish local ZIP backup interop in MVP before P2 Google Drive sync |
