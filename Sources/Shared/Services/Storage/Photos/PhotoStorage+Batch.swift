import Darwin
import Foundation
import UIKit

extension PhotoStorage {
    // 逐调用注入目录与故障点，测试无需切换全局文档目录或影响其他并行用例。
    enum BatchCheckpoint: Equatable, Sendable {
        case stagingWrite(Int)
        case commit(Int)
        case rollback(Int)
        case commitMarker
        case synchronizeMarker
    }

    struct BatchRecoveryError: LocalizedError {
        let originalError: Error
        let rollbackErrors: [Error]
        let recoveryDirectory: URL

        var errorDescription: String? { originalError.localizedDescription }
    }

    private struct BatchTarget {
        let folder: String
        let fileName: String
        let destination: URL
        let staged: URL
        let previous: URL?
    }

    private static let committedMarkerFileName = ".committed"

    private static let batchWriteLock = NSLock()

    static func saveManyOrThrow(
        originals: [Data],
        logId: UUID,
        directory: URL,
        checkpoint: (BatchCheckpoint) throws -> Void = { _ in }
    ) throws -> [String] {
        let names = originals.indices.map { index in
            "\(logId.uuidString)\(index == 0 ? "" : "-\(index)").jpg"
        }
        try saveBatchOrThrow(originals: originals, fileNames: names, directory: directory, checkpoint: checkpoint)
        return names
    }

    private final class ConcurrentThumbnailBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [Result<Data, Error>?]

        init(count: Int) {
            results = Array(repeating: nil, count: count)
        }

        func set(_ result: Result<Data, Error>, at index: Int) {
            lock.withLock { results[index] = result }
        }

