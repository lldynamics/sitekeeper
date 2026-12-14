import Foundation
import Testing
@testable import sitekeeper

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

    private func file(_ timestamp: Int, _ state: CloudBackupUploadState, scope: CloudBackupScope? = .complete) -> CloudBackupFile {
        let name = "backup-\(timestamp).zip"
        return CloudBackupFile(id: name, fileURL: URL(fileURLWithPath: "/tmp/\(name)"), fileName: name,
                               byteSize: 100, modifiedAt: Date(timeIntervalSince1970: Double(timestamp)), uploadState: state, scope: scope)
    }
}
