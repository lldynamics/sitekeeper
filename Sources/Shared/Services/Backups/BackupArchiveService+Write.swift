import Foundation

extension BackupArchiveService {
    static func makeArchive(from snapshot: BackupSnapshot) throws -> BackupArchive {
        try makeArchive(from: snapshot, progress: nil, shouldCancel: nil)
    }

    static func makeArchive(
        from snapshot: BackupSnapshot,
        progress: ((BackupArchiveProgress) -> Void)?,
        shouldCancel: (() -> Bool)?,
        temporaryFilePrefix: String = "backup-archive",
        cloudBackupScope: CloudBackupScope? = nil
    ) throws -> BackupArchive {
        try snapshot.validateAttachmentReferences()
        let names = portableAttachmentNames(in: snapshot)
        var metadataSnapshot = snapshot.withoutEmbeddedFiles()
        if !names.isEmpty { metadataSnapshot.mapArchiveFileNames(names) }
        let metadata = try encodeMetadata(metadataSnapshot)
        let manifest = try encodeManifest(from: metadataSnapshot, cloudBackupScope: cloudBackupScope)
        let archiveURL = StreamingZipArchiveWriter.makeTemporaryFileURL(prefix: temporaryFilePrefix)
        var zip = try StreamingZipArchiveWriter(fileURL: archiveURL, limits: .backup)
        BackupArchiveSecurity.applyDataProtection(to: archiveURL)
        var writerFinished = false
        defer {
            if !writerFinished { cleanupIncompleteArchive(&zip, archiveURL: archiveURL) }
        }
        var includedFileCount = 0
        var missingFiles: [String] = []
        var rawFilesBytes = 0
        let totalSteps = estimatedStepCount(from: snapshot)
        var completedSteps = 0
        func failIfCancelled() throws {
            if shouldCancel?() == true || Task.isCancelled {
                throw BackupArchiveError.cancelled
            }
        }
        func reportProgress(_ item: String) {
            completedSteps += 1
            progress?(BackupArchiveProgress(completedSteps: completedSteps, totalSteps: totalSteps, currentItem: item))
        }

        try writeIndexes(
            to: &zip, manifest: manifest, metadata: metadata, checkCancellation: failIfCancelled, reportProgress: reportProgress
        )
        for group in archiveSourceGroups(from: snapshot) {
            try addFiles(
                paths: group.paths, portableNames: names, prefix: group.prefix, displayName: group.displayName, typeKey: group.typeKey,
                fileURLProvider: group.fileURLProvider, sizeProvider: group.sizeProvider, zip: &zip,
                includedFileCount: &includedFileCount, missingFiles: &missingFiles, rawFilesBytes: &rawFilesBytes,
                shouldCancel: failIfCancelled, onStep: reportProgress
            )
        }

        let finishedURL = try finishArchive(&zip, metadataBytes: metadata.count, includedFileCount: includedFileCount,
                                            missingFiles: missingFiles, rawFilesBytes: rawFilesBytes,
                                            shouldCancel: failIfCancelled, onStep: reportProgress)
        writerFinished = true
        return BackupArchive(
            fileURL: finishedURL,
            includedFileCount: includedFileCount,
            missingFiles: missingFiles,
            metadataBytes: metadata.count,
            rawFilesBytes: rawFilesBytes
        )
    }

    private static func writeIndexes(
        to zip: inout StreamingZipArchiveWriter, manifest: Data, metadata: Data,
        checkCancellation failIfCancelled: () throws -> Void, reportProgress: (String) -> Void
    ) throws {
        try failIfCancelled()
        try zip.addFile(path: manifestPath, data: manifest)
        reportProgress(loc("写入备份清单"))
        try failIfCancelled()
        try zip.addFile(path: metadataPath, data: metadata)
        reportProgress(loc("写入数据索引"))
    }

    private static func finishArchive(
        _ zip: inout StreamingZipArchiveWriter, metadataBytes: Int, includedFileCount: Int,
        missingFiles: [String], rawFilesBytes: Int, shouldCancel: () throws -> Void, onStep: (String) -> Void
    ) throws -> URL {
        let readme = makeReadme(
            includedFileCount: includedFileCount,
            missingFiles: missingFiles,
            metadataBytes: metadataBytes,
            rawFilesBytes: rawFilesBytes
        )
        try shouldCancel()
        try zip.addFile(path: readmePath, data: Data(readme.utf8))
        onStep(loc("写入说明文件"))

        let finishedURL = try zip.finish()
        BackupArchiveSecurity.applyDataProtection(to: finishedURL)
        return finishedURL
    }

    private static func cleanupIncompleteArchive(_ zip: inout StreamingZipArchiveWriter, archiveURL: URL) {
        do {
            try zip.close()
        } catch {
            recordBackupArchiveIssue(
                "backup.archive.close_failed",
                fileName: archiveURL.lastPathComponent,
                error: error
            )
        }
        do {
            _ = try FileOps.removeIfExists(
                at: archiveURL,
                context: .init(
                    event: "backup.archive.temp_cleanup",
                    category: .zipArchive,
                    source: "BackupArchiveService.makeArchive"
                )
            )
        } catch {
            recordBackupArchiveIssue(
                "backup.archive.temp_cleanup_failed",
                fileName: archiveURL.lastPathComponent,
                error: error
            )
        }
    }
}

