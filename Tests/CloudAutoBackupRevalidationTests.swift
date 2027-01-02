import Foundation
import Testing
@testable import sitekeeper

@MainActor
@Suite(.serialized, SharedSandbox())
struct CloudAutoBackupRevalidationTests {
    private func withPreferences(_ body: (UserPreferencesStore) throws -> Void) throws {
        let suite = "automatic-cloud-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        preferences.set(CloudBackupAutoInterval.daily.rawValue, for: UserPreferenceKeys.cloudBackupAutoInterval)
        try body(preferences)
    }

    @Test func changingSelectionsWithinPartialScopeInvalidatesPreparedArchive() throws {
        try withPreferences { preferences in
            preferences.set(false, for: UserPreferenceKeys.cloudBackupIncludeBusinessRecords)
            let request = CloudAutoBackupRequest(preferences: preferences)
            #expect(request.options.archiveScope == .partial)
            try request.checkCurrent()
            preferences.set(false, for: UserPreferenceKeys.cloudBackupIncludeAttachments)
            let fresh = CloudAutoBackupRequest(preferences: preferences)
            #expect(fresh.options.archiveScope == .partial)
            #expect(throws: CancellationError.self) { try request.checkCurrent() }
            try fresh.checkCurrent()
            preferences.set(CloudBackupAutoInterval.weekly.rawValue, for: UserPreferenceKeys.cloudBackupAutoInterval)
            #expect(throws: CancellationError.self) { try fresh.checkCurrent() }
        }
    }

    @Test func networkPreferenceAndCurrentPathAreCheckedAgainBeforeCommit() throws {
        try withPreferences { preferences in
            let unrestricted = CloudAutoBackupRequest(preferences: preferences)
            try unrestricted.checkBeforeCommit(usingWiFi: false)
            preferences.set(true, for: UserPreferenceKeys.cloudBackupAutoRequiresWiFi)
            #expect(throws: CancellationError.self) { try unrestricted.checkBeforeCommit(usingWiFi: true) }
            let restricted = CloudAutoBackupRequest(preferences: preferences)
            try restricted.checkBeforeCommit(usingWiFi: true)
            #expect(throws: CancellationError.self) { try restricted.checkBeforeCommit(usingWiFi: false) }
            #expect(!preferences.string(UserPreferenceKeys.cloudBackupAutoLastStatus).isEmpty)
        }
    }

    @Test func clientPresentationAndPrivacyCoverRevokePendingWrite() throws {
        try withPreferences { preferences in
            let request = CloudAutoBackupRequest(preferences: preferences)
            preferences.set("client", for: UserPreferenceKeys.clientSession)
            #expect(throws: CancellationError.self) { try request.checkCurrent() }
            preferences.removeObject(for: UserPreferenceKeys.clientSession)
            preferences.set(true, for: UserPreferenceKeys.appLockBiometricEnabled)
            #expect(throws: CancellationError.self) { try request.checkCurrent() }

            let lock = AppLockCoordinator(isEnabled: false, evaluator: TestLockEvaluator())
            lock.syncEnabled(true)
            let protected = CloudAutoBackupRequest(preferences: preferences)
            try protected.authorizeUpload(lock: lock)
            try protected.checkBeforeCommit()
            lock.handleWillResignActive()
            #expect(throws: CancellationError.self) { try protected.checkBeforeCommit() }
        }
    }

    @Test func revocationWhileResolvingDirectoryPublishesNeitherArchiveNorSidecar() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let source = directory.appendingPathComponent("source.zip")
        var zip = SimpleZipArchiveBuilder()
        zip.addFile(path: BackupArchiveService.manifestPath, data: try BackupImportExportTestSupport.manifestData())
        zip.addFile(path: BackupArchiveService.metadataPath, data: try BackupArchiveValidationTestSupport.makeValidBackupMetadataData())
        let bytes = zip.build()
        try bytes.write(to: source)
        let origin = UUID()

        try withPreferences { preferences in
            let request = CloudAutoBackupRequest(preferences: preferences)
            try request.authorizeUpload(lock: nil)
            #expect(throws: CancellationError.self) {
                _ = try CloudBackupService.saveArchiveToCloud(archiveFileURL: source, automaticRequest: request, origin: origin) {
                    preferences.set(CloudBackupAutoInterval.disabled.rawValue, for: UserPreferenceKeys.cloudBackupAutoInterval)
                    return destination
                }
            }
            #expect(CloudBackupSettingsStore.loadAutoInterval(preferences: preferences) == .disabled)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
            #expect(try Data(contentsOf: source) == bytes)

