import Foundation

struct ProjectHandoffSummary: Equatable, Sendable {
    let projectID: UUID
    let projectName: String
    let recordCount: Int
    let attachmentCount: Int
    let existsLocally: Bool
    let localProjectName: String?
}

enum ProjectHandoffPackageError: LocalizedError {
    case projectNotFound
    case missingOriginals(count: Int, examples: [String])

    var errorDescription: String? {
        switch self {
        case .projectNotFound:
            return AppLocalization.string("handoff.error.projectNotFound")
        case let .missingOriginals(count, examples):
            return String(
                format: AppLocalization.string("handoff.error.missingFilesFormat"),
                Int64(count), examples.joined(separator: "\n")
            )
        }
    }
}

enum ProjectHandoffPackageService {
    static func makeProjectSnapshot(projectID: UUID, from full: BackupSnapshot) -> BackupSnapshot? {
        guard let project = full.projects.first(where: { $0.id == projectID }) else { return nil }
        let logs = full.dailyLogs.filter { $0.projectId == projectID }
        let todos = full.siteTodos.filter { $0.projectId == projectID }
        let documents = full.projectDocuments.filter { $0.projectId == projectID }
        let contacts = slicedContacts(from: full.projectContacts, projectID: projectID)
        let methods = referencedMethods(from: full.constructionMethods, logs: logs, todos: todos, documents: documents)

        var sliced = BackupSnapshot(
            schemaVersion: full.schemaVersion,
            appVersion: full.appVersion,
            appBuild: full.appBuild,
            backupCreatedAt: full.backupCreatedAt,
            materialItems: full.materialItems.filter { $0.projectId == projectID },
            quoteItems: full.quoteItems.filter { $0.projectId == projectID },
            laborRecords: full.laborRecords.filter { $0.projectId == projectID },
            projects: [project],
            dailyLogs: logs,
            historyRecords: full.historyRecords.filter { $0.projectId == projectID },
            progressTasks: full.progressTasks.filter { $0.projectId == projectID },
            siteTodos: todos,
            projectDrawings: full.projectDrawings.filter { $0.projectId == projectID },
            projectContacts: contacts,
            projectFinancialRecords: full.projectFinancialRecords.filter { $0.projectId == projectID },
            projectDocuments: documents,
            quickNotes: full.quickNotes.filter { $0.projectId == projectID },
            projectWarehouseMovements: full.projectWarehouseMovements.filter { $0.projectId == projectID },
            templates: [],
            materialPriceEntries: [],
            materialSheetDrafts: full.materialSheetDrafts.filter { $0.projectId == projectID }.map { $0.removingPrivateLibraryIDs() },
            supplierProfiles: [],
            constructionMethods: methods,
            photoFiles: full.photoFiles,
            drawingFiles: full.drawingFiles,
            documentFiles: full.documentFiles,
            quickNoteAttachmentFiles: full.quickNoteAttachmentFiles
        )
        sanitizeCrossReferences(in: &sliced, projectID: projectID)
        filterEmbeddedFiles(in: &sliced)
        return sliced
    }

    static func inspectHandoffSummary(
        preview: BackupImportPreview,
        localProjects: [Project]
    ) -> ProjectHandoffSummary? {
        guard preview.manifest.scope == .partial,
              preview.snapshot.projects.count == 1,
              let project = preview.snapshot.projects.first else {
            return nil
        }
        let snapshot = preview.snapshot
        let counts: [Int] = [
            snapshot.materialItems.count,
            snapshot.quoteItems.count,
            snapshot.laborRecords.count,
            snapshot.dailyLogs.count,
            snapshot.progressTasks.count,
            snapshot.siteTodos.count,
            snapshot.projectDrawings.count,
            snapshot.projectContacts.count,
            snapshot.projectFinancialRecords.count,
            snapshot.projectDocuments.count,
            snapshot.quickNotes.count,
            snapshot.projectWarehouseMovements.count,
            snapshot.materialSheetDrafts.count,
            project.paymentPlans.count,
            project.changeOrders.count,
            project.acceptanceRecords.count
        ]
        let recordCount = counts.reduce(0, +)
        let localMatch = localProjects.first(where: { $0.id == project.id })
        return ProjectHandoffSummary(
            projectID: project.id,
            projectName: project.name,
            recordCount: recordCount,
            attachmentCount: preview.incomingFiles.totalCount,
            existsLocally: localMatch != nil,
            localProjectName: localMatch?.name
        )
    }

