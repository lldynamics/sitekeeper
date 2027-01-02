import Foundation

extension BackupImportCoordinator {
    static func plannedRestoreFiles(
        from preview: BackupImportPreview,
        previous: BackupSnapshot,
        mode: ImportMode
    ) throws -> BackupFileImpactSummary {
        let preparation = try prepareImport(
            importedSnapshot: preview.snapshot,
            previousSnapshot: previous,
            overwritesExistingFiles: mode == .overwrite
        )
        return preparation.restorePolicy.plannedFiles(from: preview.incomingFiles)
    }

    struct MergeImportPreparation: Sendable {
        var snapshot: BackupSnapshot
        var restorePolicy: BackupEmbeddedFileRestorePolicy
    }

    private struct MergeFileNameResolver {
        private(set) var destinations: [String: String] = [:]
        private var sourceDestinations: [String: String] = [:]
        private var reservedDestinations = Set<String>()
        let existingNames: [String: [String]]
        let referencedNames: [String: [String]]
        let overwritesExistingFiles: Bool
        let exists: (String) -> Bool

        init(
            existingNames: [String],
            referencedNames: Set<String>,
            overwritesExistingFiles: Bool,
            exists: @escaping (String) -> Bool
        ) {
            self.existingNames = Dictionary(grouping: existingNames, by: AttachmentStoragePath.comparisonKey)
            self.referencedNames = Dictionary(grouping: referencedNames, by: AttachmentStoragePath.comparisonKey)
            self.overwritesExistingFiles = overwritesExistingFiles
            self.exists = exists
        }

        mutating func restoreMissingReference(_ source: String, key: String) {
            guard sourceDestinations[key] == nil,
                  existingNames[key] == nil,
                  let references = referencedNames[key], references.count == 1,
                  let destination = references.first, !exists(destination) else { return }
            recordDestination(destination, for: source, key: key)
        }

        mutating func resolve(_ sourceFileName: String) throws -> String {
            guard !sourceFileName.isEmpty else { return sourceFileName }
            let key = AttachmentStoragePath.comparisonKey(sourceFileName)
            if let destination = sourceDestinations[key] {
                destinations[sourceFileName] = destination
                return destination
            }

            let matches = existingNames[key] ?? []
            let destination: String
            if overwritesExistingFiles {
                // An ambiguous existing family cannot safely choose an overwrite target.
                guard matches.count <= 1 else { throw FileStorageError.unsafeAttachmentPath(sourceFileName) }
                destination = matches.first ?? sourceFileName
            } else if matches.isEmpty, referencedNames[key] == nil,
                      !exists(sourceFileName), !reservedDestinations.contains(key) {
                destination = sourceFileName
            } else {
                destination = makeAvailableFileName(basedOn: sourceFileName)
            }
            recordDestination(destination, for: sourceFileName, key: key)
            return destination
        }

        private mutating func recordDestination(_ destination: String, for source: String, key: String) {
            destinations[source] = destination
            sourceDestinations[key] = destination
            reservedDestinations.insert(AttachmentStoragePath.comparisonKey(destination))
        }

        private mutating func makeAvailableFileName(basedOn sourceFileName: String) -> String {
            let fileExtension = URL(fileURLWithPath: sourceFileName).pathExtension
            while true {
                var candidate = "backup-merge-\(UUID().uuidString)"
                if !fileExtension.isEmpty {
                    candidate += ".\(fileExtension)"
                }
                let key = AttachmentStoragePath.comparisonKey(candidate)
                if existingNames[key] == nil, referencedNames[key] == nil,
                   !exists(candidate), !reservedDestinations.contains(key) {
                    return candidate
                }
            }
        }
    }

