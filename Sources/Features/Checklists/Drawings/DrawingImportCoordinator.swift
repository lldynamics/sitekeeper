import Foundation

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

    @MainActor
    static func importDrawings(
        _ urls: [URL],
        projectId: UUID,
        strategy: ProjectDrawingImportStrategy,
        store: DataStore,
        replacementCleanupSummary: String
    ) -> DrawingImportResult {
        var result = DrawingImportResult()
        var currentDrawings = store.projectDrawings.filter { $0.projectId == projectId }

        func importDrawing(_ drawing: ProjectDrawing) {
            var versioned = drawing
            guard let resolved = ProjectDetailDrawingHelper.resolvedImportMetadata(
                for: drawing,
                in: currentDrawings,
                strategy: strategy
            ) else {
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
                return
            }
            versioned.version = resolved.version
            versioned.isCurrentVersion = resolved.isCurrentVersion

            if let replacement = resolved.replacement {
                versioned.drawingNumber = replacement.drawingNumber
                versioned.discipline = replacement.discipline
                versioned.floorArea = replacement.floorArea
                versioned.issuedAt = replacement.issuedAt
                versioned.receiver = replacement.receiver
                versioned.issueStatus = replacement.issueStatus
                versioned.issueNote = replacement.issueNote
                versioned.linkedTodoIDs = replacement.linkedTodoIDs
                versioned.linkedLogIDs = replacement.linkedLogIDs
                versioned.linkedDocumentIDs = replacement.linkedDocumentIDs
                let replacementKey = AttachmentStoragePath.comparisonKey(replacement.fileName)
                let fileSharedByOther = store.projectDrawings.contains {
                    $0.id != replacement.id && AttachmentStoragePath.comparisonKey($0.fileName) == replacementKey
                }
                let cleanup = fileSharedByOther
                    ? nil
                    : DataStoreDeferredFileCleanup.drawingFiles(
                        [replacement.fileName],
                        summary: replacementCleanupSummary
                    )
                store.removeProjectDrawings(
                    ids: Set([replacement.id]),
                    deferredFileCleanup: cleanup,
                    recordsAuditImmediately: true
                )
                currentDrawings.removeAll { $0.id == replacement.id }
                result.replacedCount += 1
            }

            if strategy == .createNewVersion && versioned.isCurrentVersion {
                ProjectDetailAssetActions.updateCurrentVersionFlags(for: versioned, store: store)
                for index in currentDrawings.indices where currentDrawings[index].projectId == versioned.projectId {
                    if ProjectDetailDrawingHelper.normalizedDrawingNameKey(currentDrawings[index].name) ==
                        ProjectDetailDrawingHelper.normalizedDrawingNameKey(versioned.name),
                       currentDrawings[index].id != versioned.id {
                        currentDrawings[index].isCurrentVersion = false
                    }
                }
            }

            store.appendProjectDrawing(versioned)
            currentDrawings.append(versioned)
            result.importedCount += 1
        }

        guard urls.count <= ImportLimitPolicy.maximumBatchMembers else {
            result.failures.append(DrawingImportFailure(fileName: "", reason: AppLocalization.string("文件数量过多")))
            return result
        }
        var remaining = ImportLimitPolicy.maximumBatchBytes
        for url in urls {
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

        return result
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
            try SimpleZipArchiveReader.scan(fileURL: copy, limits: limits) { entry, _, writeEntry in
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
                    StorageIssueLog.recordEvent(
                        "drawing.import_zip_entry_failed",
                        category: .fileStorage,
                        details: [
                            "source": "DrawingImportCoordinator.importZipDrawings",
                            "entry_path": entry.path
                        ],
                        error: error
                    )
                    result.failures.append(DrawingImportFailure(fileName: entry.path, reason: error.localizedDescription))
                }
            }
            if !hasDrawingEntries {
                result.failures.append(
                    DrawingImportFailure(
                        fileName: url.lastPathComponent,
                        reason: AppLocalization.string("ZIP 内没有可导入的图纸")
                    )
                )
            }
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
