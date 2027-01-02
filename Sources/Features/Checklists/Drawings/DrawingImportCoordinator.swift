import Foundation
import SwiftUI

struct DrawingImportFailure: Equatable {
    var fileName: String
    var reason: String

    var displayText: String {
        String(format: AppLocalization.string("%@（%@）"), fileName, reason)
    }
}

struct DrawingImportResult: Equatable {
    var importedCount = 0
    var replacedCount = 0
    var failures: [DrawingImportFailure] = []

    var didImport: Bool { importedCount > 0 }
    var failedCount: Int { failures.count }

    var failureListText: String {
        failures.map(\.displayText).joined(separator: AppLocalization.string("、"))
    }

    var operationMessage: String {
        if importedCount > 0, failures.isEmpty {
            if replacedCount > 0 {
                return String(
                    format: AppLocalization.string("已导入 %lld 份图纸，替换 %lld 份同格式旧文件"),
                    Int64(importedCount),
                    Int64(replacedCount)
                )
            }
            return String(format: AppLocalization.string("已导入 %lld 份图纸"), Int64(importedCount))
        }

        if importedCount > 0 {
            if replacedCount > 0 {
                return String(
                    format: AppLocalization.string("已导入 %lld 份，%lld 份失败，已替换 %lld 份同格式旧文件"),
                    Int64(importedCount),
                    Int64(failedCount),
                    Int64(replacedCount)
                )
            }
            return String(
                format: AppLocalization.string("已导入 %lld 份，%lld 份失败"),
                Int64(importedCount),
                Int64(failedCount)
            )
        }

        if !failures.isEmpty {
            return importErrorMessage ?? Self.noImportMessage
        }

        return Self.noImportMessage
    }

    var importErrorMessage: String? {
        if !failures.isEmpty {
            return String(format: AppLocalization.string("以下文件导入失败：%@"), failureListText)
        }
        if importedCount == 0 {
            return Self.noImportMessage
        }
        return nil
    }

    static var noImportMessage: String {
        AppLocalization.string("没有可导入的图纸文件，请选择 DWG / DXF / PDF / ZIP。")
    }
}

enum DrawingImportCoordinator {
    static func importStrategyMessage(for conflictNames: [String]) -> String {
        guard !conflictNames.isEmpty else {
            return AppLocalization.string("检测到同名图纸，请选择导入策略。")
        }
        let preview = conflictNames.prefix(3).joined(separator: AppLocalization.string("、"))
        if conflictNames.count > 3 {
            return String(
                format: AppLocalization.string("检测到同名图纸：%@ 等 %lld 项，请选择导入策略。"),
                preview,
                Int64(conflictNames.count)
            )
        }
        return String(
            format: AppLocalization.string("检测到同名图纸：%@，请选择导入策略。"),
            preview
        )
    }

    @MainActor
    static func conflictedDrawingNames(for urls: [URL], projectId: UUID, store: DataStore) -> [String] {
        let projectDrawings = store.projectDrawings.filter { $0.projectId == projectId }
        return ProjectDetailDrawingHelper.conflictedDrawingNames(for: urls, in: projectDrawings)
    }

    private struct Prepared: Sendable {
        var drawings: [ProjectDrawing]
        var result: DrawingImportResult
    }

    #if DEBUG
    // Synchronous staging is reserved for deterministic storage fixtures.
    @MainActor
    static func importDrawings(
        _ urls: [URL],
        projectId: UUID,
        strategy: ProjectDrawingImportStrategy,
        store: DataStore,
        replacementCleanupSummary: String
    ) -> DrawingImportResult {
        let batch = prepare(urls, projectId: projectId) { _, _ in }
        return apply(batch, projectId: projectId, strategy: strategy, store: store).result
    }

    #endif