            // Manual backups still work with the automatic switch turned off.
            let manual = try CloudBackupService.saveArchiveToCloud(archiveFileURL: source, origin: origin) { destination }
            #expect(try Data(contentsOf: manual.fileURL) == bytes)
            let digest = try String(contentsOf: CloudBackupService.integritySidecarURL(for: manual.fileURL), encoding: .utf8)
            let expectedDigest = try BackupArchiveSecurity.sha256Hex(of: source)
            #expect(digest.trimmingCharacters(in: .whitespacesAndNewlines) == expectedDigest)
        }
    }
}

private struct TestLockEvaluator: AppLockAuthEvaluating {
    func canEvaluateDeviceOwnerAuthentication() -> Bool { true }
    func evaluateDeviceOwnerAuthentication(localizedReason: String) async -> AppLockEvaluationOutcome { .succeeded }
}

extension CloudAutoBackupRevalidationTests {
    @Test func clientPresentationRevokesIncrementalWritesForBothDestinations() throws {
        try withPreferences { preferences in
            preferences.set(true, for: UserPreferenceKeys.incrementalBackupAutoEnabled)
            preferences.set(true, for: UserPreferenceKeys.incrementalCloudFullScopeAccepted)
            for cloud in [false, true] {
                preferences.set(cloud, for: UserPreferenceKeys.incrementalBackupUseCloud)
                #expect(IncrementalAutoBackupScheduler.stillEnabled(forCloud: cloud, preferences: preferences))
                preferences.set("show", for: UserPreferenceKeys.clientSession)
                #expect(!IncrementalAutoBackupScheduler.stillEnabled(forCloud: cloud, preferences: preferences))
                preferences.removeObject(for: UserPreferenceKeys.clientSession)
            }
        }
    }
}

extension CloudAutoBackupRevalidationTests {
    private func enableIncremental(_ preferences: UserPreferencesStore, cloud: Bool) {
        preferences.set(true, for: UserPreferenceKeys.incrementalBackupAutoEnabled)
        preferences.set(cloud, for: UserPreferenceKeys.incrementalBackupUseCloud)
        preferences.set(cloud, for: UserPreferenceKeys.incrementalCloudFullScopeAccepted)
    }

    @Test func clientSessionBetweenWritesRevokesBothRequestsEvenAfterExit() throws {
        let suite = "presentation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = UserPreferencesStore(defaults: defaults)
        enableIncremental(prefs, cloud: true)
        prefs.set(CloudBackupAutoInterval.daily.rawValue, for: UserPreferenceKeys.cloudBackupAutoInterval)
        let zip = CloudAutoBackupRequest(preferences: prefs)
        try zip.authorizeUpload(lock: nil)
        let pending = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
        prefs.set("draft", for: UserPreferenceKeys.quickNoteDraftContent)
        try zip.checkBeforeCommit()
        try pending.checkWrite()

        // Simulate @AppStorage, which writes outside UserPreferencesStore.
        for value in ["presentation", ""] {
            defaults.set(value, forKey: UserPreferenceKeys.clientSession)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
            #expect(throws: CancellationError.self) { try pending.checkWrite() }
            #expect(throws: CancellationError.self) { try zip.checkBeforeCommit() }
        }
        try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil).checkWrite()
    }

    @Test func lockedAndNewlyCoveredSessionsCannotPublishIncrementalData() throws {
        try withPreferences { prefs in
            enableIncremental(prefs, cloud: false)
            let unprotected = try IncrementalAutoBackupRequest(cloud: false, preferences: prefs, lock: nil)
            prefs.set(true, for: UserPreferenceKeys.appLockBiometricEnabled)
            #expect(throws: CancellationError.self) { try unprotected.checkWrite() }
            #expect(throws: CancellationError.self) {
                try IncrementalAutoBackupRequest(cloud: false, preferences: prefs, lock: nil)
            }
            let lock = AppLockCoordinator(isEnabled: false, evaluator: TestLockEvaluator())
            lock.syncEnabled(true)
            let local = try IncrementalAutoBackupRequest(cloud: false, preferences: prefs, lock: lock)
            try local.checkWrite()
            lock.handleWillResignActive()
            #expect(throws: CancellationError.self) { try local.checkWrite() }
            #expect(throws: CancellationError.self) {
                try IncrementalAutoBackupRequest(cloud: false, preferences: prefs, lock: lock)
            }
        }
    }

    @Test func incrementalNetworkChangesAffectOnlyAutomaticCloudWrites() throws {
        try withPreferences { prefs in
            enableIncremental(prefs, cloud: true)
            let unrestricted = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            try unrestricted.checkWrite(usingWiFi: false)
            prefs.set(true, for: UserPreferenceKeys.cloudBackupAutoRequiresWiFi)
            #expect(throws: CancellationError.self) { try unrestricted.checkWrite(usingWiFi: true) }
            let restricted = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            try restricted.checkWrite(usingWiFi: true)
            #expect(throws: CancellationError.self) { try restricted.checkWrite(usingWiFi: false) }
            #expect(!prefs.string(UserPreferenceKeys.incrementalBackupLastNotice).isEmpty)
            let budgeted = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            prefs.set(5, for: UserPreferenceKeys.incrementalCloudBudgetGB)
            #expect(throws: CancellationError.self) { try budgeted.checkWrite(usingWiFi: true) }
            enableIncremental(prefs, cloud: false)
            try IncrementalAutoBackupRequest(cloud: false, preferences: prefs, lock: nil).checkWrite(usingWiFi: false)
        }
    }

    @Test func networkLossAfterCopyLeavesNeitherAttachmentNorTemporaryFile() throws {
        try withPreferences { prefs in
            enableIncremental(prefs, cloud: true)
            prefs.set(true, for: UserPreferenceKeys.cloudBackupAutoRequiresWiFi)
            let pending = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let source = root.appendingPathComponent("original.pdf")
            let bytes = Data("synthetic".utf8)
            try bytes.write(to: source)
            let digest = IncrementalBackupStore.sha256Hex(of: bytes)
            let target = IncrementalBackupStore.blobURL(for: digest, blobsRoot: root)
            var copied = false
            #expect(throws: CancellationError.self) {
                try IncrementalBackupStore.storeBlobFileIfNeeded(from: source, digest: digest, blobsRoot: root) {
                    let files = try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
                    copied = files.contains { $0.hasSuffix(".tmp") }
                    try pending.checkWrite(usingWiFi: !copied)
                }
            }
            #expect(copied)
            #expect(try Data(contentsOf: source) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path).isEmpty)
        }
    }
}

