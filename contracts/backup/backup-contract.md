# Sitekeeper Backup Archive Contract (Canonical)

> **Source of truth in iOS**:
> - `Sources/Shared/Services/Backups/BackupSnapshot.swift`
> - `Sources/Shared/Services/Backups/BackupArchiveService.swift`
> - `Sources/Shared/Services/Backups/BackupArchiveService+Validation.swift`
> - `Sources/Shared/Services/Backups/BackupArchiveService+Write.swift`
> - `Sources/Shared/Services/Backups/BackupArchiveService+Read.swift`
> - `Sources/Shared/Services/Backups/BackupArchiveLimits.swift`
> - `Sources/Shared/Services/Archiving/ZipArchiveReader.swift`
> - `Sources/Shared/Services/Archiving/ZipArchiveEnvelope.swift`
> - `Sources/Shared/Services/Storage/Documents/DocumentStorageFileFamily.swift` (`AttachmentStoragePath`)
> - `Sources/Shared/Models/**`

---

## 1. Archive Envelope & ZIP Structure

Only `.zip` archives are valid backup inputs. Plain `.json` backup files are rejected (`invalidBackup`).

### Required & Canonical ZIP Entry Paths

| Path / Prefix | Role | Required | Notes |
| --- | --- | --- | --- |
| `manifest.json` | `BackupArchiveManifest` JSON | **Yes** | Missing `manifest.json` fails with `missingManifest`. |
| `data/backup.json` | `BackupSnapshot` JSON | **Yes** | Missing `data/backup.json` fails with `missingMetadata`. Note: inside a ZIP, `photoFiles`, `drawingFiles`, `documentFiles`, and `quickNoteAttachmentFiles` are encoded as `[]`. |
| `README.txt` | Human-readable export summary | Written by exporter | UTF-8 text summary; ignored on import. |
| `files/photos/<fileName>` | Daily log & todo rectification photos | When referenced & present | Single leaf file name only (no nested subdirectories). |
| `files/drawings/<fileName>` | `ProjectDrawing` files (`pdf`, `dwg`, `dxf`) | When referenced & present | Single leaf file name only. |
| `files/project-documents/<fileName>` | `ProjectDocument` files | When referenced & present | Single leaf file name only. |
| `files/quick-note-attachments/<fileName>` | `QuickNote` & `ConstructionMethod` attachments | When referenced & present | Single leaf file name only. |

Unknown entries outside the canonical paths/prefixes are still validated for ZIP safety and size limits during scanning, and otherwise ignored by `BackupArchiveReadContents` / `BackupRestoreStage`.

---

## 2. `manifest.json` (`BackupArchiveManifest`)

Encoded with sorted keys, UTF-8 JSON.

| Key | Type | Required | Rules & Defaults |
| --- | --- | --- | --- |
| `schemaVersion` | `Int` | **Yes** | Must be in `supportedSchemaVersions = [2, 3]`. Current version is `3`. |
| `appVersion` | `String` | **Yes** | Semantic version string (e.g. `"1.0.4"`). |
| `appBuild` | `String` | **Yes** | Build number string (e.g. `"104"`). |
| `appName` | `String` | **Yes** | App display name (default `"工地掌柜"`). |
| `exportedAt` | `String` | **Yes** | Export timestamp string matching `BackupSnapshot.backupCreatedAt`. |
| `metadataPath` | `String` | **Yes** | **MUST equal `"data/backup.json"`**. Any other value is rejected with `invalidBackup`. |
| `cloudBackupScope` | `String?` | Optional | `"complete"` or `"partial"` when exported for cloud backup; omitted or `null` for local backups. |

---

## 3. Security, Path Safety & Archive Limits

### 3.1 ZIP Structural & Path Validation (`ZipArchiveEnvelope` & `SimpleZipArchiveReader`)

1. **Envelope completeness**:
   - Standard ZIP End of Central Directory (or ZIP64 EOCD + Locator) must exist, must not span multiple disks (`diskNumber == 0`), and must agree on entry counts.
   - Iterated valid entry count must equal header `entryCount`, and at least one `.file` entry must exist.
   - Encrypted or malformed headers that terminate iteration early are rejected (`invalidArchive`).
   - When general-purpose bit 3 is set, the complete ZIP32 or ZIP64 data descriptor must fit after the payload and before the next entry or central directory. Descriptors may include the optional signature. Their CRC32 and both byte counts must match the central directory.
   - Before the first read callback, the reader compares every entry's effective CRC32, compressed size and expanded size with the validated central directory.