extension BackupArchiveService {
    static func addFiles(
        paths: [String],
        portableNames: [String: String] = [:],
        prefix: String,
        displayName: String,
        typeKey: String,
        fileURLProvider: (String) -> URL,
        sizeProvider: (String) -> Int,
        zip: inout StreamingZipArchiveWriter,
        includedFileCount: inout Int,
        missingFiles: inout [String],
        rawFilesBytes: inout Int,
        shouldCancel: () throws -> Void,
        onStep: (String) -> Void
    ) throws {
        for group in attachmentNameGroups(paths) {
            try shouldCancel()
            let selected = try selectSource(in: group, fileURLProvider: fileURLProvider)
            guard let selected else {
                let fileName = group[0]
                missingFiles.append("\(displayName) \(fileName)")
                recordBackupArchiveIssue(
                    "backup.archive.source_file_missing",
                    fileName: fileName,
                    type: typeKey
                )
                onStep(locFormat("检查%@ %@", displayName, fileName))
                continue
            }
            let (fileName, sourceURL) = selected

            let leaf = portableNames[AttachmentStoragePath.comparisonKey(fileName)] ?? fileName
            do {
                try zip.addFile(path: prefix + leaf, sourceFileURL: sourceURL)
            } catch {
                recordBackupArchiveIssue(
                    "backup.archive.source_file_write_failed",
                    fileName: fileName,
                    path: prefix + fileName,
                    type: typeKey,
                    error: error
                )
                throw error
            }
            includedFileCount += 1
            let estimatedFileSize = max(sizeProvider(fileName), QuickNoteAttachmentStorage.fileSize(at: sourceURL))
            rawFilesBytes += estimatedFileSize
            onStep(locFormat("打包%@ %@", displayName, fileName))
        }
    }

    private static func selectSource(
        in group: [String], fileURLProvider: (String) -> URL
    ) throws -> (name: String, url: URL)? {
        var selected: (name: String, url: URL)?
        for fileName in group {
            try AttachmentStoragePath.validateLeaf(fileName)
            let sourceURL = fileURLProvider(fileName)
            try AttachmentStoragePath.validateFile(sourceURL)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { continue }
            if let selected {
                let first = try FileManager.default.attributesOfItem(atPath: selected.url.path)
                let next = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
                guard let firstDevice = first[.systemNumber] as? NSNumber,
                      let firstInode = first[.systemFileNumber] as? NSNumber,
                      let nextDevice = next[.systemNumber] as? NSNumber,
                      let nextInode = next[.systemFileNumber] as? NSNumber,
                      firstDevice == nextDevice, firstInode == nextInode else {
                    // A case-sensitive volume can contain distinct originals with
                    // aliasing names; never silently discard one of them.
                    throw FileStorageError.unsafeAttachmentPath(fileName)
                }
            } else {
                selected = (fileName, sourceURL)
            }
        }
        return selected
    }

    static func photoFileNames(from snapshot: BackupSnapshot) -> [String] {
        var names = snapshot.dailyLogs.flatMap(\.allPhotoFileNames)
        names.append(contentsOf: snapshot.siteTodos.compactMap(\.rectificationBeforePhotoFileName))
        names.append(contentsOf: snapshot.siteTodos.compactMap(\.rectificationAfterPhotoFileName))
        names.append(contentsOf: snapshot.projects.flatMap { $0.acceptanceRecords.flatMap(\.photoFileNames) })
        return names
    }

    static func quickNoteAttachmentNames(from snapshot: BackupSnapshot) -> [String] {
        snapshot.quickNotes.flatMap { $0.attachments.map(\.fileName) }
            + snapshot.constructionMethods.flatMap(\.attachments).map(\.fileName)
            + snapshot.constructionMethods.flatMap(\.tutorialAttachments).map(\.fileName)
    }

    static func makeReadme(includedFileCount: Int, missingFiles: [String], metadataBytes: Int, rawFilesBytes: Int) -> String {
        [
            locFormat("%@ 备份包", AppBrand.displayName),
            locFormat("生成时间: %@", Formatters.displayNow()),
            locFormat("备份格式: schema %lld", Int64(BackupSnapshot.currentSchemaVersion)),
            locFormat("应用版本: %@ (%@)", AppBrand.appVersion, AppBrand.appBuild),
            locFormat("清单文件: %@", manifestPath),
            locFormat("数据索引: %@", metadataPath),
            locFormat("原文件数量: %lld", Int64(includedFileCount)),
            locFormat("数据索引大小: %@", QuickNoteAttachmentStorage.formattedFileSize(metadataBytes)),
            locFormat("原文件大小: %@", QuickNoteAttachmentStorage.formattedFileSize(rawFilesBytes)),
            locFormat("缺失文件: %lld", Int64(missingFiles.count)),
            "",
            loc("目录:"),
            locFormat("%@ 现场照片和整改照片", photoPrefix),
            locFormat("%@ DWG/DXF/PDF 图纸", drawingPrefix),
            locFormat("%@ 票据和项目资料", documentPrefix),
            locFormat("%@ 随手记媒体与工艺教程附件", quickNotePrefix),
            "",
            missingFiles.isEmpty ? loc("未发现缺失原文件。") : loc("缺失原文件:") + "\n" + missingFiles.joined(separator: "\n")
        ].joined(separator: "\n")
    }
}