    @MainActor
    static func importAndSave(_ urls: [URL], projectId: UUID, strategy: ProjectDrawingImportStrategy,
                              store: DataStore, replacementCleanupSummary: String,
                              persist: (@MainActor () async throws -> Void)? = nil,
                              progress: @escaping @Sendable (Int, Int) -> Void,
                              committing: @MainActor () -> Void) async throws -> DrawingImportResult {
        try Task.checkCancellation()
        let epoch = store.persistenceEpoch
        let generation = store.persistenceVersions["projectDrawings"]
        let worker = Task.detached(priority: .userInitiated) {
            prepare(urls, projectId: projectId, progress: progress)
        }
        let batch = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, store.canEditBusinessData, store.persistenceEpoch == epoch,
              store.persistenceVersions["projectDrawings"] == generation,
              store.projects.contains(where: { $0.id == projectId }) else {
            // Only remove files generated for this uncommitted import.
            let names = batch.drawings.map(\.fileName)
            try DataStoreDeferredFileCleanup.deleteDrawingFilesOrThrow(names, summary: "drawing.cancelled")
            try Task.checkCancellation()
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("drawing.expired"))
        }
        committing()
        let before = store.projectDrawings
        let change = apply(batch, projectId: projectId, strategy: strategy, store: store)
        if change.result.didImport {
            store.scheduleSave()
            let appliedVersion = store.persistenceVersions["projectDrawings"]
            do {
                if let persist { try await persist() } else { try await store.flushSaveOrThrow() }
            } catch {
                // An uncertain write may already be on disk. Keep both file generations until
                // a compensating save is confirmed, and never undo another editor's changes.
                guard epoch == store.persistenceEpoch, store.canEditBusinessData,
                      store.persistenceVersions["projectDrawings"] == appliedVersion else {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("导入保存结果不确定，请重新核对图纸后再操作。"))
                }
                store.replaceProjectDrawings(before)
                store.scheduleSave()
                do {
                    try await store.flushSaveOrThrow()
                } catch {
                    throw DataStore.PersistenceBlockedError(message: AppLocalization.string("图纸回滚尚未确认，已保留新旧文件。"))
                }
                if epoch == store.persistenceEpoch {
                    let used = Set(store.projectDrawings.map { AttachmentStoragePath.comparisonKey($0.fileName) })
                    let unused = batch.drawings.map(\.fileName).filter { !used.contains(AttachmentStoragePath.comparisonKey($0)) }
                    DataStoreDeferredFileCleanup.drawingFiles(unused, summary: "drawing.rollback")?.perform()
                }
                throw error
            }
            if store.persistenceEpoch == epoch && !change.retired.isEmpty {
                let used = Set(store.projectDrawings.map { AttachmentStoragePath.comparisonKey($0.fileName) })
                let retired = change.retired.filter { !used.contains(AttachmentStoragePath.comparisonKey($0)) }
                DataStoreDeferredFileCleanup.drawingFiles(retired, summary: replacementCleanupSummary)?.perform()
            }
        }
        return change.result
    }
}

extension DrawingImportCoordinator {
    @MainActor
    private static func apply(_ prepared: Prepared, projectId: UUID, strategy: ProjectDrawingImportStrategy,
                              store: DataStore) -> (result: DrawingImportResult, retired: [String]) {
        var result = prepared.result
        var retired: [String] = []
        var updated = store.projectDrawings
        var families: [String: [Int]] = [:]
        for index in updated.indices where updated[index].projectId == projectId {
            let key = ProjectDetailDrawingHelper.normalizedDrawingNameKey(updated[index].name)
            families[key, default: []].append(index)
        }
        func importDrawing(_ drawing: ProjectDrawing) {
            var versioned = drawing
            let key = ProjectDetailDrawingHelper.normalizedDrawingNameKey(drawing.name)
            let indices = families[key] ?? []
            let currentDrawings = indices.map { updated[$0] }
            guard let resolved = ProjectDetailDrawingHelper.resolvedImportMetadata(
                for: drawing,
                in: currentDrawings,
                strategy: strategy
            ) else {
                discardUnversionedDrawing(drawing, result: &result)
                return
            }
            versioned.version = resolved.version
            versioned.isCurrentVersion = resolved.isCurrentVersion

            if let replacement = resolved.replacement {
                copyMetadata(from: replacement, into: &versioned)
                retired.append(replacement.fileName)
                if let index = indices.first(where: { updated[$0].id == replacement.id }) {
                    updated[index] = versioned
                }
                result.replacedCount += 1
            } else {
                if strategy == .createNewVersion && versioned.isCurrentVersion && !key.isEmpty {
                    for index in indices { updated[index].isCurrentVersion = false }
                }
                families[key, default: []].append(updated.count)
                updated.append(versioned)
            }
            result.importedCount += 1
        }
        for drawing in prepared.drawings { importDrawing(drawing) }
        if result.didImport { store.replaceProjectDrawings(updated) }
        return (result, retired)
    }

    @MainActor
    private static func discardUnversionedDrawing(_ drawing: ProjectDrawing, result: inout DrawingImportResult) {
        do {
            try DataStoreDeferredFileCleanup.deleteDrawingFilesOrThrow(
                [drawing.fileName], summary: "drawing.import_version_cleanup"
            )
        } catch {
            StorageIssueLog.recordEvent(
                "drawing.import_version_cleanup_failed",
                category: .fileStorage,
                details: ["file_name": drawing.fileName],
                error: error
            )
        }
        result.failures.append(DrawingImportFailure(
            fileName: drawing.name,
            reason: AppLocalization.string("图纸版本号已达到上限，无法创建新版本。")
        ))
    }

    @MainActor
    private static func copyMetadata(from replacement: ProjectDrawing, into versioned: inout ProjectDrawing) {
        versioned.id = replacement.id
        versioned.relatedLogDate = replacement.relatedLogDate
        versioned.drawingNumber = replacement.drawingNumber
        versioned.discipline = replacement.discipline
        versioned.floorArea = replacement.floorArea
        versioned.issuedAt = replacement.issuedAt
        versioned.receiver = replacement.receiver
        versioned.issueStatus = replacement.issueStatus
        versioned.issueNote = replacement.issueNote
        versioned.note = replacement.note
        versioned.cadWorkspace = ProjectDetailDrawingHelper.isCADDrawingFile(versioned.fileType)
            ? (replacement.cadWorkspace ?? CADWorkspace()).replacingGeometry()
            : replacement.cadWorkspace
        versioned.pdfWorkspace = replacement.pdfWorkspace
        versioned.linkedTodoIDs = replacement.linkedTodoIDs
        versioned.linkedLogIDs = replacement.linkedLogIDs
        versioned.linkedDocumentIDs = replacement.linkedDocumentIDs
    }