    static func prepareImport(
        importedSnapshot: BackupSnapshot,
        previousSnapshot: BackupSnapshot,
        overwritesExistingFiles: Bool
    ) throws -> MergeImportPreparation {
        var snapshot = importedSnapshot
        guard hasValidAcceptanceDocuments(snapshot, mergingInto: overwritesExistingFiles ? nil : previousSnapshot) else {
            throw BackupArchiveError.invalidBackup
        }
        var photoResolver = MergeFileNameResolver(
            existingNames: try storedNames(PhotoStorage.fileURL(for:)),
            referencedNames: photoFileNames(in: previousSnapshot),
            overwritesExistingFiles: overwritesExistingFiles, exists: PhotoStorage.exists(fileName:)
        )
        var drawingResolver = MergeFileNameResolver(
            existingNames: try storedNames(DrawingStorage.fileURL(for:)),
            referencedNames: Set(previousSnapshot.projectDrawings.map(\.fileName).filter { !$0.isEmpty }),
            overwritesExistingFiles: overwritesExistingFiles, exists: DrawingStorage.exists(fileName:)
        )
        var documentResolver = MergeFileNameResolver(
            existingNames: try storedNames(ProjectDocumentStorage.fileURL(for:)),
            referencedNames: Set(previousSnapshot.projectDocuments.map(\.fileName).filter { !$0.isEmpty }),
            overwritesExistingFiles: overwritesExistingFiles, exists: ProjectDocumentStorage.exists(fileName:)
        )
        var attachmentResolver = MergeFileNameResolver(
            existingNames: try storedNames(QuickNoteAttachmentStorage.fileURL(for:)),
            referencedNames: quickNoteAttachmentFileNames(in: previousSnapshot),
            overwritesExistingFiles: overwritesExistingFiles, exists: QuickNoteAttachmentStorage.exists(fileName:)
        )

        if !overwritesExistingFiles {
            reserveSharedReferences(
                snapshot, previous: previousSnapshot, photos: &photoResolver, drawings: &drawingResolver,
                documents: &documentResolver, attachments: &attachmentResolver
            )
        }

        try resolvePhotoReferences(in: &snapshot, previous: previousSnapshot, overwritesExistingFiles: overwritesExistingFiles, resolver: &photoResolver)

        try resolveProjectFiles(
            in: &snapshot, previousSnapshot: previousSnapshot, overwritesExistingFiles: overwritesExistingFiles,
            drawingResolver: &drawingResolver, documentResolver: &documentResolver
        )

        try resolveNoteAttachments(
            in: &snapshot, previousSnapshot: previousSnapshot,
            overwritesExistingFiles: overwritesExistingFiles, attachmentResolver: &attachmentResolver
        )

        return MergeImportPreparation(
            snapshot: snapshot,
            restorePolicy: .mapped(
                photoFileDestinations: photoResolver.destinations,
                drawingFileDestinations: drawingResolver.destinations,
                documentFileDestinations: documentResolver.destinations,
                quickNoteAttachmentFileDestinations: attachmentResolver.destinations,
                overwritesExistingFiles: overwritesExistingFiles
            )
        )
    }

    private static func resolveNoteAttachments(
        in snapshot: inout BackupSnapshot, previousSnapshot: BackupSnapshot,
        overwritesExistingFiles: Bool, attachmentResolver: inout MergeFileNameResolver
    ) throws {
        let existingQuickNoteIDs = Set(previousSnapshot.quickNotes.map(\.id))
        for index in snapshot.quickNotes.indices where overwritesExistingFiles || !existingQuickNoteIDs.contains(snapshot.quickNotes[index].id) {
            for attachmentIndex in snapshot.quickNotes[index].attachments.indices {
                snapshot.quickNotes[index].attachments[attachmentIndex].fileName = try attachmentResolver.resolve(
                    snapshot.quickNotes[index].attachments[attachmentIndex].fileName
                )
            }
        }

        let existingMethodIDs = Set(previousSnapshot.constructionMethods.map(\.id))
        for index in snapshot.constructionMethods.indices where overwritesExistingFiles || !existingMethodIDs.contains(snapshot.constructionMethods[index].id) {
            for attachmentIndex in snapshot.constructionMethods[index].attachments.indices {
                snapshot.constructionMethods[index].attachments[attachmentIndex].fileName = try attachmentResolver.resolve(
                    snapshot.constructionMethods[index].attachments[attachmentIndex].fileName
                )
            }
            for attachmentIndex in snapshot.constructionMethods[index].tutorialAttachments.indices {
                snapshot.constructionMethods[index].tutorialAttachments[attachmentIndex].fileName = try attachmentResolver.resolve(
                    snapshot.constructionMethods[index].tutorialAttachments[attachmentIndex].fileName
                )
            }
        }
    }