private extension BackupArchiveService {
    struct ArchiveSourceGroup {
        let paths: [String]
        let prefix: String
        let displayName: String
        let typeKey: String
        let fileURLProvider: (String) -> URL
        let sizeProvider: (String) -> Int
    }

    static func archiveSourceGroups(from snapshot: BackupSnapshot) -> [ArchiveSourceGroup] {
        [
            ArchiveSourceGroup(
                paths: photoFileNames(from: snapshot),
                prefix: photoPrefix,
                displayName: loc("照片"),
                typeKey: "photos",
                fileURLProvider: PhotoStorage.fileURL(for:),
                sizeProvider: PhotoStorage.fileSize(for:)
            ),
            ArchiveSourceGroup(
                paths: snapshot.projectDrawings.map(\.fileName),
                prefix: drawingPrefix,
                displayName: loc("图纸"),
                typeKey: "drawings",
                fileURLProvider: DrawingStorage.fileURL(for:),
                sizeProvider: DrawingStorage.fileSize(for:)
            ),
            ArchiveSourceGroup(
                paths: snapshot.projectDocuments.map(\.fileName),
                prefix: documentPrefix,
                displayName: loc("项目资料"),
                typeKey: "project-documents",
                fileURLProvider: ProjectDocumentStorage.fileURL(for:),
                sizeProvider: ProjectDocumentStorage.fileSize(for:)
            ),
            ArchiveSourceGroup(
                paths: quickNoteAttachmentNames(from: snapshot),
                prefix: quickNotePrefix,
                displayName: loc("随手记/工艺附件"),
                typeKey: "quick-note-attachments",
                fileURLProvider: QuickNoteAttachmentStorage.fileURL(for:),
                sizeProvider: QuickNoteAttachmentStorage.fileSize(for:)
            )
        ]
    }
}

extension BackupArchiveService {
    // Keep the original local leaf for reading. ZIP and metadata must agree on a portable name.
    static func portableAttachmentNames(in snapshot: BackupSnapshot) -> [String: String] {
        let paths = archiveSourceGroups(from: snapshot).flatMap(\.paths)
        guard paths.contains(where: { $0.contains(":") }) else { return [:] }
        var taken = Set(paths.map { AttachmentStoragePath.comparisonKey($0) })
        var names: [String: String] = [:]
        for path in paths where path.contains(":") {
            let key = AttachmentStoragePath.comparisonKey(path)
            guard names[key] == nil else { continue }
            let safe = path.replacingOccurrences(of: ":", with: "_")
            var candidate = safe
            while !taken.insert(AttachmentStoragePath.comparisonKey(candidate)).inserted {
                let ext = (safe as NSString).pathExtension
                candidate = UUID().uuidString + (ext.isEmpty || ext.utf8.count > 32 ? "" : "." + ext)
            }
            names[key] = candidate
        }
        return names
    }
}

extension BackupSnapshot {
    mutating func mapArchiveFileNames(_ mapping: [String: String]) {
        func name(_ original: String) -> String {
            mapping[AttachmentStoragePath.comparisonKey(original)] ?? original
        }
        func remap(_ attachment: QuickNoteAttachment) -> QuickNoteAttachment {
            var copy = attachment
            copy.fileName = name(copy.fileName)
            return copy
        }
        for i in dailyLogs.indices {
            dailyLogs[i].photoFileName = dailyLogs[i].photoFileName.map(name)
            for j in dailyLogs[i].photos.indices {
                let leaf = dailyLogs[i].photos[j].fileName
                dailyLogs[i].photos[j].fileName = name(leaf)
            }
        }
        for i in siteTodos.indices {
            siteTodos[i].rectificationBeforePhotoFileName = siteTodos[i].rectificationBeforePhotoFileName.map(name)
            siteTodos[i].rectificationAfterPhotoFileName = siteTodos[i].rectificationAfterPhotoFileName.map(name)
        }
        for i in projects.indices {
            for j in projects[i].acceptanceRecords.indices {
                projects[i].acceptanceRecords[j].photoFileNames =
                    projects[i].acceptanceRecords[j].photoFileNames.map(name)
            }
        }
        for i in projectDrawings.indices { projectDrawings[i].fileName = name(projectDrawings[i].fileName) }
        for i in projectDocuments.indices { projectDocuments[i].fileName = name(projectDocuments[i].fileName) }
        for i in quickNotes.indices { quickNotes[i].attachments = quickNotes[i].attachments.map(remap) }
        for i in constructionMethods.indices {
            constructionMethods[i].attachments = constructionMethods[i].attachments.map(remap)
            constructionMethods[i].tutorialAttachments = constructionMethods[i].tutorialAttachments.map(remap)
        }
    }
}