2. **Entry path validation (`validateArchivePath`)**:
   - Non-empty, `utf8.count <= 65535` (`UInt16.max`), must not contain NUL (`\0`).
   - Must NOT start with `/` (`!path.hasPrefix("/")`).
   - Must NOT contain `\` or `:`.
   - Path segments split on `/` (after stripping a single trailing `/` for directories): must be non-empty and every segment must be non-empty, `!= "."`, and `!= ".."`.
   - Symlinks (`entry.type == .symlink`) are strictly rejected (`unsafePath`).
   - Duplicate entry paths are strictly rejected (`duplicateEntry`).
3. **Extraction & checksum integrity**:
   - Extracted byte count must not exceed declared `uncompressedSize` and must equal `uncompressedSize` at completion.
   - CRC32 of extracted payload must match entry `checksum` (`checksumMismatch`).
4. **Attachment leaf validation (`AttachmentStoragePath.isSafeLeaf`)**:
   - Extracted leaf after prefix (`files/photos/`, `files/drawings/`, `files/project-documents/`, `files/quick-note-attachments/`) must satisfy:
     - `!name.isEmpty`
     - `name != "." && name != ".."`
     - `!name.contains("/") && !name.contains("\\") && !name.contains("\0")`
   - Both ZIP entry paths under `files/...` AND all referenced `fileName` strings in `data/backup.json` (except intentional empty strings in metadata-only/cloud backups) must pass leaf validation (`validateAttachmentReferences()`).
   - Embedded file entries (`photoFiles`, `drawingFiles`, `documentFiles`, `quickNoteAttachmentFiles`) in JSON never allow empty `fileName`.
5. **Case-insensitive / Unicode NFC aliasing (`AttachmentStoragePath.comparisonKey`)**:
   - Comparison key = `en_US_POSIX` case-insensitive folding + Unicode NFC (`precomposedStringWithCanonicalMapping`).
   - On export: distinct files on disk whose names collapse to the same `comparisonKey` cause export failure (`unsafeAttachmentPath`).
   - On restore: duplicate ZIP entries under the same prefix whose names collapse to the same `comparisonKey` are accepted **only** if file size and SHA-256 digest match identically; otherwise rejected (`duplicateEntry`).

### 3.2 Size & Entry Count Limits (`BackupArchiveLimits`)

| Profile | `maximumEntryBytes` | `maximumTotalBytes` | `maximumEntryCount` | `maximumMetadataBytes` (`data/backup.json`) | `manifest.json` Cap |
| --- | --- | --- | --- | --- | --- |
| `backup` (streaming import/export & validation) | `1 GiB` (`1,073,741,824`) | `32 GiB` (`34,359,738,368`) | `100,000` | `128 MiB` (`134,217,728`) | `1 MiB` (`1,048,576`) |
| `inMemory` (production) | `500 MiB` (`524,288,000`) | `500 MiB` (`524,288,000`) | `20,000` | `min(entryLimit, 128 MiB)` | `1 MiB` |
| `inMemory` (staging) | `700 MiB` (`734,003,200`) | `700 MiB` (`734,003,200`) | `20,000` | `min(entryLimit, 128 MiB)` | `1 MiB` |
| `inMemory` (development) | `1 GiB` (`1,073,741,824`) | `1 GiB` (`1,073,741,824`) | `20,000` | `min(entryLimit, 128 MiB)` | `1 MiB` |

The UTF-8 JSON structural budget on both platforms is min(8,000,000, max(200,000, floor(bytes / 8))) units with a depth limit of 48. Each container opening, comma and colon outside strings costs one unit. Readers and writers enforce both budgets. This restores the v3 byte ceiling while retaining a bounded parser. Extremely dense historical documents can still exceed this limit.

- Large archive UI warning threshold (`largeArchiveWarningBytes`): `1 GiB` (`1,073,741,824`).
- Both `entry.uncompressedSize` and `entry.compressedSize` are checked against `maximumEntryBytes`.
- If an entry or the whole archive expands beyond `64 MiB`, its expanded size must be at most 512 times the corresponding compressed size.

---

## 4. Wire Value Serialization Rules

### 4.1 Unknown Keys & Missing Collections
- **Ignore unknown keys** at top level (`BackupSnapshot`), nested objects, and array elements. Legacy v1 `paymentRecords` array in v2 snapshots is ignored cleanly.
- **Missing optional collections** default to empty `[]`.
- **`schemaVersion` gate**: `schemaVersion` MUST be present as an integer in `[2, 3]`. Missing `schemaVersion` or any other version fails with `DecodingError` / `unsupportedSchemaVersion`.

### 4.2 UUIDs
- Standard RFC 4122 hyphenated UUID strings (36 chars).
- iOS `UUID.uuidString` encodes **uppercase** hex (e.g., `"10000000-0000-4000-8000-000000000001"`).
- Decoders on both platforms MUST accept uppercase and lowercase hex case-insensitively. Android should prefer uppercase when serializing for maximum byte/diff parity with iOS.

### 4.3 Duplicate Record Identifier Validation (`validateRecordIdentifiers`)
Every `id` must be unique within its collection (references across collections or owners may repeat IDs). Duplicate IDs fail decode (`BackupSnapshotIdentifierError`).
Checked collections:
- All 21 root identifiable arrays: `materialItems`, `quoteItems`, `laborRecords`, `projects`, `dailyLogs`, `historyRecords`, `progressTasks`, `siteTodos`, `projectDrawings`, `projectContacts`, `projectFinancialRecords`, `projectDocuments`, `quickNotes`, `projectWarehouseMovements`, `templates`, `materialPriceEntries`, `materialSheetDrafts`, `supplierProfiles`, `constructionMethods`, `userMaterials`, `deletedUserMaterials`.
- Nested collections:
  - `projects[].paymentPlans`
  - `projects[].paymentPlans[].installments`
  - `projects[].changeOrders`
  - `projects[].acceptanceRecords`
  - `projects[].acceptanceRecords[].items`
  - `dailyLogs[].photos`
  - `siteTodos[].review?.history`
  - `projectDocuments[].statusHistory`
  - `quickNotes[].attachments`
  - `materialSheetDrafts[].items`
  - `constructionMethods[].attachments`
  - `constructionMethods[].tutorialAttachments`

### 4.4 Dates (`BusinessDateValue` & `Formatters`)

| Kind | Canonical v3 Wire Format | Legacy / Accepted Inputs | Notes |
| --- | --- | --- | --- |
| Empty | `""` (or `null` for `BusinessDateValue?`) | `""`, whitespace | Never replaced with current date. |
| Civil Day (date-only) | `"yyyy-MM-dd"` (e.g. `"2026-06-01"`) | `"yyyy/M/d"`, `"yyyy-M-d"` | Timezone-independent calendar day; invalid dates like `"2024-02-30"` are `.unresolved`, not coerced. |
| Clock Instant | ISO-8601 UTC with ms: `"yyyy-MM-dd'T'HH:mm:ss.SSSZ"` (e.g. `"2026-06-15T08:30:00.000Z"`) | `"yyyy-MM-dd'T'HH:mm:ssZ"`, ISO-8601 with offset (e.g. `+08:00`), `"yyyy-MM-dd HH:mm:ss'Z'"`, legacy zone-less `"yyyy-MM-dd HH:mm"` / `"yyyy-MM-dd HH:mm:ss"` | **Zone-less `HH:mm` / `HH:mm:ss` strings from v2 are ALWAYS interpreted as UTC.** |
| Snapshot / Manifest Timestamp | `"yyyy-MM-dd HH:mm:ss'Z'"` (UTC) or ISO-8601 | `"yyyy-MM-dd HH:mm"` (v2) | `BackupSnapshot.backupCreatedAt` & `BackupArchiveManifest.exportedAt`. |
| Unrecognized | Preserved verbatim (`legacyEncoding`) | Any non-matching string | Treated as `.unresolved(text)`; never causes decode failure or becomes `now()`. |

#### v2 -> v3 `legacyDateProvenance` Audit
When `BackupSnapshot` decodes `schemaVersion == 2`:
1. `LegacyDateProvenance.capture(from:)` walks the original JSON across 17 root collections (`materialItems`, `quoteItems`, `laborRecords`, `projects`, `dailyLogs`, `historyRecords`, `progressTasks`, `siteTodos`, `projectDrawings`, `projectFinancialRecords`, `projectDocuments`, `quickNotes`, `projectWarehouseMovements`, `materialPriceEntries`, `materialSheetDrafts`, `supplierProfiles`, `constructionMethods`) plus root `backupCreatedAt`.
2. Any non-empty value for date fields (`date`, `arrivalDate`, `exportDate`, `createdAt`, `updatedAt`, `customerConfirmedDate`, `startDate`, `expectedEndDate`, `dueDate`, `completedAt`, `changedAt`, `formedAt`, `issuedAt`, `relatedLogDate`, `fileAvailabilityCheckedAt`, `externalOpenFailedAt`, `importedAt`, `sourceUpdatedAt`, `backupCreatedAt`) emits a `LegacyDateProvenance` audit entry with `sourceSchemaVersion = 2` and interpretation `"calendar-day-preserved-origin-unverified"`, `"legacy-UTC"`, `"legacy-UTC-or-explicit-zone"`, or `"explicit-zone-or-unrecognized-preserved"`.
3. `schemaVersion` is upgraded in-memory to `3`.
4. On encode, `legacyDateProvenance` is emitted in JSON only when non-empty.

### 4.5 Decimal Strings (`MoneyValue`, `QuantityValue`, `DecimalFieldStorage`)
- **Encode**: Always serialized as a JSON string (`""` when `.empty`, `"0"`, `"12500.50"`, etc.; never `0` for empty, never floating-point JSON numbers).
- **Decode**: Accepts JSON string (normalizing full-width `，` `。` `．`, whitespace, grouping commas, max 38 significant digits) OR JSON `Decimal` number, or `null` (treated as `.empty`).
- **`@NonNegativeDecimal`**: Any negative or `NaN` numeric value decoded into a `@NonNegativeDecimal` property becomes `.unresolved(wireText)`, preserving the text without silently turning negative into zero or keeping an old value.

### 4.6 Enums
See `contracts/enums/canonical-raw-values.json` for all 27+ persisted enums, exact Chinese/ASCII raw values, and fallback rules.

---

## 5. `BackupSnapshot` Root Schema (`data/backup.json`)

| Key | Type | Decode Default if Missing | Notes |
| --- | --- | --- | --- |
| `schemaVersion` | `Int` | **Required** (must be 2 or 3) | Upgraded to `3` on v2 decode. |
| `appVersion` | `String` | `""` | |
| `appBuild` | `String` | `""` | |
| `backupCreatedAt` | `String` | `""` | UTC timestamp string. |
| `legacyDateProvenance` | `[LegacyDateProvenance]` | `[]` | Encoded only if non-empty. |
| `materialItems` | `[MaterialItem]` | `[]` | Unique `id`. |
| `quoteItems` | `[QuoteItem]` | `[]` | Unique `id`. |
| `laborRecords` | `[LaborRecord]` | `[]` | Unique `id`. |
| `projects` | `[Project]` | `[]` | Unique `id`. |
| `dailyLogs` | `[DailyLog]` | `[]` | Unique `id`. |
| `historyRecords` | `[HistoryRecord]` | `[]` | Unique `id`. |
| `progressTasks` | `[ProgressTask]` | `[]` | Unique `id`. |
| `siteTodos` | `[SiteTodo]` | `[]` | Unique `id`. |
| `projectDrawings` | `[ProjectDrawing]` | `[]` | Unique `id`. |
| `projectContacts` | `[ProjectContact]` | `[]` | Unique `id`. |
| `projectFinancialRecords` | `[ProjectFinancialRecord]` | `[]` | Unique `id`. |
| `projectDocuments` | `[ProjectDocument]` | `[]` | Unique `id`. |
| `quickNotes` | `[QuickNote]` | `[]` | Unique `id`. |
| `projectWarehouseMovements` | `[ProjectWarehouseMovement]` | `[]` | Unique `id`. |
| `templates` | `[ProjectTemplate]` | `[]` | Unique `id`. |
| `materialPriceEntries` | `[MaterialPriceEntry]` | `[]` | Unique `id`. |
| `materialSheetDrafts` | `[MaterialSheetDraft]` | `[]` | Unique `id`. |
| `supplierProfiles` | `[SupplierProfile]` | `[]` | Unique `id`. |
| `constructionMethods` | `[ConstructionMethod]` | `[]` | Unique `id`. |
| `favoriteMaterialKeys` | `[String]` | `[]` | Ordered list of `MaterialIdentity.key(...)`. |
| `recentMaterialKeys` | `[String]` | `[]` | Ordered list of `MaterialIdentity.key(...)`. |
| `userMaterials` | `[UserMaterial]` | `[]` | Unique `id`. |
| `deletedUserMaterials` | `[UserMaterial]` | `[]` | Unique `id` (tombstones). |
| `hiddenPresetKeys` | `Set<String>` (JSON Array) | `[]` | Unique string array in JSON. |
| `photoFiles` | `[PhotoBackupFile]` | `[]` | Always `[]` in ZIP `data/backup.json`; `{fileName, data(base64)}` in memory. |
| `drawingFiles` | `[DrawingBackupFile]` | `[]` | Always `[]` in ZIP `data/backup.json`. |
| `documentFiles` | `[ProjectDocumentBackupFile]` | `[]` | Always `[]` in ZIP `data/backup.json`. |
| `quickNoteAttachmentFiles` | `[QuickNoteAttachmentBackupFile]` | `[]` | Always `[]` in ZIP `data/backup.json`. |

---

## 6. Model Field Contracts (`CodingKeys` & Edge Rules)

### 6.1 `Project`
Fields:
- `id`: `UUID` (default new UUID if missing)
- `name`: `String` (**required** in JSON)
- `location`: `String` (default `""`)
- `status`: `ProjectStatus` (fallback `"进行中"`)
- `customerName`: `String` (default `""`)
- `customerPhone`: `String` (default `""`)
- `startDate`: `BusinessDateValue` (default `""`)
- `expectedEndDate`: `BusinessDateValue` (default `""`)
- `managerName`: `String` (default `""`)
- `contractAmount`: `MoneyValue` (`@NonNegativeDecimal`, default `""`)
- `paidAmount`: `MoneyValue` (`@NonNegativeDecimal`, default `""`)
- `paymentStatus`: `PaymentStatus` (fallback `"未收款"`)
- `materialCost`: `MoneyValue` (`@NonNegativeDecimal`, default `""`)
- `laborCost`: `MoneyValue` (`@NonNegativeDecimal`, default `""`)
- `requiredDocumentCategories`: `[ProjectDocumentCategory]` (normalized to non-empty canonical subset of the 8 archive categories; missing/empty yields all 8 default archive categories)
- `paymentPlans`: `[ProjectPaymentPlan]` (default `[]`; omitted on encode if empty)
- `changeOrders`: `[ProjectChangeOrder]` (default `[]`; omitted on encode if empty)
- `acceptanceRecords`: `[ProjectAcceptanceRecord]` (default `[]`; omitted on encode if empty)
- `businessQuoteVersion`: `String?` (optional)

#### Nested: `ProjectPaymentPlan` & `ProjectPaymentInstallment`
- `ProjectPaymentPlan`: `id: UUID`, `title: String`, `direction: ProjectFinancialDirection`, `counterparty: String`, `installments: [ProjectPaymentInstallment]`, `isArchived: Bool`, `remindersEnabled: Bool`, `createdAt: BusinessDateValue`.
- `ProjectPaymentInstallment`: `id: UUID`, `title: String`, `dueDate: BusinessDateValue`, `amount: MoneyValue`, `isRetention: Bool`.

#### Nested: `ProjectChangeOrder`
- `id: UUID`, `title: String`, `detail: String`, `kind: Kind` (`"addition"` or `"deduction"`, default `"addition"`, omitted on encode when `"addition"`), `proposedAmount: MoneyValue`, `confirmedAmount: MoneyValue`, `requester: String`, `createdAt: BusinessDateValue`, `confirmationState: ConfirmationState` (`"draft"`, `"pendingConfirmation"`, `"confirmed"`, `"declined"`), `confirmedBy: String`, `confirmedAt: BusinessDateValue?`, `confirmationNote: String`, `documentIDs: [UUID]`.

#### Nested: `ProjectAcceptanceRecord` & `ProjectAcceptanceChecklistItem`
- `ProjectAcceptanceRecord`: `id: UUID`, `templateID: String` (default `"custom"`), `title: String`, `location: String`, `inspector: String`, `inspectedAt: BusinessDateValue`, `conclusion: String`, `items: [ProjectAcceptanceChecklistItem]`, `photoFileNames: [String]` (omitted on encode if empty; single-leaf file names referencing project daily log photos), `archivedDocumentID: UUID?`, `createdAt: BusinessDateValue`, `updatedAt: BusinessDateValue`.
- `ProjectAcceptanceChecklistItem`: `id: UUID`, `title: String`, `isPassed: Bool`, `note: String`.

### 6.2 `DailyLog` & `LogPhoto`
- `DailyLog`: `id: UUID`, `date: BusinessDateValue` (**required**), `weather: String` (**required**), `content: String` (**required**), `workers: QuantityValue` (`@NonNegativeDecimal`, default `""`), `photoFileName: String?` (legacy single-photo field), `photos: [LogPhoto]` (default `[]`), `safety: String`, `materials: String`, `tomorrowPlan: String`, `qualityIssue: String`, `rectification: String`, `confirmer: String`, `linkedConstructionMethodIDs: [UUID]` (default `[]`), `projectId: UUID?`.
- `LogPhoto`: `id: UUID`, `fileName: String` (**required**), `note: String` (default `""`), `tag: PhotoTag` (fallback `"现场"`), `sourcePhotoID: UUID?`.

### 6.3 `SiteTodo` & `SiteTodoReview`
- `SiteTodo`: `id: UUID`, `title: String`, `owner: String`, `dueDate: BusinessDateValue`, `priority: TodoPriority` (fallback `"中"`), `issueType: TodoIssueType` (fallback `"其他"`), `drawingIssueLocation: String`, `drawingIssueLayerOrPage: String`, `drawingIssueMeasurement: String`, `drawingIssueCloseEvidence: String`, `rectificationBeforePhotoFileName: String?`, `rectificationAfterPhotoFileName: String?`, `isDone: Bool`, `completedAt: BusinessDateValue?`, `review: SiteTodoReview?`, `note: String`, `linkedConstructionMethodIDs: [UUID]`, `projectId: UUID?`.
- **Review completion normalization**: If `review != nil`, `isDone` MUST equal `review.hasValidClosure` (`review.status == "closed"`, `review.history.last?.outcome == "passed"`, `reviewedAt` resolved, `reviewer` non-blank). If `review.status == "closed"` without valid closure, it resets to `"rectifying"` and `completedAt = nil`.
- `SiteTodoReview`: `status: Status` (`"rectifying"`, `"awaitingReview"`, `"closed"`), `reviewer: String`, `history: [Record]`, `pendingNote: String?`.
- `SiteTodoReview.Record`: `id: UUID`, `outcome: Outcome` (`"passed"`, `"returned"`), `reviewedAt: BusinessDateValue`, `reviewer: String`, `note: String`.

### 6.4 `ProgressTask`
- `id: UUID`, `projectId: UUID`, `title: String`, `startDate: BusinessDateValue`, `dueDate: BusinessDateValue`, `completion: Double` (`0.0...1.0`), `note: String`, `linkedPaymentInstallmentID: UUID?` (optional payment installment linkage for completion reminders; omitted when `nil`).

### 6.5 `ProjectContact`
- `id: UUID`, `projectId: UUID` (**required**), `relatedProjectIds: [UUID]` (deduplicated, excludes `projectId`), `name: String`, `role: ProjectContactRole` (fallback `"业主"`), `company: String`, `phone: String`, `note: String`.

### 6.6 `ProjectDrawing`
- `id: UUID`, `projectId: UUID` (**required**), `name: String`, `drawingNumber: String`, `discipline: String`, `floorArea: String`, `fileName: String`, `fileType: String` (`"pdf"`, `"dwg"`, `"dxf"`), `version: String` (default `"V1"`), `isCurrentVersion: Bool` (default `true`), `issuedAt: BusinessDateValue`, `receiver: String`, `relatedLogDate: BusinessDateValue`, `pdfWorkspace: PDFBlueprintWorkspace?` (optional, non-destructive PDF blueprint scale calibration, measurements, redline strokes & issue pins; omitted when `nil`), `linkedTodoIDs: [UUID]`, `linkedLogIDs: [UUID]`, `linkedDocumentIDs: [UUID]`, `issueStatus: DrawingIssueStatus` (fallback `"无问题"`), `issueNote: String`, `fileAvailabilityStatus: ProjectDrawingFileAvailabilityStatus` (fallback `"unknown"`), `fileAvailabilityCheckedAt: BusinessDateValue`, `externalOpenFailureReason: String`, `externalOpenFailedAt: BusinessDateValue`, `importedAt: BusinessDateValue`, `note: String`.

### 6.7 `ProjectDocument` & `ProjectDocumentStatusHistoryEntry`
- `ProjectDocument`: `id: UUID`, `projectId: UUID` (**required**), `title: String`, `category: ProjectDocumentCategory` (fallback on decode: `"施工资料"`), `fileName: String`, `fileType: String` (default `"pdf"`), `pageCount: Int` (default `1`), `amount: MoneyValue` (`@NonNegativeDecimal`), `linkedFinancialRecordId: UUID?`, `linkedConstructionMethodIDs: [UUID]`, `submissionStatus: ProjectDocumentSubmissionStatus` (fallback `"未报验"`), `responsiblePerson: String`, `formedAt: BusinessDateValue`, `archiveNumber: String`, `workSection: String`, `createdAt: BusinessDateValue`, `note: String`, `statusHistory: [ProjectDocumentStatusHistoryEntry]`, `versionNumber: Int` (clamped `>= 1`), `versionState: ProjectDocumentVersionState` (fallback `"当前版"`), `replacesDocumentId: UUID?` (cleared if `== id`), `replacedByDocumentId: UUID?` (cleared if `== id`).
- `ProjectDocumentStatusHistoryEntry`: `id: UUID`, `fromStatus: ProjectDocumentSubmissionStatus`, `toStatus: ProjectDocumentSubmissionStatus`, `operatorName: String`, `changedAt: BusinessDateValue`, `reason: String`.

### 6.8 `ProjectFinancialRecord`, `BusinessRecordOrigin`, `ProjectPaymentAllocation`
- `ProjectFinancialRecord`: `id: UUID`, `projectId: UUID` (**required**), `date: BusinessDateValue`, `direction: ProjectFinancialDirection` (fallback `"支出"`), `category: ProjectFinancialCategory` (normalized for `direction`), `amount: MoneyValue` (`@NonNegativeDecimal`), `counterparty: String`, `invoiceNumber: String`, `linkedDocumentIds: [UUID]` (decodes `linkedDocumentIds`, or falls back to legacy singular `linkedDocumentId` if present; always encodes `linkedDocumentIds`), `status: ProjectFinancialStatus` (fallback `"正式"`), `dueDate: BusinessDateValue`, `reminderStatus: ProjectFinancialReminderStatus` (fallback `"不提醒"`), `note: String`, `origin: BusinessRecordOrigin?`, `paymentAllocation: ProjectPaymentAllocation?`.
- `BusinessRecordOrigin`: `materialItemID: UUID?`, `warehouseMovementID: UUID?`, `unitPrice: MoneyValue?`, `laborRecordIDs: [UUID]?`.
- `ProjectPaymentAllocation`: `planID: UUID`, `installmentID: UUID`.

### 6.9 `MaterialItem`, `QuoteItem`, `LaborRecord`, `HistoryRecord`
- `MaterialItem`: `id: UUID`, `name: String` (**required**), `quantity: QuantityValue` (`@NonNegativeDecimal`), `unit: String`, `unitPrice: MoneyValue` (`@NonNegativeDecimal`), `specification: String`, `brand: String`, `supplier: String`, `purchaseStatus: MaterialPurchaseStatus` (fallback `"未采购"`), `arrivalDate: BusinessDateValue`, `projectId: UUID?`.
- `QuoteItem`: `id: UUID`, `name: String`, `unitPrice: MoneyValue` (`@NonNegativeDecimal`), `quantity: QuantityValue` (`@NonNegativeDecimal`), `unit: String`, `notes: String`, `taxRate: QuantityValue` (`@NonNegativeDecimal`, default `"0"` if missing), `discountRate: QuantityValue` (`@NonNegativeDecimal`, default `"0"` if missing), `versionName: String` (default `"V1"`), `status: QuoteStatus` (fallback `"草稿"`), `customerConfirmedDate: BusinessDateValue`, `contractAmount: MoneyValue` (`@NonNegativeDecimal`), `projectId: UUID?`, `sectionName: String` (optional work-section grouping, defaults `""` when absent, omitted on encode when empty).
- `LaborRecord`: `id: UUID`, `date: BusinessDateValue` (**required**), `workers: QuantityValue` (`@NonNegativeDecimal`), `hours: QuantityValue` (`@NonNegativeDecimal`), `workloadUnit: LaborWorkloadUnit` (**decodes missing key as `"legacyUnspecified"`**), `unitRate: MoneyValue` (`@NonNegativeDecimal`), `workType: String`, `teamName: String`, `isSettled: Bool`, `note: String`, `projectId: UUID?`, `advanceDeduction: MoneyValue` (`@NonNegativeDecimal`, omitted on encode when empty), `linkedFinancialRecordID: UUID?`.
- `HistoryRecord`: `id: UUID`, `tool: String`, `input: String`, `result: String`, `date: BusinessDateValue`, `projectId: UUID?`.

### 6.10 `ProjectWarehouseMovement`
- `id: UUID`, `projectId: UUID` (**required**), `date: BusinessDateValue`, `movementType: WarehouseMovementType` (fallback `"入库"`), `materialName: String`, `specification: String`, `unit: String`, `quantity: QuantityValue` (`@NonNegativeDecimal`), `counterparty: String`, `handler: String`, `note: String`, `linkedDocumentIds: [UUID]`, `createdAt: BusinessDateValue`, `origin: BusinessRecordOrigin?`.

### 6.11 `QuickNote`, `QuickNoteAttachment`, `ProjectTemplate`, Knowledge & Library Models
- `QuickNote`: `id: UUID`, `title: String`, `content: String`, `projectId: UUID?`, `createdAt: BusinessDateValue`, `updatedAt: BusinessDateValue` (falls back to `createdAt` if missing), `attachments: [QuickNoteAttachment]`.
- `QuickNoteAttachment`: `id: UUID`, `kind: String` (`"photo"|"video"|"audio"|"drawing"|"file"`), `fileName: String`, `originalName: String`, `createdAt: BusinessDateValue`, `durationSeconds: Double?`.
- `ProjectTemplate`: `id: UUID`, `name: String`, `category: TemplateCategory`, `content: String`.
- `MaterialPriceEntry`: `id: UUID`, `name: String`, `specification: String`, `brand: String`, `unit: String`, `referencePrice: MoneyValue` (`@NonNegativeDecimal`), `supplier: String`, `category: String`, `note: String`, `updatedAt: BusinessDateValue`.
- `MaterialSheetDraft`: `id: UUID`, `title: String`, `projectId: UUID?`, `isArchived: Bool`, `exportProjectName: String`, `exportPreparer: String`, `exportDate: BusinessDateValue`, `items: [MaterialSheetDraftItem]`, `createdAt: BusinessDateValue`, `updatedAt: BusinessDateValue`.
- `MaterialSheetDraftItem`: `id: UUID`, `name: String`, `specification: String`, `unit: String`, `quantity: QuantityValue`, `unitPrice: MoneyValue`, `laborCost: MoneyValue`, `supplier: String`, `usageLocation: String`, `note: String`, `attachmentData: Data?` (Base64), `attachmentFileName: String?`.
- `SupplierProfile`: `id: UUID`, `name: String`, `category: String`, `contact: String`, `phone: String`, `address: String`, `note: String`, `updatedAt: BusinessDateValue`.
- `UserMaterial`: `id: UUID`, `name: String`, `specification: String`, `unit: String`, `category: String`.
- `ConstructionMethod`: `id: UUID`, `title: String`, `trade: String`, `versionName: String`, `publishStatus: PublishStatus` (default `"草稿"`), `tutorialBody: String`, `tutorialTextSize: TutorialTextSize` (legacy decode only; omitted on v3 encode), `tutorialAttachments: [QuickNoteAttachment]`, `procedureSteps: [String]` (falls back from legacy `steps` string), `qualityChecklist: [String]` (falls back from legacy `qualityStandard` string), `safetyChecklist: [String]` (falls back from legacy `safetyNotes` string), `attachments: [QuickNoteAttachment]`, `sourceID: String`, `sourceURL: String`, `sourceVersion: String`, `sourceUpdatedAt: BusinessDateValue`, `relatedStandards: [String]`, `relatedTemplates: [ConstructionMethodKnowledgeLink]`, `relatedArticles: [ConstructionMethodKnowledgeLink]`, `updatedAt: BusinessDateValue`.
- `ConstructionMethodKnowledgeLink`: `title: String`, `href: String`.
- `LegacyDateProvenance`: `path: String`, `originalText: String`, `interpretation: String`, `sourceSchemaVersion: Int`.

### Replacement preview fixtures

Both clients must preview the same three archives. Only `v3-full-golden.zip` permits a full restore.
`v3-partial.zip` contains one material and no projects. `v3-missing-original.zip` retains
the full metadata but omits the referenced photo. Neither may replace existing local data.
Regenerate with `python3 contracts/backup/fixtures/generate_fixtures.py`.

### Optional CAD metadata

Project drawings may include `cadWorkspace` with markups, per-layout scale factors, measurement records, material links, a substitute font and project drawing references. Markup points use the stored layout origin. Survey points and anchors use world coordinates. References hold drawing UUIDs and leaf names only.
Site to-dos may include `cadAnchor` with drawing ID, version, location text, coordinates and optional layer and layout names. Edits to the location text take precedence over a stale anchor.
Readers accept archives without these optional fields. Only project drawings opened after
the upgrade migrate existing local redlines. Standalone files stay device-local.
Android must preserve both optional JSON objects during import, edits and export. The synthetic v3-cad.zip fixture exercises both objects and includes a small DXF original.
Offline handoff ZIPs contain the original drawing, markup JSON and an optional filtered PDF with embedded photos. They are separate from restore archives.

### Device-local non-backed-up state (v1.0.5 boundary)

The following iOS v1.0.5 convenience and security states remain strictly device-local and are intentionally excluded from BackupSnapshot schema v3 (so cross-platform backup archives do not change schema version):

- Standalone and unmigrated legacy CAD redline markups (`Application Support/CADMarkups.json`)
- Persisted CAD viewport camera/layer states (`Application Support/CADViewStates.json`)
- Quick-note conversion indicator badges (`UserDefaults` key `quickNote.convertedMarkers`)
- On-device UI security/privacy flags (`privacy.maskAmountsEnabled`, `security.appLockBiometricEnabled`)
