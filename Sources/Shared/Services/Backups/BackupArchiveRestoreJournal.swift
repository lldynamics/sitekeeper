import Foundation
import Darwin
import os

/// Write-ahead recovery record. On-disk entries contain only a fixed storage family and
/// leaf names; a journal can never supply an absolute destination or metadata path.
final class BackupArchiveRestoreJournal {

    let root: URL
    private let storeURL: URL
    private var record: Record

    private init(root: URL, storeURL: URL, record: Record) {
        self.root = root
        self.storeURL = storeURL
        self.record = record
    }

    static func transactionsRoot(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appendingPathComponent(".backup-restore-transactions", isDirectory: true)
    }

    static func encodeMetadata(_ snapshot: BackupSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    static func begin(
        stageRoot: URL,
        storeURL: URL,
        metadataAfter: Data?,
        policy: BackupEmbeddedFileRestorePolicy,
        originalMetadataPreservations: Int = 0,
        availableSpace: (URL) throws -> Int = FileOps.availableImportBytes(in:),
        fault: FaultInjector? = nil
    ) throws -> BackupArchiveRestoreJournal {
        // Attachment-only helper sessions may be alive concurrently. Only the serialized
        // metadata import owns startup recovery of its store's transaction directory.
        if metadataAfter != nil { try recoverPending(storeURL: storeURL) }
        let manager = FileManager.default
        let parent = transactionsRoot(for: storeURL)
        try validateLocation(parent)
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let root = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        BackupArchiveSecurity.applyDataProtection(to: root)
        var prepared = false
        defer { if !prepared { try? manager.removeItem(at: root) } }
        let originalExists = manager.fileExists(atPath: storeURL.path)
        var space = try availableSpace(parent)
        var rollbackScratch = 0
        func reserve(_ bytes: Int) throws {
            // Include allocation rounding for collections of small or empty files.
            let overhead = 16 * 1024
            guard bytes >= 0, space >= overhead, bytes <= space - overhead else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            space -= bytes + overhead
        }
        if let metadataAfter {
            try validateLocation(storeURL)
            if originalExists {
                let originalBytes = try fileBytes(storeURL)
                try reserve(originalBytes)
                for _ in 0..<max(0, originalMetadataPreservations) { try reserve(originalBytes) }
                rollbackScratch = originalBytes
            }
            // Journal and the temporary file used to atomically persist the store.
            try reserve(metadataAfter.count)
            try reserve(metadataAfter.count)
        }
        let entries = try stagedEntries(
            at: stageRoot, policy: policy, reserve: reserve, rollbackScratch: &rollbackScratch
        )
        try reserve(rollbackScratch)
        try writeRollbackFiles(
            root: root, storeURL: storeURL, originalExists: originalExists, metadataAfter: metadataAfter, entries: entries
        )
        // Moving within the sandbox preserves streaming staging without duplicating a large archive.
        try manager.moveItem(at: stageRoot, to: root.appendingPathComponent("stage", isDirectory: true))
        let record = Record(version: 1, hasMetadata: metadataAfter != nil,
                            originalMetadataExisted: originalExists, phase: .prepared, entries: entries)
        let journal = BackupArchiveRestoreJournal(root: root, storeURL: storeURL, record: record)
        try fault?(.beforeJournal)
        try journal.writeRecord()
        prepared = true
        return journal
    }

    private static func writeRollbackFiles(
        root: URL, storeURL: URL, originalExists: Bool, metadataAfter: Data?, entries: [Entry]
    ) throws {
        let manager = FileManager.default
        if let metadataAfter {
            if originalExists {
                let before = root.appendingPathComponent("before.json")
                try manager.copyItem(at: storeURL, to: before)
                try synchronizeFile(before)
            }
            let after = root.appendingPathComponent("after.json")
            try metadataAfter.write(to: after, options: .atomic)
            try synchronizeFile(after)
        }
        let rollbackRoot = root.appendingPathComponent("rollback", isDirectory: true)
        try manager.createDirectory(at: rollbackRoot, withIntermediateDirectories: false)
        for (index, entry) in entries.enumerated() where entry.originalExisted {
            let target = entry.family.target(entry.destination)
            let rollback = rollbackRoot.appendingPathComponent("\(index).bak")
            try manager.copyItem(at: target, to: rollback)
            try synchronizeFile(rollback)
        }
    }

    private static func stagedEntries(
        at stageRoot: URL, policy: BackupEmbeddedFileRestorePolicy,
        reserve: (Int) throws -> Void, rollbackScratch: inout Int
    ) throws -> [Entry] {
        let manager = FileManager.default
        var entries: [Entry] = []
        for family in Family.allCases {
            let stage = stageRoot.appendingPathComponent(family.stageDirectory, isDirectory: true)
            let mapping = family.destinations(policy)
            var destinationsByKey: [String: String] = [:]
            var usedDestinations = Set<String>()
            for (source, destination) in mapping ?? [:] {
                let key = AttachmentStoragePath.comparisonKey(source)
                if let existing = destinationsByKey[key], existing != destination {
                    throw BackupArchiveError.restoreFailed(AppLocalization.string("备份中的附件名称存在冲突，已停止恢复。"))
                }
                destinationsByKey[key] = destination
            }
            for source in try manager.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
                let name = source.lastPathComponent
                guard let destination = mapping?[name]
                    ?? destinationsByKey[AttachmentStoragePath.comparisonKey(name)]
                    ?? (mapping == nil ? name : nil) else { continue }
                try validateLeaf(name)
                try validateLeaf(destination)
                guard usedDestinations.insert(AttachmentStoragePath.comparisonKey(destination)).inserted else {
                    throw BackupArchiveError.invalidBackup
                }
                try AttachmentStoragePath.validateFile(source)
                let target = family.target(destination)
                try AttachmentStoragePath.validateFile(target)
                let existed = manager.fileExists(atPath: target.path)
                if existed && !policy.overwritesExistingFiles { continue }
                try reserve(fileBytes(source))
                if existed {
                    let originalBytes = try fileBytes(target)
                    try reserve(originalBytes)
                    rollbackScratch = max(rollbackScratch, originalBytes)
                }
                entries.append(Entry(family: family, source: name, destination: destination, originalExisted: existed))
            }
            // Recheck the actual staged inventory. Preview alone cannot authorize a
            // replacement when an archive is changed or truncated before commit.
            if policy.overwritesExistingFiles, mapping != nil, usedDestinations.count != destinationsByKey.count {
                throw BackupArchiveError.invalidBackup
            }
        }
        return entries
    }
}