    static func suggestedFileName(projectName: String, date: Date = Date()) -> String {
        let safeName = ReportBuilder.safeZipName(projectName, fallback: "project")
        return String(
            format: AppLocalization.string("handoff.export.filenameFormat"),
            safeName,
            Formatters.date.string(from: date)
        )
    }
}

extension ProjectHandoffPackageService {
    @MainActor
    static func exportArchive(
        projectID: UUID,
        projectName: String,
        store: DataStore,
        progress: @escaping @Sendable (BackupArchiveProgress) -> Void,
        shouldCancel: @escaping @Sendable () -> Bool
    ) async throws -> BackupExportOutcome {
        try await store.withBackupExport {
            let fullSnapshot = store.makeSnapshot(includePhotoFiles: false)
            guard let sliced = makeProjectSnapshot(projectID: projectID, from: fullSnapshot) else {
                throw ProjectHandoffPackageError.projectNotFound
            }
            let archive = try await buildValidatedHandoffArchive(
                sliced: sliced,
                projectID: projectID,
                progress: progress,
                shouldCancel: shouldCancel
            )
            let archiveTotalBytes = archive.totalBytes
            let preparedURL = try ExportFileURLPreparer.prepareTemporaryArchive(
                archive.fileURL,
                suggestedFileName: suggestedFileName(projectName: projectName)
            )
            if shouldCancel() || Task.isCancelled {
                ExportFileURLPreparer.cleanup(fileURL: preparedURL)
                throw BackupArchiveError.cancelled
            }
            let formattedSize = QuickNoteAttachmentStorage.formattedFileSize(archiveTotalBytes)
            let summary = String(
                format: AppLocalization.string("handoff.export.summaryFormat"),
                Int64(archive.includedFileCount),
                formattedSize
            )
            return BackupExportOutcome(
                preparedFileURL: preparedURL,
                summary: summary,
                verifiedComplete: archive.missingFiles.isEmpty
            )
        }
    }

    private static func buildValidatedHandoffArchive(
        sliced: BackupSnapshot,
        projectID: UUID,
        progress: @escaping @Sendable (BackupArchiveProgress) -> Void,
        shouldCancel: @escaping @Sendable () -> Bool
    ) async throws -> BackupArchive {
        try await FileIOTaskRunner.runWithRelay(
            priority: .userInitiated,
            logContext: .init(
                event: "project.handoff_export",
                source: "ProjectHandoffPackageService.exportArchive",
                category: .zipArchive,
                details: ["project_id": projectID.uuidString]
            )
        ) { relay in
            let result = try BackupArchiveService.makeArchive(
                from: sliced,
                progress: progress,
                shouldCancel: { shouldCancel() || relay.isCancelled() || Task.isCancelled },
                temporaryFilePrefix: "project-handoff",
                cloudBackupScope: .partial
            )
            do {
                if shouldCancel() || relay.isCancelled() || Task.isCancelled {
                    throw BackupArchiveError.cancelled
                }
                // The shared ZIP writer permits partial backups. A handoff must include every referenced original.
                guard result.missingFiles.isEmpty else {
                    throw ProjectHandoffPackageError.missingOriginals(
                        count: result.missingFiles.count, examples: Array(result.missingFiles.prefix(3))
                    )
                }
                _ = try BackupArchiveService.validateArchive(at: result.fileURL)
                return result
            } catch {
                ExportFileURLPreparer.cleanup(fileURL: result.fileURL)
                throw error
            }
        }
    }
}

private extension ProjectHandoffPackageService {
    static func slicedContacts(from contacts: [ProjectContact], projectID: UUID) -> [ProjectContact] {
        contacts.compactMap { contact in
            guard contact.projectId == projectID || contact.relatedProjectIds.contains(projectID) else { return nil }
            var copy = contact
            copy.projectId = projectID
            copy.relatedProjectIds = []
            return copy
        }
    }

