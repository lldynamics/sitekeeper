import Foundation
import Security
import Testing
@testable import sitekeeper

@Suite(.serialized, SharedSandbox())
struct CloudBackupUploadStateTests {
    @Test func successRequiresBothArchiveAndIntegrityFile() {
        let uploaded = CloudBackupUploadObservation(isUploaded: true)
        #expect(CloudBackupUploadState.evaluate(archive: uploaded, digest: uploaded) == .uploaded)
        #expect(CloudBackupUploadState.evaluate(archive: uploaded, digest: .init(isUploaded: false)) == .pending)
        #expect(CloudBackupUploadState.evaluate(archive: .init(isUploaded: nil), digest: uploaded) == .pending)
        #expect(CloudBackupUploadState.evaluate(archive: .init(isUploaded: false), digest: uploaded) == .pending)
    }

    @Test func uploadFailureTakesPrecedenceOverStaleUploadedFlag() {
        #expect(CloudBackupUploadState.evaluate(
            archive: .init(isUploaded: true),
            digest: .init(isUploaded: true, errorMessage: "Quota exceeded")
        ) == .failed("Quota exceeded"))
    }

    @Test func pendingNewBackupCannotEvictConfirmedOlderBackups() {
        let files = [file(5, .pending), file(4, .failed("offline")), file(3, .uploaded), file(2, .uploaded), file(1, .uploaded)]
        #expect(CloudBackupRetentionPolicy.removableBackups(files, keeping: 3).isEmpty)
        #expect(CloudBackupRetentionPolicy.latestConfirmedDate(files) == Date(timeIntervalSince1970: 3))
        #expect(CloudBackupRetentionPolicy.pendingUpload(in: files, fileName: "backup-5.zip") == files[0])
    }

    @Test func completedUploadEvictsOnlyOldestConfirmedFiles() {
        let files = [file(2, .uploaded), file(5, .uploaded), file(1, .uploaded), file(4, .pending), file(3, .uploaded)]
        #expect(CloudBackupRetentionPolicy.removableBackups(files, keeping: 3).map(\.fileName) == ["backup-1.zip"])
        #expect(CloudBackupRetentionPolicy.pendingUpload(in: files, fileName: "backup-5.zip") == nil)
        #expect(CloudBackupRetentionPolicy.removableBackups(files, keeping: 0).isEmpty)
    }

    @Test func sameSecondBackupsHaveUniqueNames() {
        let date = Date(timeIntervalSince1970: 100)
        #expect(CloudBackupService.makeBackupFileName(date: date) != CloudBackupService.makeBackupFileName(date: date))
    }

    @Test func retentionProtectsLatestConfirmedCompleteBackupOutsideRecentSlots() {
        let files = [
            file(8, .pending, scope: .complete), file(7, .uploaded, scope: .partial),
            file(6, .uploaded, scope: .partial), file(5, .uploaded, scope: .partial),
            file(4, .uploaded, scope: .partial), file(3, .uploaded),
            file(2, .uploaded), file(1, .uploaded, scope: nil)
        ]
        #expect(CloudBackupRetentionPolicy.removableBackups(files, keeping: 3).map(\.fileName)
            == ["backup-4.zip", "backup-2.zip", "backup-1.zip"])
    }

    @Test func legacyUploadsAreProtectedUntilACompleteBackupIsConfirmed() {
        let files = [
            file(6, .failed("offline"), scope: .complete), file(5, .pending, scope: .complete),
            file(4, .uploaded, scope: .partial), file(3, .uploaded, scope: .partial),
            file(2, .uploaded, scope: nil), file(1, .uploaded, scope: nil)
        ]
        #expect(CloudBackupRetentionPolicy.removableBackups(files, keeping: 1).map(\.fileName) == ["backup-3.zip"])
        let withConfirmed = files + [file(7, .uploaded, scope: .complete)]
        #expect(CloudBackupRetentionPolicy.removableBackups(withConfirmed, keeping: 1).map(\.fileName)
            == ["backup-4.zip", "backup-3.zip", "backup-2.zip", "backup-1.zip"])
    }

    @Test func generatedFileNamesDistinguishScopeWithoutReadingTheArchive() {
        let date = Date(timeIntervalSince1970: 100)
        for scope in [CloudBackupScope.complete, .partial] {
            let name = CloudBackupService.makeBackupFileName(date: date, scope: scope)
            #expect(CloudBackupService.scope(forBackupFileName: name) == scope)
            #expect(CloudBackupService.scope(forBackupFileName: ".\(name).icloud") == scope)
        }
        #expect(CloudBackupService.scope(forBackupFileName: CloudBackupService.makeBackupFileName(date: date)) == nil)
        #expect(CloudBackupService.scope(forBackupFileName: "renamed-complete.zip") == nil)
    }

    @MainActor @Test func listBackupsSurfacesICloudPlaceholdersAndRequiresSidecarDownload() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-placeholder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let archiveName = CloudBackupService.makeBackupFileName(date: Date(timeIntervalSince1970: 200), scope: .complete)
        let placeholderArchive = dir.appendingPathComponent(".\(archiveName).icloud")
        let placeholderSidecar = dir.appendingPathComponent(".\(archiveName).sha256.icloud")
        try Data("placeholder".utf8).write(to: placeholderArchive)
        try Data("digest".utf8).write(to: placeholderSidecar)

        let listed = try CloudBackupService.listBackups(in: dir)
        #expect(listed.count == 1)
        let first = try #require(listed.first)
        #expect(first.fileName == archiveName)
        #expect(first.fileURL == dir.appendingPathComponent(archiveName))
        #expect(first.scope == .complete)
        #expect(first.uploadState == .uploaded)
        #expect(!first.hasConfirmedUpload)
        #expect(first.uploadStatusMessage == AppLocalization.string("cloud.upload.unverified"))
        #expect(!CloudBackupService.pairStillUploaded(
            archiveURL: first.fileURL, sidecarURL: CloudBackupService.integritySidecarURL(for: first.fileURL)
        ))
        #expect(CloudBackupRetentionPolicy.latestConfirmedDate(listed) == nil)
        #expect(CloudBackupRetentionPolicy.pendingUpload(in: listed, fileName: archiveName) == first)
        #expect(CloudBackupRetentionPolicy.automaticBackupBlockReason(in: listed, pendingFileName: archiveName)
            == CloudBackupRetentionPolicy.unconfirmedStatusMessage)
        #expect(first.isPlaceholder)
        #expect(first.byteSize == 0)
        #expect(first.formattedSize == AppLocalization.string("云端未下载"))
        #expect(StorageCleanupScanner.scanBackupEntries(cloudBackups: listed).isEmpty)

        #expect(throws: CloudBackupError.cloudFileNotDownloaded) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(first)
        }

        // Materialize archive while keeping sidecar as .icloud placeholder: must still require sidecar download.
        try Data("zip-bytes".utf8).write(to: first.fileURL)
        #expect(throws: CloudBackupError.cloudFileNotDownloaded) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(first)
        }
    }

    @MainActor @Test func materializedBackupCopyChecksActualBytesAndIntegrity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = CloudBackupService.makeBackupFileName(date: Date(timeIntervalSince1970: 200), scope: .complete)
        let source = directory.appendingPathComponent(name)
        var zip = SimpleZipArchiveBuilder()
        zip.addFile(path: BackupArchiveService.manifestPath, data: try BackupImportExportTestSupport.manifestData())
        zip.addFile(path: BackupArchiveService.metadataPath, data: try BackupArchiveValidationTestSupport.makeValidBackupMetadataData())
        let bytes = zip.build()
        try bytes.write(to: source)
        let sidecar = source.appendingPathExtension("sha256")
        try BackupArchiveSecurity.sha256Hex(of: source).write(to: sidecar, atomically: true, encoding: .utf8)
        let file = CloudBackupFile(id: name, fileURL: source, fileName: name, byteSize: 0,
                                   modifiedAt: Date(), uploadState: .uploaded, scope: .complete)

        #expect(throws: CocoaError(.fileWriteOutOfSpace)) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(file, maximumSourceBytes: bytes.count - 1)
        }
        let copy = try CloudBackupService.copyBackupToTemporaryFile(file, maximumSourceBytes: bytes.count)
        defer { try? FileManager.default.removeItem(at: copy) }
        #expect(try Data(contentsOf: copy) == bytes)

        let temporary = directory.appendingPathComponent("temporary", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        #expect(throws: CancellationError.self) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(file, temporaryDirectory: temporary) {
                throw CancellationError()
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)

        // Normal sidecars may include a trailing newline, within the small byte budget.
        let digest = try BackupArchiveSecurity.sha256Hex(of: source)
        try (digest + String(repeating: "\n", count: 256)).write(to: sidecar, atomically: true, encoding: .utf8)
        #expect(throws: CloudBackupError.invalidBackupFile) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(file, temporaryDirectory: temporary)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)

        try String(repeating: "0", count: 64).write(to: sidecar, atomically: true, encoding: .utf8)
        #expect(throws: CloudBackupError.invalidBackupFile) {
            _ = try CloudBackupService.copyBackupToTemporaryFile(file, maximumSourceBytes: bytes.count)
        }
    }

    @Test func missingOrUnreadablePendingFileDoesNotPermitRepeatedAutomaticArchives() {
        #expect(CloudBackupRetentionPolicy.automaticBackupBlockReason(in: [], pendingFileName: "backup-5.zip") != nil)
        #expect(CloudBackupRetentionPolicy.automaticBackupBlockReason(in: [file(5, .failed("offline"))], pendingFileName: "backup-5.zip") != nil)
        #expect(CloudBackupRetentionPolicy.automaticBackupBlockReason(in: [file(5, .uploaded)], pendingFileName: "backup-5.zip") == nil)
        #expect(CloudBackupRetentionPolicy.automaticBackupBlockReason(in: [], pendingFileName: "") == nil)
    }

    @Test func cloudBackupCoordinatorRejectsOverlappingConcurrentBackups() async throws {
        let coordinator = CloudBackupCoordinator()
        let first = Task {
            try await coordinator.performExclusive {
                try await Task.sleep(for: .milliseconds(150))
                return "first"
            }
        }
        try await Task.sleep(for: .milliseconds(30))
        await #expect(throws: CloudBackupPreparationError.backupAlreadyInProgress) {
            _ = try await coordinator.performExclusive { "second" }
        }
        #expect(try await first.value == "first")
        #expect(try await coordinator.performExclusive { "after" } == "after")
    }

    private func file(_ timestamp: Int, _ state: CloudBackupUploadState, scope: CloudBackupScope? = .complete) -> CloudBackupFile {
        let name = "backup-\(timestamp).zip"
        return CloudBackupFile(id: name, fileURL: URL(fileURLWithPath: "/tmp/\(name)"), fileName: name,
                               byteSize: 100, modifiedAt: Date(timeIntervalSince1970: Double(timestamp)), uploadState: state, scope: scope)
    }

    @Test func independentLibrariesNeverConsumeAnotherDevicesRetentionOrSchedule() {
        let mine = UUID()
        let theirs = UUID()
        func backup(_ id: UUID, _ time: Int) -> CloudBackupFile {
            let name = CloudBackupService.makeBackupFileName(scope: .complete, origin: id, counts: [1, 2, 3])
            return CloudBackupFile(id: name, fileURL: URL(fileURLWithPath: "/tmp/" + name), fileName: name,
                                   byteSize: 1, modifiedAt: Date(timeIntervalSince1970: Double(time)),
                                   uploadState: .uploaded, scope: .complete)
        }
        let local = backup(mine, 1)
        let files = [backup(theirs, 4), backup(theirs, 3), backup(theirs, 2), local, file(5, .uploaded)]
        let owned = CloudBackupService.localBackups(files, origin: mine)
        #expect(owned == [local])
        #expect(CloudBackupRetentionPolicy.latestConfirmedDate(owned) == local.modifiedAt)
        #expect(CloudBackupRetentionPolicy.removableBackups(owned, keeping: 3).isEmpty)
        #expect(CloudBackupService.originMetadata("." + local.fileName + ".icloud").suffix(3) == ["1", "2", "3"])
    }
}