        func collect() throws -> [Data] {
            try lock.withLock {
                try results.map { item in
                    guard let item else { throw FileStorageError.imageEncodingFailed }
                    return try item.get()
                }
            }
        }
    }

    private static func generateThumbnailsConcurrently(for originals: [Data]) throws -> [Data] {
        try Task.checkCancellation()
        if originals.count <= 1 {
            return try originals.map(batchThumbnail)
        }
        let buffer = ConcurrentThumbnailBuffer(count: originals.count)
        let workerCount = min(max(ProcessInfo.processInfo.activeProcessorCount, 2), 4, originals.count)
        for start in stride(from: 0, to: originals.count, by: workerCount) {
            try Task.checkCancellation()
            DispatchQueue.concurrentPerform(iterations: min(workerCount, originals.count - start)) { offset in
                let idx = start + offset
                do {
                    buffer.set(.success(try batchThumbnail(originals[idx])), at: idx)
                } catch {
                    buffer.set(.failure(error), at: idx)
                }
            }
        }
        try Task.checkCancellation()
        return try buffer.collect()
    }

    static func saveBatchOrThrow(
        originals: [Data],
        fileNames: [String],
        directory: URL,
        checkpoint: (BatchCheckpoint) throws -> Void = { _ in }
    ) throws {
        guard originals.count == fileNames.count else { throw FileStorageError.writeFailed("Photos") }
        guard !originals.isEmpty else { return }
        try Task.checkCancellation()
        // Preflight paths and decode/encode thumbnails outside the filesystem commit lock.
        try AttachmentStoragePath.validateDirectory(directory)
        for name in fileNames {
            for folder in ["Photos", "PhotoThumbnails"] {
                _ = try AttachmentStoragePath.fileURL(for: name, in: directory.appendingPathComponent(folder))
            }
        }
        let thumbnails = try generateThumbnailsConcurrently(for: originals)

        batchWriteLock.lock()
        defer { batchWriteLock.unlock() }
        try Task.checkCancellation()
        let transaction = directory.appendingPathComponent(".photo-transaction-\(UUID().uuidString)", isDirectory: true)
        var attempted: [BatchTarget] = []
        do {
            try FileManager.default.createDirectory(at: transaction, withIntermediateDirectories: true)
            let targets = try prepareBatch(originals: originals, thumbnails: thumbnails, fileNames: fileNames, directory: directory,
                                           transaction: transaction, checkpoint: checkpoint)
            try writeBatchManifest(targets, transaction: transaction)
            try commitBatch(targets, attempted: &attempted, checkpoint: checkpoint)
            PhotoStorage.excludeThumbnailsFromBackup(directory.appendingPathComponent("PhotoThumbnails", isDirectory: true))
            // Publishing is provisional until recovery can distinguish it from a partial write.
            let marker = transaction.appendingPathComponent(committedMarkerFileName)
            try checkpoint(.commitMarker)
            // A failed sync must not expose a marker that would suppress rollback on restart.
            let pending = transaction.appendingPathComponent(".committing")
            try Data("committed".utf8).write(to: pending, options: .atomic)
            let handle = try FileHandle(forWritingTo: pending)
            defer { try? handle.close() }
            try checkpoint(.synchronizeMarker)
            if fcntl(handle.fileDescriptor, F_FULLFSYNC) == -1 { try handle.synchronize() }
            try FileManager.default.moveItem(at: pending, to: marker)
        } catch {
            try rollbackBatch(attempted, fileNames: fileNames, transaction: transaction,
                              originalError: error, checkpoint: checkpoint)
        }
        fileNames.forEach { PhotoCache.shared.invalidate(fileName: $0) }
        do {
            try removeTransactionFile(transaction)
        } catch {
            // 提交已成功，清理失败不能伪装成保存失败；保留路径和底层错误供诊断。
            logIssue("batch_staging_cleanup_failed", error: error, details: ["recoveryDirectory": transaction.path])
        }
    }

    private static func prepareBatch(
        originals: [Data],
        thumbnails: [Data],
        fileNames: [String],
        directory: URL,
        transaction: URL,
        checkpoint: (BatchCheckpoint) throws -> Void
    ) throws -> [BatchTarget] {
        var targets: [BatchTarget] = []
        // 先完成整批预写入和旧文件备份，正式目标在准备阶段保持原样。
        for (index, original) in originals.enumerated() {
            try Task.checkCancellation()
            let thumbnail = thumbnails[index]
            for (folder, data) in [("Photos", original), ("PhotoThumbnails", thumbnail)] {
                try Task.checkCancellation()
                let destination = try AttachmentStoragePath.fileURL(
                    for: fileNames[index], in: directory.appendingPathComponent(folder, isDirectory: true)
                )
                let target = try stageBatchTarget(
                    data,
                    folder: folder,
                    fileName: fileNames[index],
                    destination: destination,
                    position: targets.count,
                    transaction: transaction,
                    checkpoint: checkpoint
                )
                targets.append(target)
            }
        }
        return targets
    }

    private static func batchThumbnail(_ original: Data) throws -> Data {
        try autoreleasepool {
            guard let data = ImageDownsampleService.downsampledJPEGData(
                original,
                maxPixelSize: 800,
                compressionQuality: 0.7
            ) else {
                guard UIImage(data: original) != nil else { throw FileStorageError.invalidImageData }
                throw FileStorageError.imageEncodingFailed
            }
            return data
        }
    }

    private static func stageBatchTarget(
        _ data: Data,
        folder: String,
        fileName: String,
        destination: URL,
        position: Int,
        transaction: URL,
        checkpoint: (BatchCheckpoint) throws -> Void
    ) throws -> BatchTarget {
        let staged = transaction.appendingPathComponent("new-\(position)")
        try checkpoint(.stagingWrite(position))
        try data.write(to: staged, options: .atomic)
        _ = BackupArchiveSecurity.applyDataProtection(to: staged)
        let previous: URL?
        if FileManager.default.fileExists(atPath: destination.path) {
            let backup = transaction.appendingPathComponent("previous-\(position)")
            try FileManager.default.copyItem(at: destination, to: backup)
            previous = backup
        } else {
            previous = nil
        }
        return BatchTarget(folder: folder, fileName: fileName, destination: destination, staged: staged, previous: previous)
    }

    private static func writeBatchManifest(_ targets: [BatchTarget], transaction: URL) throws {
        let manifest = targets.map { target in
            [
                "folder": target.folder,
                "fileName": target.fileName,
                "destination": target.destination.path,
                "staged": target.staged.lastPathComponent,
                "previous": target.previous?.lastPathComponent ?? ""
            ]
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
            .write(to: transaction.appendingPathComponent("manifest.json"), options: .atomic)
    }

    private static func commitBatch(
        _ targets: [BatchTarget],
        attempted: inout [BatchTarget],
        checkpoint: (BatchCheckpoint) throws -> Void
    ) throws {
        for (index, target) in targets.enumerated() {
            try checkpoint(.commit(index))
            try AttachmentStoragePath.validateFile(target.destination)
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: target.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            attempted.append(target)
            try replaceFileAtomically(from: target.staged, to: target.destination)
        }
    }

    private static func replaceFileAtomically(from source: URL, to destination: URL) throws {
        let manager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        let tempURL = directory.appendingPathComponent(".photo-publish-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: tempURL) }
        try manager.copyItem(at: source, to: tempURL)
        _ = BackupArchiveSecurity.applyDataProtection(to: tempURL)
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(
                destination,
                withItemAt: tempURL,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
        } else {
            try manager.moveItem(at: tempURL, to: destination)
        }
    }

    private static func rollbackBatch(
        _ attempted: [BatchTarget],
        fileNames: [String],
        transaction: URL,
        originalError: Error,
        checkpoint: (BatchCheckpoint) throws -> Void
    ) throws -> Never {
        var rollbackErrors: [Error] = []
        // 回滚不响应取消，旧字节只有在恢复成功后才允许清理。
        for (index, target) in attempted.reversed().enumerated() {
            do {
                try checkpoint(.rollback(index))
                try AttachmentStoragePath.validateFile(target.destination)
                if let previous = target.previous {
                    try replaceFileAtomically(from: previous, to: target.destination)
                } else {
                    try removeTransactionFile(target.destination)
                }
            } catch {
                rollbackErrors.append(error)
                logIssue("batch_rollback_failed", fileName: target.destination.lastPathComponent, error: error,
                         details: ["recoveryDirectory": transaction.path])
            }
        }
        fileNames.forEach { PhotoCache.shared.invalidate(fileName: $0) }
        if rollbackErrors.isEmpty {
            do { try removeTransactionFile(transaction) } catch { rollbackErrors.append(error) }
        }
        guard rollbackErrors.isEmpty else {
            logIssue("batch_recovery_required", error: originalError, details: ["recoveryDirectory": transaction.path])
            throw BatchRecoveryError(originalError: originalError, rollbackErrors: rollbackErrors, recoveryDirectory: transaction)
        }
        throw originalError
    }

    static func recoverPendingTransactions(in directory: URL) {
        batchWriteLock.lock()
        defer { batchWriteLock.unlock() }
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return }
        let resolvedRoot = directory.resolvingSymlinksInPath().standardizedFileURL
        let allowedFolders = [
            resolvedRoot.appendingPathComponent("Photos", isDirectory: true).path,
            resolvedRoot.appendingPathComponent("PhotoThumbnails", isDirectory: true).path
        ]
        for txURL in entries where txURL.lastPathComponent.hasPrefix(".photo-transaction-") {
            recoverSingleTransaction(txURL, rootDirectory: resolvedRoot, allowedFolders: allowedFolders)
        }
    }

    private static func recoverSingleTransaction(_ txURL: URL, rootDirectory: URL, allowedFolders: [String]) {
        let committedMarker = txURL.appendingPathComponent(committedMarkerFileName)
        let manifestURL = txURL.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: committedMarker.path)
            || !FileManager.default.fileExists(atPath: manifestURL.path) {
            do {
                try removeTransactionFile(txURL)
            } catch {
                logIssue("batch_startup_cleanup_failed", error: error, details: ["recoveryDirectory": txURL.path])
            }
            return
        }
        do {
            let raw = try Data(contentsOf: manifestURL)
            guard let records = try JSONSerialization.jsonObject(with: raw) as? [[String: String]] else {
                throw FileStorageError.readFailed(manifestURL.lastPathComponent)
            }
            for entry in records.reversed() {
                guard let destination = try resolveRecoveryDestination(
                    entry: entry,
                    rootDirectory: rootDirectory,
                    allowedFolders: allowedFolders
                ) else { continue }
                try AttachmentStoragePath.validateFile(destination)
                let previousName = entry["previous"] ?? ""
                if !previousName.isEmpty {
                    let previousURL = txURL.appendingPathComponent(previousName)
                    if FileManager.default.fileExists(atPath: previousURL.path) {
                        try FileManager.default.createDirectory(
                            at: destination.deletingLastPathComponent(),
                            withIntermediateDirectories: true
                        )
                        try replaceFileAtomically(from: previousURL, to: destination)
                    }
                } else {
                    try removeTransactionFile(destination)
                }
                PhotoCache.shared.invalidate(fileName: destination.lastPathComponent)
            }
            try removeTransactionFile(txURL)
        } catch {
            logIssue("batch_startup_recovery_failed", error: error, details: ["recoveryDirectory": txURL.path])
        }
    }

    private static func resolveRecoveryDestination(
        entry: [String: String],
        rootDirectory: URL,
        allowedFolders: [String]
    ) throws -> URL? {
        if let folder = entry["folder"], let fileName = entry["fileName"],
           folder == "Photos" || folder == "PhotoThumbnails", !fileName.isEmpty {
            return try AttachmentStoragePath.fileURL(
                for: fileName,
                in: rootDirectory.appendingPathComponent(folder, isDirectory: true)
            )
        }
        guard let destinationPath = entry["destination"], !destinationPath.isEmpty else { return nil }
        let destination = URL(fileURLWithPath: destinationPath)
        let parentPath = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        guard allowedFolders.contains(parentPath) else {
            throw FileStorageError.unsafeAttachmentPath(destination.lastPathComponent)
        }
        return destination
    }

    private static func removeTransactionFile(_ url: URL) throws {
        try FileOps.removeIfExists(
            at: url,
            context: .init(event: "photo.batch_transaction_cleanup", category: .fileStorage, source: "PhotoStorage.saveBatchOrThrow")
        )
    }
}