extension BackupArchiveRestoreJournal {
    @discardableResult
    func commitFiles(fault: FaultInjector? = nil) throws -> BackupEmbeddedRestoreCounts {
        invalidateMemoryThumbnails()
        defer { invalidateMemoryThumbnails() }
        try fault?(.prepared)
        for (index, entry) in record.entries.enumerated() {
            try fault?(.beforeReplace(index))
            let source = root.appendingPathComponent("stage").appendingPathComponent(entry.family.stageDirectory)
                .appendingPathComponent(entry.source)
            try Self.atomicCopy(source, to: entry.family.target(entry.destination), preserveSpace: true)
            try fault?(.afterReplace(index))
        }
        record.phase = .filesCommitted
        try writeRecord()
        try fault?(.filesCommitted)
        return BackupEmbeddedRestoreCounts(
            photoFileCount: record.entries.filter { $0.family == .photos }.count,
            drawingFileCount: record.entries.filter { $0.family == .drawings }.count,
            documentFileCount: record.entries.filter { $0.family == .documents }.count,
            quickNoteAttachmentFileCount: record.entries.filter { $0.family == .attachments }.count
        )
    }

    func rollback(fault: FaultInjector? = nil) throws {
        invalidateMemoryThumbnails()
        defer { invalidateMemoryThumbnails() }
        if record.phase == .finished {
            try finish()
            return
        }
        // Persist the decision before doing anything. A partially completed rollback must
        // never be mistaken for a completed import even when before == after metadata.
        record.phase = .rollingBack
        try writeRecord()
        for (index, entry) in record.entries.enumerated().reversed() {
            try fault?(.beforeRollback(index))
            let target = entry.family.target(entry.destination)
            try AttachmentStoragePath.validateFile(target)
            if entry.originalExisted {
                try Self.atomicCopy(root.appendingPathComponent("rollback/\(index).bak"), to: target)
            } else {
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                if entry.family == .photos {
                    let leaf = URL(fileURLWithPath: entry.destination).lastPathComponent
                    if let thumbnailURL = try? PhotoStorage.validatedThumbnailFileURL(for: leaf),
                       FileManager.default.fileExists(atPath: thumbnailURL.path) {
                        try? FileManager.default.removeItem(at: thumbnailURL)
                    }
                    PhotoCache.shared.invalidate(fileName: leaf)
                }
            }
        }
        if record.hasMetadata {
            if record.originalMetadataExisted {
                try Self.atomicCopy(root.appendingPathComponent("before.json"), to: storeURL)
            } else {
                try Self.validateLocation(storeURL)
                if FileManager.default.fileExists(atPath: storeURL.path) {
                    try FileManager.default.removeItem(at: storeURL)
                }
            }
        }
        try finish()
    }

    func finish(fault: FaultInjector? = nil) throws {
        try fault?(.beforeFinalize)
        let previousPhase = record.phase
        record.phase = .finished
        do {
            try writeRecord()
        } catch {
            record.phase = previousPhase
            throw error
        }
        refreshThumbnails()
        // Only terminal cleanup is best-effort. A failed terminal write must block future saves.
        do {
            try fault?(.beforeCleanup)
            try FileManager.default.removeItem(at: root)
        } catch {
            recordBackupArchiveIssue("backup.restore.terminal_cleanup_failed", fileName: root.lastPathComponent, error: error)
        }
    }