    private static func resolveProjectFiles(
        in snapshot: inout BackupSnapshot, previousSnapshot: BackupSnapshot, overwritesExistingFiles: Bool,
        drawingResolver: inout MergeFileNameResolver, documentResolver: inout MergeFileNameResolver
    ) throws {
        let existingDrawingIDs = Set(previousSnapshot.projectDrawings.map(\.id))
        for index in snapshot.projectDrawings.indices where overwritesExistingFiles || !existingDrawingIDs.contains(snapshot.projectDrawings[index].id) {
            snapshot.projectDrawings[index].fileName = try drawingResolver.resolve(snapshot.projectDrawings[index].fileName)
        }

        let existingDocumentIDs = Set(previousSnapshot.projectDocuments.map(\.id))
        for index in snapshot.projectDocuments.indices where overwritesExistingFiles || !existingDocumentIDs.contains(snapshot.projectDocuments[index].id) {
            snapshot.projectDocuments[index].fileName = try documentResolver.resolve(snapshot.projectDocuments[index].fileName)
        }
    }

    private static func reserveSharedReferences(
        _ incoming: BackupSnapshot, previous: BackupSnapshot,
        photos: inout MergeFileNameResolver, drawings: inout MergeFileNameResolver,
        documents: inout MergeFileNameResolver, attachments: inout MergeFileNameResolver
    ) {
        // Only a record with the same owner may repair a missing local original.
        restoreSharedReferences(incoming.dailyLogs, previous: previous.dailyLogs, owner: \.projectId,
                                names: \.allPhotoFileNames, resolver: &photos)
        restoreSharedReferences(incoming.siteTodos, previous: previous.siteTodos, owner: \.projectId,
                                names: todoPhotoNames, resolver: &photos)
        restoreSharedAcceptancePhotos(incoming.projects, previous: previous.projects, resolver: &photos)
        restoreSharedReferences(incoming.projectDrawings, previous: previous.projectDrawings, owner: { $0.projectId },
                                names: { [$0.fileName] }, resolver: &drawings)
        restoreSharedReferences(incoming.projectDocuments, previous: previous.projectDocuments, owner: { $0.projectId },
                                names: { [$0.fileName] }, resolver: &documents)
        restoreSharedReferences(incoming.quickNotes, previous: previous.quickNotes, owner: \.projectId,
                                names: { $0.attachments.map(\.fileName) }, resolver: &attachments)
        restoreSharedReferences(incoming.constructionMethods, previous: previous.constructionMethods, owner: { _ in nil },
                                names: { ($0.attachments + $0.tutorialAttachments).map(\.fileName) }, resolver: &attachments)
    }

    private static func restoreSharedReferences<Record: Identifiable>(
        _ imported: [Record],
        previous: [Record],
        owner: (Record) -> UUID?,
        names: (Record) -> [String],
        resolver: inout MergeFileNameResolver
    ) {
        let previousByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in imported {
            guard let local = previousByID[record.id], owner(local) == owner(record) else { continue }
            let localKeys = Set(names(local).filter { !$0.isEmpty }.map(AttachmentStoragePath.comparisonKey))
            for source in names(record) where !source.isEmpty {
                let key = AttachmentStoragePath.comparisonKey(source)
                if localKeys.contains(key) {
                    resolver.restoreMissingReference(source, key: key)
                }
            }
        }
    }

    private static func todoPhotoNames(_ todo: SiteTodo) -> [String] {
        [todo.rectificationBeforePhotoFileName, todo.rectificationAfterPhotoFileName].compactMap { $0 }
    }