extension CloudAutoBackupRevalidationTests {
    private func snapshot(named name: String) -> BackupSnapshot {
        BackupSnapshot(
            materialItems: [], quoteItems: [], laborRecords: [], projects: [Project(name: name, location: "")],
            dailyLogs: [], historyRecords: [], projectDrawings: [], templates: []
        )
    }

    @Test func presentationBeforeManifestPreservesHistoryAndAllowsFreshRetry() throws {
        try withPreferences { prefs in
            enableIncremental(prefs, cloud: true)
            let pending = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let old = try IncrementalBackupStore.createSnapshot(from: snapshot(named: "已有工程"), in: directory)
            let saved = try Data(contentsOf: old.manifestURL)
            let new = snapshot(named: "新工程")
            let bytes = try BackupArchiveService.encodeMetadata(new.withoutEmbeddedFiles())
            let metadata = IncrementalBackupStore.blobURL(
                for: IncrementalBackupStore.sha256Hex(of: bytes), blobsRoot: directory.appendingPathComponent("blobs")
            )
            var interrupted = false
            let outcome = IncrementalAutoBackupScheduler.executeIfDue(
                snapshot: new, storeDirectory: directory, lastRunAt: nil, intervalHours: 24, isCloudStore: true,
                checkWrite: {
                    if FileManager.default.fileExists(atPath: metadata.path) {
                        interrupted = true
                        prefs.set("presenting", for: UserPreferenceKeys.clientSession)
                    }
                    try pending.checkWrite()
                }
            )
            #expect(interrupted)
            #expect(outcome == .skippedDisabled)
            IncrementalAutoBackupScheduler.record(outcome, at: Date(), preferences: prefs)
            #expect(prefs.unixDate(for: UserPreferenceKeys.incrementalBackupLastAutoAt) == nil)
            #expect(prefs.optionalInt(UserPreferenceKeys.incrementalFailureCount) == nil)
            #expect(try IncrementalBackupStore.listSnapshots(in: directory).map(\.id) == [old.manifest.id])
            #expect(try Data(contentsOf: old.manifestURL) == saved)
            prefs.removeObject(for: UserPreferenceKeys.clientSession)
            #expect(throws: CancellationError.self) { try pending.checkWrite() }
            let retry = try IncrementalAutoBackupRequest(cloud: true, preferences: prefs, lock: nil)
            let retried = try IncrementalBackupStore.writeSnapshot(
                from: new, in: directory, checkWrite: { try retry.checkWrite() }, attachmentResolver: nil, skipUnchanged: true
            )
            let result = try #require(retried)
            let zip = try IncrementalBackupStore.materializeFullArchive(snapshotID: result.manifest.id, in: directory)
            defer { try? FileManager.default.removeItem(at: zip) }
            #expect(try BackupArchiveService.decodeBackup(from: zip).projects.map(\.id) == new.projects.map(\.id))
        }
    }
}