    static func recoverPending(storeURL: URL) throws {
        do {
            try recoverPendingTransactions(storeURL: storeURL)
        } catch {
            throw RecoveryPendingError(directory: transactionsRoot(for: storeURL), underlying: error)
        }
    }

    private static func recoverPendingTransactions(storeURL: URL) throws {
        let parent = transactionsRoot(for: storeURL)
        try validateLocation(parent)
        guard FileManager.default.fileExists(atPath: parent.path) else { return }
        for root in try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
            guard UUID(uuidString: root.lastPathComponent) != nil else {
                // Ignore unrelated files, never discard an unrecognized transaction directory.
                let info = try root.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if info.isRegularFile == true, info.isSymbolicLink != true { continue }
                throw recoveryError()
            }
            try validateLocation(root)
            let recordURL = root.appendingPathComponent("journal.json")
            try validateLocation(recordURL)
            guard FileManager.default.fileExists(atPath: recordURL.path) else {
                // Preparation never changes targets until journal.json exists; terminal cleanup
                // can also leave an empty/orphaned directory after interruption.
                try FileManager.default.removeItem(at: root)
                continue
            }
            let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: recordURL))
            guard record.version == 1 else { throw recoveryError() }
            for entry in record.entries {
                try validateLeaf(entry.source)
                try validateLeaf(entry.destination)
                try AttachmentStoragePath.validateFile(entry.family.target(entry.destination))
            }
            let journal = BackupArchiveRestoreJournal(root: root, storeURL: storeURL, record: record)
            if record.phase == .finished {
                journal.refreshThumbnails()
                try FileManager.default.removeItem(at: root)
            } else if try journal.metadataWasCommitted() {
                try journal.finish()
            } else {
                try journal.rollback()
            }
        }
    }

    private func metadataWasCommitted() throws -> Bool {
        guard record.phase == .filesCommitted else { return false }
        // Attachment-only sessions commit only when finish() persists .finished.
        // An interruption before then has the same effect as releasing the session.
        guard record.hasMetadata else { return false }
        try Self.validateLocation(storeURL)
        let after = root.appendingPathComponent("after.json")
        try Self.validateLocation(after)
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return false }
        return try Data(contentsOf: storeURL, options: .mappedIfSafe) == Data(contentsOf: after, options: .mappedIfSafe)
    }

    private func writeRecord() throws {
        let target = root.appendingPathComponent("journal.json")
        try Self.validateLocation(target)
        try BackupArchiveSecurity.writeProtectedAtomically(JSONEncoder().encode(record), to: target)
        try Self.synchronizeFile(target)
    }

    private static func synchronizeFile(_ target: URL) throws {
        BackupArchiveSecurity.applyDataProtection(to: target)
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        if fcntl(handle.fileDescriptor, F_FULLFSYNC) == -1 { try handle.synchronize() }
    }
}

private extension BackupArchiveRestoreJournal {
    func invalidateMemoryThumbnails() {
        for entry in record.entries where entry.family == .photos || entry.family == .attachments {
            StorageThumbnailCache.invalidate(resourceURL: entry.family.target(entry.destination))
        }
    }

    private func refreshThumbnails() {
        PhotoStorage.regenerateThumbnails(for: record.entries.filter { $0.family == .photos }.map(\.destination),
                                          preserveRestoreSpace: true)
    }

    private static func validateLeaf(_ name: String) throws {
        guard AttachmentStoragePath.isSafeLeaf(name) else { throw recoveryError() }
    }

    /// Reject symlinks at every existing path component inside app-controlled storage.
    private static func validateLocation(_ url: URL) throws {
        guard url.isFileURL else { throw recoveryError() }
        var cursor = url.standardizedFileURL
        let boundaries = AttachmentStoragePath.sandboxRootBoundaries()
        while cursor.path != "/" {
            if boundaries.contains(cursor.path) { break }
            if let type = try? FileManager.default.attributesOfItem(atPath: cursor.path)[.type],
               type as? FileAttributeType == .typeSymbolicLink {
                // /var and /tmp are system aliases; resolving these outside our sandbox is safe.
                if cursor.path != "/var" && cursor.path != "/tmp" { throw recoveryError() }
            }
            cursor.deleteLastPathComponent()
        }
    }

    private static func fileBytes(_ url: URL) throws -> Int {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize else { throw recoveryError() }
        return size
    }

    private static func atomicCopy(_ source: URL, to destination: URL, preserveSpace: Bool = false) throws {
        try AttachmentStoragePath.validateFile(source)
        try AttachmentStoragePath.validateFile(destination)
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".restore-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: temporary) }
        if preserveSpace {
            try FileOps.copyImportedFile(from: source, to: temporary, maximumBytes: fileBytes(source))
        } else {
            try manager.copyItem(at: source, to: temporary)
        }
        try synchronizeFile(temporary)
        guard rename(temporary.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private static func recoveryError() -> BackupArchiveError {
        .restoreFailed(AppLocalization.string("备份恢复记录无效或路径不安全，已暂停加载。"))
    }
}