    static func referencedMethods(
        from methods: [ConstructionMethod],
        logs: [DailyLog],
        todos: [SiteTodo],
        documents: [ProjectDocument]
    ) -> [ConstructionMethod] {
        var ids = Set<UUID>()
        ids.formUnion(logs.flatMap(\.linkedConstructionMethodIDs))
        ids.formUnion(todos.flatMap(\.linkedConstructionMethodIDs))
        ids.formUnion(documents.flatMap(\.linkedConstructionMethodIDs))
        return methods.filter { ids.contains($0.id) }
    }

    static func sanitizeCrossReferences(in snapshot: inout BackupSnapshot, projectID: UUID) {
        let drawingIDs = Set(snapshot.projectDrawings.map(\.id))
        let documentIDs = Set(snapshot.projectDocuments.map(\.id))
        let todoIDs = Set(snapshot.siteTodos.map(\.id))
        let methodIDs = Set(snapshot.constructionMethods.map(\.id))
        sanitizeDrawingsAndFieldItems(
            in: &snapshot, drawingIDs: drawingIDs, documentIDs: documentIDs,
            todoIDs: todoIDs, methodIDs: methodIDs
        )
        sanitizeFinanceAndProjectItems(
            in: &snapshot, projectID: projectID, documentIDs: documentIDs, methodIDs: methodIDs
        )
    }

    static func sanitizeDrawingsAndFieldItems(
        in snapshot: inout BackupSnapshot,
        drawingIDs: Set<UUID>,
        documentIDs: Set<UUID>,
        todoIDs: Set<UUID>,
        methodIDs: Set<UUID>
    ) {
        let logIDs = Set(snapshot.dailyLogs.map(\.id))
        for idx in snapshot.projectDrawings.indices {
            var drawing = snapshot.projectDrawings[idx]
            drawing.linkedTodoIDs = drawing.linkedTodoIDs.filter(todoIDs.contains)
            drawing.linkedLogIDs = drawing.linkedLogIDs.filter(logIDs.contains)
            drawing.linkedDocumentIDs = drawing.linkedDocumentIDs.filter(documentIDs.contains)
            if var cad = drawing.cadWorkspace {
                cad.references = cad.references?.filter { drawingIDs.contains($0.value) }
                cad.materialLinks = nil
                drawing.cadWorkspace = cad
            }
            drawing.pdfWorkspace = drawing.pdfWorkspace?.pruned(validTodoIDs: todoIDs)
            snapshot.projectDrawings[idx] = drawing
        }
        for idx in snapshot.siteTodos.indices {
            var todo = snapshot.siteTodos[idx]
            if let anchor = todo.cadAnchor, !drawingIDs.contains(anchor.drawingID) {
                todo.cadAnchor = nil
            }
            todo.linkedConstructionMethodIDs = todo.linkedConstructionMethodIDs.filter(methodIDs.contains)
            snapshot.siteTodos[idx] = todo
        }
        for idx in snapshot.dailyLogs.indices {
            var log = snapshot.dailyLogs[idx]
            log.linkedConstructionMethodIDs = log.linkedConstructionMethodIDs.filter(methodIDs.contains)
            snapshot.dailyLogs[idx] = log
        }
    }