    private static func restoreSharedAcceptancePhotos(
        _ projects: [Project], previous: [Project], resolver: inout MergeFileNameResolver
    ) {
        // An acceptance ID is unique within its own project, not across all projects.
        let localByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for project in projects {
            guard let local = localByID[project.id] else { continue }
            restoreSharedReferences(
                project.acceptanceRecords, previous: local.acceptanceRecords, owner: { _ in project.id },
                names: \.photoFileNames, resolver: &resolver
            )
        }
    }

    static func hasValidAcceptanceDocuments(
        _ incoming: BackupSnapshot, mergingInto previous: BackupSnapshot? = nil
    ) -> Bool {
        let localIDs = Set(previous?.projects.map(\.id) ?? [])
        let owners = Dictionary(incoming.projectDocuments.map { ($0.id, $0.projectId) }, uniquingKeysWith: { first, _ in first })
        let localOwners = Dictionary(previous?.projectDocuments.map { ($0.id, $0.projectId) } ?? [], uniquingKeysWith: { first, _ in first })
        // Merges retain existing projects verbatim. A new project must bring
        // its own document row, and a local ID collision must not change its owner.
        for project in incoming.projects where !localIDs.contains(project.id) {
            for record in project.acceptanceRecords {
                guard let id = record.archivedDocumentID else { continue }
                guard owners[id] == project.id else { return false }
                if let localOwner = localOwners[id], localOwner != project.id { return false }
            }
        }
        return true
    }

    private static func storedNames(_ fileURL: (String) -> URL) throws -> [String] {
        let probe = fileURL(".backup-name-probe-\(UUID().uuidString)")
        guard probe.isFileURL else { throw FileStorageError.unsafeAttachmentPath(probe.lastPathComponent) }
        let directory = probe.deletingLastPathComponent()
        try AttachmentStoragePath.validateDirectory(directory)
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private static func resolvePhotoReferences(in snapshot: inout BackupSnapshot, previous previousSnapshot: BackupSnapshot, overwritesExistingFiles: Bool, resolver: inout MergeFileNameResolver) throws {
        try resolveAcceptancePhotos(in: &snapshot, previous: previousSnapshot, overwriting: overwritesExistingFiles, resolver: &resolver)
        let existingDailyLogIDs = Set(previousSnapshot.dailyLogs.map(\.id))
        for index in snapshot.dailyLogs.indices where overwritesExistingFiles || !existingDailyLogIDs.contains(snapshot.dailyLogs[index].id) {
            if let fileName = snapshot.dailyLogs[index].photoFileName {
                snapshot.dailyLogs[index].photoFileName = try resolver.resolve(fileName)
            }
            for photoIndex in snapshot.dailyLogs[index].photos.indices {
                snapshot.dailyLogs[index].photos[photoIndex].fileName = try resolver.resolve(
                    snapshot.dailyLogs[index].photos[photoIndex].fileName
                )
            }
        }

        let existingTodoIDs = Set(previousSnapshot.siteTodos.map(\.id))
        for index in snapshot.siteTodos.indices where overwritesExistingFiles || !existingTodoIDs.contains(snapshot.siteTodos[index].id) {
            if let fileName = snapshot.siteTodos[index].rectificationBeforePhotoFileName {
                snapshot.siteTodos[index].rectificationBeforePhotoFileName = try resolver.resolve(fileName)
            }
            if let fileName = snapshot.siteTodos[index].rectificationAfterPhotoFileName {
                snapshot.siteTodos[index].rectificationAfterPhotoFileName = try resolver.resolve(fileName)
            }
        }
    }

    private static func resolveAcceptancePhotos(
        in snapshot: inout BackupSnapshot, previous: BackupSnapshot,
        overwriting: Bool, resolver: inout MergeFileNameResolver
    ) throws {
        // mergeProjectsByID keeps the entire local project, including its nested records.
        let existing = Set(previous.projects.map(\.id))
        for index in snapshot.projects.indices where overwriting || !existing.contains(snapshot.projects[index].id) {
            for record in snapshot.projects[index].acceptanceRecords.indices {
                let names = snapshot.projects[index].acceptanceRecords[record].photoFileNames
                snapshot.projects[index].acceptanceRecords[record].photoFileNames = try names.map { try resolver.resolve($0) }
            }
        }
    }
}