    private static func recordZipFailure(_ error: Error, entryPath: String, result: inout DrawingImportResult) {
        StorageIssueLog.recordEvent(
            "drawing.import_zip_entry_failed",
            category: .fileStorage,
            details: [
                "source": "DrawingImportCoordinator.importZipDrawings",
                "entry_path": entryPath
            ],
            error: error
        )
        result.failures.append(DrawingImportFailure(fileName: entryPath, reason: error.localizedDescription))
    }

    private static func recordEmptyArchive(_ url: URL, result: inout DrawingImportResult) {
        result.failures.append(
            DrawingImportFailure(
                fileName: url.lastPathComponent,
                reason: AppLocalization.string("ZIP 内没有可导入的图纸")
            )
        )
    }

    private static func prepare(_ urls: [URL], projectId: UUID, progress: (Int, Int) -> Void) -> Prepared {
        var result = DrawingImportResult()
        var drawings: [ProjectDrawing] = []
        func importDrawing(_ drawing: ProjectDrawing) { drawings.append(drawing) }
        guard urls.count <= ImportLimitPolicy.maximumBatchMembers else {
            result.failures.append(DrawingImportFailure(fileName: "", reason: AppLocalization.string("文件数量过多")))
            return Prepared(drawings: drawings, result: result)
        }
        var remaining = ImportLimitPolicy.maximumBatchBytes
        for (index, url) in urls.enumerated() {
            if Task.isCancelled { break }
            progress(index + 1, urls.count)
            if url.pathExtension.lowercased() == "zip" {
                importZipDrawings(
                    from: url,
                    projectId: projectId,
                    result: &result,
                    remainingBytes: &remaining,
                    importDrawing: importDrawing
                )
                continue
            }

            do {
                let imported = try DrawingStorage.saveImportedFileOrThrow(
                    from: url, projectId: projectId, maximumBytes: min(remaining, TransferLimitPolicy.maxImportBytes)
                )
                remaining -= imported.bytes
                importDrawing(imported.drawing)
            } catch {
                StorageIssueLog.recordEvent(
                    "drawing.import_file_failed",
                    category: .fileStorage,
                    details: [
                        "source": "DrawingImportCoordinator.importDrawings",
                        "file_name": url.lastPathComponent
                    ],
                    error: error
                )
                result.failures.append(DrawingImportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription))
            }
        }

        return Prepared(drawings: drawings, result: result)
    }

    private static func importZipDrawings(
        from url: URL,
        projectId: UUID,
        result: inout DrawingImportResult,
        remainingBytes: inout Int,
        importDrawing: (ProjectDrawing) -> Void
    ) {
        do {
            let hasSecurityAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasSecurityAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            var hasDrawingEntries = false
            var limits = BackupArchiveLimits.inMemory
            limits.maximumTotalBytes = min(limits.maximumTotalBytes, UInt64(remainingBytes))
            // The index preflight and ZIPFoundation both read this private snapshot.
            let copy = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: "drawing-import")
            defer { try? FileManager.default.removeItem(at: copy) }
            let maximumSourceBytes = Int(limits.maximumTotalBytes) + 80 * 1024 * 1024
            try FileOps.copyImportedFile(from: url, to: copy, maximumBytes: maximumSourceBytes)
            try SimpleZipArchiveReader.scan(fileURL: copy, limits: limits, shouldCancel: { Task.isCancelled }) { entry, _, writeEntry in
                try Task.checkCancellation()
                let ext = (entry.path as NSString).pathExtension.lowercased()
                guard ProjectDrawing.allowedFileExtensions.contains(ext) else { return }
                hasDrawingEntries = true
                do {
                    var drawing = try DrawingStorage.saveImportedDrawing(
                        sourceFileName: entry.path,
                        projectId: projectId,
                        writeFile: writeEntry
                    )
                    remainingBytes -= entry.dataSize
                    drawing.note = ProjectDetailDrawingHelper.packageNote(for: entry.path)
                    importDrawing(drawing)
                } catch {
                    recordZipFailure(error, entryPath: entry.path, result: &result)
                }
            }
            if !hasDrawingEntries { recordEmptyArchive(url, result: &result) }
        } catch {
            StorageIssueLog.recordEvent(
                "drawing.import_zip_read_failed",
                category: .fileStorage,
                details: [
                    "source": "DrawingImportCoordinator.importZipDrawings",
                    "file_name": url.lastPathComponent
                ],
                error: error
            )
            result.failures.append(DrawingImportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription))
        }
    }
}