    static func sanitizeFinanceAndProjectItems(
        in snapshot: inout BackupSnapshot,
        projectID: UUID,
        documentIDs: Set<UUID>,
        methodIDs: Set<UUID>
    ) {
        let materialIDs = Set(snapshot.materialItems.map(\.id))
        let laborIDs = Set(snapshot.laborRecords.map(\.id))
        let financialIDs = Set(snapshot.projectFinancialRecords.map(\.id))

        for idx in snapshot.projectFinancialRecords.indices {
            var record = snapshot.projectFinancialRecords[idx]
            record.linkedDocumentIds = record.linkedDocumentIds.filter(documentIDs.contains)
            if var origin = record.origin {
                if let matID = origin.materialItemID, !materialIDs.contains(matID) {
                    origin.materialItemID = nil
                }
                if let ids = origin.laborRecordIDs {
                    let retained = ids.filter(laborIDs.contains)
                    origin.laborRecordIDs = retained.isEmpty ? nil : retained
                }
                record.origin = origin
            }
            snapshot.projectFinancialRecords[idx] = record
        }
        for idx in snapshot.laborRecords.indices {
            var labor = snapshot.laborRecords[idx]
            if let finID = labor.linkedFinancialRecordID, !financialIDs.contains(finID) {
                labor.linkedFinancialRecordID = nil
            }
            snapshot.laborRecords[idx] = labor
        }
        for idx in snapshot.projectWarehouseMovements.indices {
            var movement = snapshot.projectWarehouseMovements[idx]
            movement.linkedDocumentIds = movement.linkedDocumentIds.filter(documentIDs.contains)
            snapshot.projectWarehouseMovements[idx] = movement
        }
        sanitizeDocumentsAndNestedProjectRecords(
            in: &snapshot, projectID: projectID, financialIDs: financialIDs,
            documentIDs: documentIDs, methodIDs: methodIDs
        )
    }

    static func sanitizeDocumentsAndNestedProjectRecords(
        in snapshot: inout BackupSnapshot,
        projectID: UUID,
        financialIDs: Set<UUID>,
        documentIDs: Set<UUID>,
        methodIDs: Set<UUID>
    ) {
        for idx in snapshot.projectDocuments.indices {
            var doc = snapshot.projectDocuments[idx]
            if let finID = doc.linkedFinancialRecordId, !financialIDs.contains(finID) {
                doc.linkedFinancialRecordId = nil
            }
            if let repID = doc.replacesDocumentId, !documentIDs.contains(repID) {
                doc.replacesDocumentId = nil
            }
            if let repByID = doc.replacedByDocumentId, !documentIDs.contains(repByID) {
                doc.replacedByDocumentId = nil
            }
            doc.linkedConstructionMethodIDs = doc.linkedConstructionMethodIDs.filter(methodIDs.contains)
            snapshot.projectDocuments[idx] = doc
        }
        for idx in snapshot.projects.indices where snapshot.projects[idx].id == projectID {
            var project = snapshot.projects[idx]
            for orderIdx in project.changeOrders.indices {
                project.changeOrders[orderIdx].documentIDs =
                    project.changeOrders[orderIdx].documentIDs.filter(documentIDs.contains)
            }
            for accIdx in project.acceptanceRecords.indices {
                if let docID = project.acceptanceRecords[accIdx].archivedDocumentID, !documentIDs.contains(docID) {
                    project.acceptanceRecords[accIdx].archivedDocumentID = nil
                }
            }
            snapshot.projects[idx] = project
        }
        let validInstallmentIDs = Set(
            snapshot.projects.filter { $0.id == projectID }.flatMap { $0.paymentPlans.flatMap { $0.installments.map(\.id) } }
        )
        for idx in snapshot.progressTasks.indices {
            var task = snapshot.progressTasks[idx]
            if let instID = task.linkedPaymentInstallmentID, !validInstallmentIDs.contains(instID) {
                task.linkedPaymentInstallmentID = nil
            }
            snapshot.progressTasks[idx] = task
        }
    }

    static func filterEmbeddedFiles(in snapshot: inout BackupSnapshot) {
        let photoNames = Set(BackupArchiveService.photoFileNames(from: snapshot).filter { !$0.isEmpty })
        let drawingNames = Set(snapshot.projectDrawings.map(\.fileName).filter { !$0.isEmpty })
        let documentNames = Set(snapshot.projectDocuments.map(\.fileName).filter { !$0.isEmpty })
        let attachmentNames = Set(BackupArchiveService.quickNoteAttachmentNames(from: snapshot).filter { !$0.isEmpty })
        snapshot.photoFiles = snapshot.photoFiles.filter { photoNames.contains($0.fileName) }
        snapshot.drawingFiles = snapshot.drawingFiles.filter { drawingNames.contains($0.fileName) }
        snapshot.documentFiles = snapshot.documentFiles.filter { documentNames.contains($0.fileName) }
        snapshot.quickNoteAttachmentFiles = snapshot.quickNoteAttachmentFiles.filter { attachmentNames.contains($0.fileName) }
    }
}
