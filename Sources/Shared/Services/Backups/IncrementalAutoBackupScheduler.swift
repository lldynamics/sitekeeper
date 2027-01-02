import Foundation

extension UserPreferenceKeys {
    static let incrementalCloudFullScopeAccepted = "incrementalBackup.cloudFullScopeAccepted"
    static let incrementalCloudBudgetGB = "incrementalBackup.cloudBudgetGB"
    static let incrementalLastFailure = "incrementalBackup.lastFailure"
    static let incrementalFailureCount = "incrementalBackup.failureCount"
    static let incrementalBackupLastNotice = "incrementalBackup.lastNotice"
}

enum IncrementalBackupIntervalOption: Int, CaseIterable, Identifiable, Sendable {
    case twelveHours = 12
    case daily = 24
    case threeDays = 72
    case weekly = 168

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .twelveHours: AppLocalization.string("incremental_auto_interval_12h")
        case .daily: AppLocalization.string("incremental_auto_interval_24h")
        case .threeDays: AppLocalization.string("incremental_auto_interval_72h")
        case .weekly: AppLocalization.string("incremental_auto_interval_168h")
        }
    }
}

enum IncrementalAutoBackupOutcome: Equatable, Sendable {
    case created(IncrementalBackupDelta)
    case createdWithNotice(IncrementalBackupDelta, String)
    case skippedDisabled
    case skippedNotDue
    case skippedNoData
    case skippedUnchanged
    case failed(String)
}

/// Capture the authorization before taking the snapshot. A serial I/O queue or
/// file coordinator may delay each individual write, including the manifest.
struct IncrementalAutoBackupRequest: Sendable {
    let cloud: Bool
    let budget: Int
    private let preferences: UserPreferencesStore
    private let privacy: AutomaticBackupPrivacy
    private let requiresWiFi: Bool

    @MainActor
    init(cloud: Bool, preferences: UserPreferencesStore, lock: AppLockCoordinator?) throws {
        self.cloud = cloud
        self.preferences = preferences
        budget = preferences.int(UserPreferenceKeys.incrementalCloudBudgetGB, default: IncrementalCloudUsage.defaultGB)
        requiresWiFi = cloud && CloudBackupSettingsStore.loadAutoBackupRequiresWiFi(preferences: preferences)
        privacy = AutomaticBackupPrivacy(preferences: preferences)
        try privacy.authorize(lock: lock)
    }

    func checkWrite(usingWiFi: @autoclosure () -> Bool = CloudNetworkPolicyChecker.currentlyUsingWiFi) throws {
        try privacy.checkCurrent()
        guard IncrementalAutoBackupScheduler.stillEnabled(forCloud: cloud, preferences: preferences) else {
            throw CancellationError()
        }
        guard cloud else { return }
        guard budget == preferences.int(UserPreferenceKeys.incrementalCloudBudgetGB, default: IncrementalCloudUsage.defaultGB),
              requiresWiFi == CloudBackupSettingsStore.loadAutoBackupRequiresWiFi(preferences: preferences) else {
            throw CancellationError()
        }
        if requiresWiFi, !usingWiFi() {
            preferences.set(AppLocalization.string("自动备份已跳过：当前不是 Wi‑Fi 网络。"), for: UserPreferenceKeys.incrementalBackupLastNotice)
            throw CancellationError()
        }
    }
}

