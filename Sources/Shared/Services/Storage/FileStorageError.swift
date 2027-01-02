import Darwin
import Foundation

enum FileStorageError: LocalizedError, Equatable {
    case unsafeAttachmentPath(String)
    case invalidImageData
    case imageEncodingFailed
    case unsupportedFileType(String)
    case directoryCreationFailed(String)
    case copyFailed(String)
    case writeFailed(String)
    case readFailed(String)
    case deleteFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsafeAttachmentPath:
            return AppLocalization.string("附件文件名或存储路径不安全，已停止文件操作并保留原数据。")
        case .invalidImageData:
            return AppLocalization.string("无法识别图片数据。")
        case .imageEncodingFailed:
            return AppLocalization.string("图片编码失败。")
        case .unsupportedFileType(let type):
            return String(format: AppLocalization.string("暂不支持的文件类型：%@。"), type)
        case .directoryCreationFailed(let name):
            return String(format: AppLocalization.string("无法创建存储目录：%@。"), name)
        case .copyFailed(let name):
            return String(format: AppLocalization.string("文件复制失败：%@。"), name)
        case .writeFailed(let name):
            return String(format: AppLocalization.string("文件写入失败：%@。"), name)
        case .readFailed(let name):
            return String(format: AppLocalization.string("文件读取失败：%@。"), name)
        case .deleteFailed(let name):
            return String(format: AppLocalization.string("文件删除失败：%@。"), name)
        }
    }
}

struct FileOpsAuditContext {
    let action: OperationAuditEntry.Action
    let summary: String
    let source: String
    var detail: String = ""
}

enum FileOps {
    enum RemovalStrategy {
        case permanent
        case quarantine(
            category: FileQuarantineCategory,
            originalFileName: String? = nil,
            retentionDays: Int? = nil
        )

        var storageLogValue: String {
            switch self {
            case .permanent:
                return "permanent"
            case .quarantine(let category, _, _):
                return "quarantine:\(category.rawValue)"
            }
        }
    }

    struct Context {
        let event: String
        let category: StorageIssueCategory
        let source: String
        var audit: FileOpsAuditContext?
    }

    @discardableResult
    static func removeIfExists(
        at url: URL,
        strategy: RemovalStrategy = .permanent,
        context: Context
    ) throws -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return false }
        do {
            switch strategy {
            case .permanent:
                try manager.removeItem(at: url)
            case .quarantine(let category, let originalFileName, let retentionDays):
                _ = try FileQuarantineStore.quarantine(
                    fileAt: url,
                    category: category,
                    originalFileName: originalFileName ?? url.lastPathComponent,
                    retentionDays: retentionDays
                )
            }
            recordAudit(
                context.audit,
                outcome: .succeeded,
                fileName: url.lastPathComponent
            )
            return true
        } catch {
            StorageIssueLog.recordEvent(
                "\(context.event).remove_failed",
                category: context.category,
                details: [
                    "source": context.source,
                    "file": url.lastPathComponent,
                    "strategy": strategy.storageLogValue
                ],
                error: error
            )
            recordAudit(
                context.audit,
                outcome: .failed,
                fileName: url.lastPathComponent
            )
            throw error
        }
    }

    static func availableImportBytes(in directory: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: directory.path)
        guard let freeBytes = attributes[.systemFreeSize] as? NSNumber else {
            throw CocoaError(.fileWriteUnknown)
        }
        return max(0, freeBytes.intValue - 256 * 1024 * 1024)
    }

    static func requireImportSpace(for bytes: Int, in directory: URL) throws {
        let available = try availableImportBytes(in: directory)
        let allocationOverhead = 16 * 1024
        guard available >= allocationOverhead, bytes >= 0, bytes <= available - allocationOverhead else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }

    /// Count actual bytes from the provider and publish only a complete copy.
    @discardableResult
    static func copyImportedFile(from source: URL, to destination: URL, maximumBytes: Int) throws -> Int {
        let manager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        let maximumBytes = min(maximumBytes, try availableImportBytes(in: directory))
        let temporary = directory.appendingPathComponent(".import-\(UUID().uuidString)")
        guard !manager.fileExists(atPath: destination.path),
              manager.createFile(
                  atPath: temporary.path,
                  contents: nil,
                  attributes: BackupArchiveSecurity.protectedFileAttributes
              ) else {
            throw FileStorageError.copyFailed(source.lastPathComponent)
        }
        defer { try? manager.removeItem(at: temporary) }
        let input = try openImportedFile(source)
        defer { try? input.close() }
        guard maximumBytes >= 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        var copied = 0
        while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= maximumBytes - copied else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try output.write(contentsOf: chunk)
            copied += chunk.count
        }
        try output.close()
        BackupArchiveSecurity.applyDataProtection(to: temporary)
        try manager.moveItem(at: temporary, to: destination)
        return copied
    }
}