extension CloudBackupUploadStateTests {
    @Test func newDeviceStartsWithItsOwnIdentityAndReusesThePersistedWinner() throws {
        var stored: Data?
        var insertions = 0
        func resolve() -> UUID? {
            CloudBackupDeviceIdentity.resolve(read: {
                (stored == nil ? errSecItemNotFound : errSecSuccess, stored)
            }, insert: { bytes in
                insertions += 1
                stored = bytes
                return errSecSuccess
            })
        }
        let first = try #require(resolve())
        #expect(resolve() == first)
        #expect(insertions == 1)
        stored = nil
        let second = try #require(resolve())
        #expect(second != first)
        #expect(insertions == 2)

        var attempts = 0
        let winner = CloudBackupDeviceIdentity.resolve(read: {
            attempts += 1
            return attempts == 1 ? (errSecItemNotFound, nil) : (errSecSuccess, stored)
        }, insert: { _ in errSecDuplicateItem })
        #expect(winner == second)
        #expect(attempts == 2)
    }

    @Test func unreadableKeychainNeverReplacesAnExistingIdentity() {
        var insertions = 0
        func insert(_ bytes: Data) -> OSStatus {
            insertions += 1
            return errSecInteractionNotAllowed
        }
        let locked = CloudBackupDeviceIdentity.resolve(read: { (errSecInteractionNotAllowed, nil) }, insert: insert)
        let malformed = CloudBackupDeviceIdentity.resolve(read: { (errSecSuccess, Data("bad".utf8)) }, insert: insert)
        #expect(locked == nil)
        #expect(malformed == nil)
        #expect(insertions == 0)
        let unavailable = CloudBackupDeviceIdentity.resolve(read: { (errSecItemNotFound, nil) }, insert: insert)
        #expect(unavailable == nil)
        #expect(insertions == 1)
    }