/// Runs low-overhead content-addressed incremental snapshots on app activation when enabled & due.
/// Skips redundant snapshot creation when metadata SHA-256 and attachment references are unchanged.
actor IncrementalAutoBackupScheduler {
    static let shared = IncrementalAutoBackupScheduler()
    private var isRunning = false

    static func isDue(now: Date, lastRunAt: Date?, intervalHours: Int) -> Bool {
        guard intervalHours > 0 else { return false }
        guard let lastRunAt else { return true }
        return now.timeIntervalSince(lastRunAt) >= TimeInterval(intervalHours) * 3600
    }

    func runIfDue(
        snapshot: BackupSnapshot,
        storeDirectory: URL,
        now: Date = Date(),
        lastRunAt: Date?,
        intervalHours: Int,
        keepMostRecent: Int = 10,
        attachmentResolver: ((IncrementalBlobFamily, String) -> URL)? = nil
    ) -> IncrementalAutoBackupOutcome {
        Self.executeIfDue(
            snapshot: snapshot,
            storeDirectory: storeDirectory,
            now: now,
            lastRunAt: lastRunAt,
            intervalHours: intervalHours,
            keepMostRecent: keepMostRecent,
            attachmentResolver: attachmentResolver
        )
    }

    nonisolated static func executeIfDue(
        snapshot: BackupSnapshot,
        storeDirectory: URL,
        now: Date = Date(),
        lastRunAt: Date?,
        intervalHours: Int,
        keepMostRecent: Int = 10,
        isCloudStore: Bool = false,
        cloudBudgetGB: Int = IncrementalCloudUsage.defaultGB,
        checkWrite: () throws -> Void = {},
        attachmentResolver: ((IncrementalBlobFamily, String) -> URL)? = nil
    ) -> IncrementalAutoBackupOutcome {
        guard isDue(now: now, lastRunAt: lastRunAt, intervalHours: intervalHours) else {
            return .skippedNotDue
        }
        do {
            guard let result = try IncrementalBackupStore.writeSnapshot(
                from: snapshot, in: storeDirectory,
                cloudLimitBytes: isCloudStore ? IncrementalCloudUsage.limitBytes(cloudBudgetGB) : nil,
                checkWrite: checkWrite, attachmentResolver: attachmentResolver, skipUnchanged: true
            ) else {
                try checkWrite()
                return .skippedUnchanged
            }
            if !isCloudStore {
                do {
                    let list = try IncrementalBackupStore.snapshotList(in: storeDirectory)
                    guard !list.incomplete else { throw IncrementalBackupError.incompleteInventory }
                    if list.snapshots.count > keepMostRecent {
                        _ = try IncrementalBackupStore.pruneSnapshots(in: storeDirectory, keepMostRecent: keepMostRecent)
                    }
                } catch {
                    return .createdWithNotice(result.delta, IncrementalBackupError.incompleteInventory.localizedDescription)
                }
            }
            return .created(result.delta)
        } catch is CancellationError {
            return .skippedDisabled
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func stillEnabled(forCloud cloud: Bool, preferences: UserPreferencesStore) -> Bool {
        preferences.bool(UserPreferenceKeys.incrementalBackupAutoEnabled, default: false)
            && preferences.string(UserPreferenceKeys.clientSession, trimWhitespace: false).isEmpty
            && cloud == preferences.bool(UserPreferenceKeys.incrementalBackupUseCloud, default: false)
            && (!cloud || preferences.bool(UserPreferenceKeys.incrementalCloudFullScopeAccepted, default: false))
    }

    func triggerIfNeeded(store: DataStore) async {
        await store.awaitInitialLoad()
        guard !Task.isCancelled, await store.canEditBusinessData, await CloudAutoBackupScheduler.privacyAllowsBackup else { return }
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        let prefs = UserPreferencesStore.shared
        guard prefs.bool(UserPreferenceKeys.incrementalBackupAutoEnabled, default: false) else { return }
        let hours = prefs.int(UserPreferenceKeys.incrementalBackupAutoIntervalHours, default: IncrementalBackupIntervalOption.daily.rawValue)
        let lastRunAt = prefs.unixDate(for: UserPreferenceKeys.incrementalBackupLastAutoAt)
        let now = Date()
        guard Self.isDue(now: now, lastRunAt: lastRunAt, intervalHours: hours),
              !Self.isCoolingDown(now: now, preferences: prefs) else { return }

        let preferCloud = prefs.bool(UserPreferenceKeys.incrementalBackupUseCloud, default: false)
        if preferCloud, !(await canStartCloudSnapshot()) { return }
        do {
            let outcome = try await store.withBackupExport {
                guard CloudAutoBackupScheduler.privacyAllowsBackup,
                      store.hasAnyBusinessData,
                      Self.stillEnabled(forCloud: preferCloud, preferences: prefs)
                else { return IncrementalAutoBackupOutcome.skippedDisabled }
                let request = try IncrementalAutoBackupRequest(
                    cloud: preferCloud, preferences: prefs, lock: CloudAutoBackupScheduler.lockCoordinator
                )
                let snapshot = store.makeSnapshot(includePhotoFiles: false)
                return try await Self.performScheduledWrite(snapshot: snapshot, request: request, now: now,
                                                            lastRunAt: lastRunAt, hours: hours)
            }
            guard !Task.isCancelled, preferCloud == prefs.bool(UserPreferenceKeys.incrementalBackupUseCloud, default: false) else { return }
            Self.record(outcome, at: Date(), preferences: prefs)
        } catch is CancellationError {
            // Revocation must not advance the schedule or trigger failure backoff.
            return
        } catch {
            guard !Task.isCancelled, preferCloud == prefs.bool(UserPreferenceKeys.incrementalBackupUseCloud, default: false) else { return }
            Self.record(.failed(error.localizedDescription), at: Date(), preferences: prefs)
        }
    }

    private static func performScheduledWrite(
        snapshot: BackupSnapshot, request: IncrementalAutoBackupRequest, now: Date, lastRunAt: Date?, hours: Int
    ) async throws -> IncrementalAutoBackupOutcome {
        try await SerialFileIO.incremental.run {
            try request.checkWrite()
            let directory = try request.cloud ? IncrementalBackupStore.cloudStoreDirectory() : IncrementalBackupStore.localStoreDirectory()
            try request.checkWrite()
            return executeIfDue(
                snapshot: snapshot, storeDirectory: directory, now: now, lastRunAt: lastRunAt,
                intervalHours: hours, isCloudStore: request.cloud, cloudBudgetGB: request.budget,
                checkWrite: { try request.checkWrite() }
            )
        }
    }

    private func canStartCloudSnapshot() async -> Bool {
        let prefs = UserPreferencesStore.shared
        guard prefs.bool(UserPreferenceKeys.incrementalCloudFullScopeAccepted, default: false) else {
            prefs.set(AppLocalization.string("请先确认云端增量备份范围，自动上传已暂停。"), for: UserPreferenceKeys.incrementalBackupLastNotice)
            return false
        }
        let requiresWiFi = CloudBackupSettingsStore.loadAutoBackupRequiresWiFi()
        if case .skip(let message) = await CloudBackupExecutionGate.evaluateEnvironment(requiresWiFi: requiresWiFi) {
            if let message { prefs.set(message, for: UserPreferenceKeys.incrementalBackupLastNotice) }
            return false
        }
        return true
    }

    static func isCoolingDown(now: Date, preferences prefs: UserPreferencesStore) -> Bool {
        guard let failure = prefs.unixDate(for: UserPreferenceKeys.incrementalLastFailure) else { return false }
        let count = prefs.int(UserPreferenceKeys.incrementalFailureCount, default: 0)
        let elapsed = now.timeIntervalSince(failure)
        // A wall-clock correction must not suppress retries indefinitely.
        let minutes = [0, 15, 30, 60, 120, 240, 360][min(6, max(0, count))]
        return elapsed >= 0 && elapsed < Double(minutes * 60)
    }

    static func resetFailures(_ prefs: UserPreferencesStore = .shared) {
        prefs.removeObject(for: UserPreferenceKeys.incrementalLastFailure)
        prefs.removeObject(for: UserPreferenceKeys.incrementalFailureCount)
    }

    static func record(_ outcome: IncrementalAutoBackupOutcome, at now: Date, preferences prefs: UserPreferencesStore) {
        switch outcome {
        case .created, .skippedUnchanged:
            resetFailures(prefs)
            prefs.setUnixDate(now, for: UserPreferenceKeys.incrementalBackupLastAutoAt)
            prefs.set("", for: UserPreferenceKeys.incrementalBackupLastNotice)
        case .createdWithNotice(_, let notice):
            resetFailures(prefs)
            prefs.setUnixDate(now, for: UserPreferenceKeys.incrementalBackupLastAutoAt)
            prefs.set(notice, for: UserPreferenceKeys.incrementalBackupLastNotice)
        case .failed(let message):
            let count = prefs.int(UserPreferenceKeys.incrementalFailureCount, default: 0)
            prefs.set(min(5, max(0, count)) + 1, for: UserPreferenceKeys.incrementalFailureCount)
            prefs.setUnixDate(now, for: UserPreferenceKeys.incrementalLastFailure)
            prefs.set(message, for: UserPreferenceKeys.incrementalBackupLastNotice)
        default:
            break
        }
    }
}

/// Logical bytes referenced by visible snapshots. This is a write budget,
/// never a claim about account quota or authority to delete a shared blob.
struct IncrementalCloudUsage {
    static let choicesGB = [1, 2, 5, 10, 20, 50, 200, 2000]
    static let defaultGB = 2
    static func limitBytes(_ gb: Int) -> Int64 {
        Int64(choicesGB.contains(gb) ? gb : defaultGB) * 1_000_000_000
    }

    private var sizes: [String: Int64] = [:]
    private(set) var bytes: Int64 = 0
    private let limit: Int64

    init(list: IncrementalSnapshotList, limit: Int64 = .max) throws {
        guard !list.incomplete else { throw IncrementalBackupError.cloudInventoryUnavailable }
        self.limit = limit
        try charge(list.manifestBytes)
        for item in list.snapshots {
            try add(item)
        }
    }

    func checkAdding(_ publication: IncrementalPublication) throws {
        var projected = self
        try projected.charge(Int64(publication.data.count))
        try projected.add(publication.manifest)
    }

    private mutating func add(_ manifest: IncrementalSnapshotManifest) throws {
        try Task.checkCancellation()
        try include(manifest.metadataSHA256, size: manifest.metadataByteSize)
        for ref in manifest.attachments {
            try include(ref.sha256, size: ref.byteSize)
        }
    }

    private mutating func include(_ digest: String, size: Int64) throws {
        if let prior = sizes[digest] {
            guard prior == size else { throw IncrementalBackupError.cloudInventoryUnavailable }
            return
        }
        try charge(size)
        sizes[digest] = size
    }

    private mutating func charge(_ size: Int64) throws {
        guard size >= 0, limit >= bytes, size <= limit - bytes else { throw IncrementalBackupError.cloudBudgetReached }
        bytes += size
    }
}

/// Encode the exact manifest before writing any new blobs, so even a large
/// attachment index is accounted for before the first cloud write.
struct IncrementalPublication {
    let manifest: IncrementalSnapshotManifest
    let data: Data

    init(
        snapshot: BackupSnapshot, contentSHA256: String, previousID: UUID?,
        metadataDigest: String, metadataBytes: Int64, references: [IncrementalBlobReference]
    ) throws {
        let now = Date()
        manifest = IncrementalSnapshotManifest(
            formatVersion: IncrementalSnapshotManifest.currentFormatVersion,
            snapshotID: UUID(), createdAt: now, baseSnapshotID: previousID,
            backupSchemaVersion: snapshot.schemaVersion, metadataSHA256: metadataDigest,
            metadataByteSize: metadataBytes, projectCount: snapshot.projects.count,
            recordCount: IncrementalBackupStore.totalRecordCount(in: snapshot),
            attachments: references, missingFiles: [], contentSHA256: contentSHA256,
            createdAtSeconds: now.timeIntervalSince1970
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        data = try encoder.encode(manifest)
        try BackupArchiveService.validateMetadataBudget(data)
    }

    func publish(in directory: URL, delta: IncrementalBackupDelta, checkWrite: () throws -> Void) throws -> IncrementalBackupResult {
        let url = directory.appendingPathComponent(IncrementalBackupStore.manifestFileName(for: manifest))
        try Task.checkCancellation()
        try IncrementalBackupStore.coordinatedWrite(at: url, options: .forReplacing) { coordinatedURL in
            try Task.checkCancellation()
            try checkWrite()
            try BackupArchiveSecurity.writeProtectedAtomically(data, to: coordinatedURL)
        }
        return IncrementalBackupResult(manifest: manifest, delta: delta, manifestURL: url)
    }
}