extension FileOps {
    private static func openImportedFile(_ source: URL) throws -> FileHandle {
        guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        // Validate the opened object, not a cached URL snapshot. A FIFO must
        // never block the import worker while its type is being checked.
        let descriptor = Darwin.open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            Darwin.close(descriptor)
            throw FileStorageError.unsafeAttachmentPath(source.lastPathComponent)
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    static func replaceByCopyWithRollback(
        from sourceURL: URL,
        to targetURL: URL,
        context: Context
    ) throws {
        let manager = FileManager.default
        try requireCopySource(sourceURL, targetURL: targetURL, context: context)

        let hasExistingTarget = manager.fileExists(atPath: targetURL.path)
        let rollbackURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".fileops-rollback-\(UUID().uuidString)-\(targetURL.lastPathComponent)")

        do {
            if hasExistingTarget {
                try manager.moveItem(at: targetURL, to: rollbackURL)
            }
            try manager.copyItem(at: sourceURL, to: targetURL)
            BackupArchiveSecurity.applyDataProtection(to: targetURL)
            removeRollbackCopy(rollbackURL, context: context)
            recordAudit(
                context.audit,
                outcome: .succeeded,
                fileName: targetURL.lastPathComponent
            )
        } catch {
            rollbackTargetIfNeeded(
                targetURL: targetURL,
                rollbackURL: rollbackURL,
                category: context.category,
                source: context.source,
                event: context.event
            )
            StorageIssueLog.recordEvent(
                "\(context.event).replace_failed",
                category: context.category,
                details: [
                    "source": context.source,
                    "sourceFile": sourceURL.lastPathComponent,
                    "targetFile": targetURL.lastPathComponent
                ],
                error: error
            )
            recordAudit(
                context.audit,
                outcome: .failed,
                fileName: targetURL.lastPathComponent
            )
            throw error
        }
    }

    private static func requireCopySource(_ sourceURL: URL, targetURL: URL, context: Context) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: sourceURL.path) else {
            let error = FileStorageError.copyFailed(sourceURL.lastPathComponent)
            StorageIssueLog.recordEvent(
                "\(context.event).source_missing",
                category: context.category,
                details: [
                    "source": context.source,
                    "file": sourceURL.lastPathComponent
                ],
                error: error
            )
            recordAudit(
                context.audit,
                outcome: .failed,
                fileName: targetURL.lastPathComponent
            )
            throw error
        }
    }

    private static func removeRollbackCopy(_ rollbackURL: URL, context: Context) {
        let manager = FileManager.default
        if manager.fileExists(atPath: rollbackURL.path) {
            do {
                try manager.removeItem(at: rollbackURL)
            } catch {
                StorageIssueLog.recordEvent(
                    "\(context.event).rollback_cleanup_failed",
                    category: context.category,
                    details: [
                        "source": context.source,
                        "file": rollbackURL.lastPathComponent
                    ],
                    error: error
                )
            }
        }
    }

    private static func rollbackTargetIfNeeded(
        targetURL: URL,
        rollbackURL: URL,
        category: StorageIssueCategory,
        source: String,
        event: String
    ) {
        let manager = FileManager.default
        if manager.fileExists(atPath: targetURL.path) {
            try? manager.removeItem(at: targetURL)
        }
        guard manager.fileExists(atPath: rollbackURL.path) else { return }
        do {
            try manager.moveItem(at: rollbackURL, to: targetURL)
        } catch {
            StorageIssueLog.recordEvent(
                "\(event).rollback_restore_failed",
                category: category,
                details: [
                    "source": source,
                    "file": targetURL.lastPathComponent
                ],
                error: error
            )
        }
    }

    private static func recordAudit(
        _ audit: FileOpsAuditContext?,
        outcome: OperationAuditEntry.Outcome,
        fileName: String
    ) {
        guard let audit else { return }
        let prefix = audit.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = prefix.isEmpty ? "file=\(fileName)" : "\(prefix), file=\(fileName)"
        OperationAuditLog.record(
            action: audit.action,
            outcome: outcome,
            summary: audit.summary,
            detail: detail,
            source: audit.source
        )
    }
}