    private func archive(origin: UUID, timestamp: Int) -> CloudBackupFile {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let name = CloudBackupService.makeBackupFileName(date: date, scope: .complete, origin: origin)
        return CloudBackupFile(
            id: name, fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(name),
            fileName: name, byteSize: 10, modifiedAt: date, uploadState: .uploaded, scope: .complete
        )
    }

    @Test func migratedPreferencesAndMissingDeviceIdentityCannotAuthorizeDeletion() throws {
        let suite = "cloud-origin-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        let old = UUID()
        let current = UUID()
        let legacy = archive(origin: old, timestamp: 1)
        let owned = archive(origin: current, timestamp: 2)
        let latest = archive(origin: current, timestamp: 3)
        preferences.set(old.uuidString, for: UserPreferenceKeys.backupLibraryID)
        preferences.set(legacy.fileName, for: UserPreferenceKeys.cloudBackupPendingFileName)
        preferences.setUnixDate(legacy.modifiedAt, for: UserPreferenceKeys.cloudCompleteBackupAt)
        var files = [latest, owned, legacy]
        var removed: [String] = []
        func refresh(_ origin: UUID?) throws -> [CloudBackupFile] {
            try CloudBackupService.refreshUploadStatusAndPrune(
                keepMostRecent: 1, origin: origin, preferences: preferences, list: { files }, prune: { file in
                    removed.append(file.id)
                    files.removeAll { $0.id == file.id }
                }
            )
        }
        let readOnly = try refresh(nil)
        #expect(readOnly == [latest, owned, legacy])
        #expect(removed.isEmpty)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == legacy.modifiedAt)
        let afterUpgrade = try refresh(current)
        #expect(afterUpgrade == [latest, legacy])
        #expect(removed == [owned.id])
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == latest.modifiedAt)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupPendingFileName) == legacy.fileName)
    }

    @Test func oldPendingNameDoesNotBlockFirstAutomaticBackupOnNewDevice() throws {
        let suite = "cloud-pending-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        let origin = UUID()
        let legacy = archive(origin: UUID(), timestamp: 1)
        preferences.set(legacy.fileName, for: UserPreferenceKeys.cloudBackupPendingFileName)
        preferences.setUnixDate(legacy.modifiedAt, for: UserPreferenceKeys.cloudCompleteBackupAt)
        let files = try CloudBackupService.refreshUploadStatusAndPrune(
            keepMostRecent: 1, origin: origin, preferences: preferences, list: { [legacy] },
            prune: { _ in Issue.record("A migrated backup must never be pruned") }
        )
        func blockReason() -> String? {
            CloudBackupRetentionPolicy.automaticBackupBlockReason(
                in: CloudBackupService.localBackups(files, origin: origin),
                pendingFileName: CloudBackupService.pendingFileNameForSchedule(origin: origin, preferences: preferences)
            )
        }
        #expect(blockReason() == nil)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupPendingFileName) == legacy.fileName)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupAutoLastStatus).isEmpty)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == nil)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudBackupLastSuccessAt) == nil)
        let missing = archive(origin: origin, timestamp: 2).fileName
        for name in [missing, CloudBackupService.makeBackupFileName(scope: .complete), "unrecognized.zip"] {
            preferences.set(name, for: UserPreferenceKeys.cloudBackupPendingFileName)
            #expect(blockReason() == CloudBackupRetentionPolicy.unconfirmedStatusMessage)
        }
    }

    @Test func inferredUploadCannotClearPendingOrEvictLastKnownCompleteBackup() throws {
        let suite = "cloud-evidence-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        let origin = UUID()
        let old = archive(origin: origin, timestamp: 1)
        var pending = archive(origin: origin, timestamp: 2)
        pending.uploadWasInferred = true
        preferences.set(pending.fileName, for: UserPreferenceKeys.cloudBackupPendingFileName)
        let files = try CloudBackupService.refreshUploadStatusAndPrune(
            keepMostRecent: 1, origin: origin, preferences: preferences, list: { [pending, old] },
            prune: { _ in Issue.record("Placeholder status must not authorize a deletion") }
        )
        #expect(files == [pending, old])
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == old.modifiedAt)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudBackupLastSuccessAt) == old.modifiedAt)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupPendingFileName) == pending.fileName)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupAutoLastStatus) == CloudBackupRetentionPolicy.unconfirmedStatusMessage)
        let newer = archive(origin: origin, timestamp: 3)
        #expect(CloudBackupRetentionPolicy.removableBackups([newer, pending, old], keeping: 1) == [old])
    }
}
