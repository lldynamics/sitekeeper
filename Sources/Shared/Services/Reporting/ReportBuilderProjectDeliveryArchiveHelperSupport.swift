import Foundation

extension ReportBuilder {
    static func currentProjectPackageDrawings(_ drawings: [ProjectDrawing]) -> [ProjectDrawing] {
        projectPackageSortedDrawings(drawings.filter(\.isCurrentVersion))
    }

    static func projectPackageSortedDrawings(_ drawings: [ProjectDrawing]) -> [ProjectDrawing] {
        drawings.sorted { lhs, rhs in
            let lhsKey = [
                lhs.discipline,
                lhs.floorArea,
                lhs.drawingNumber,
                drawingDisplayName(lhs),
                lhs.version,
                lhs.fileName
            ].joined(separator: "\u{1F}")
            let rhsKey = [
                rhs.discipline,
                rhs.floorArea,
                rhs.drawingNumber,
                drawingDisplayName(rhs),
                rhs.version,
                rhs.fileName
            ].joined(separator: "\u{1F}")
            return lhsKey.localizedStandardCompare(rhsKey) == .orderedAscending
        }
    }

    static func projectPackageMissingDrawingEntries(_ drawings: [ProjectDrawing]) -> [String] {
        projectPackageSortedDrawings(drawings).compactMap { drawing in
            DrawingStorage.exists(fileName: drawing.fileName) ? nil : drawingDisplayName(drawing)
        }
    }

    static func projectPackageOpenDrawingIssueRows(
        drawings: [ProjectDrawing],
        todos: [SiteTodo]
    ) -> [ProjectDrawingOpenIssueRow] {
        let todosByID = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return projectPackageSortedDrawings(drawings).compactMap { drawing in
            let openTodos = drawing.linkedTodoIDs.compactMap { todosByID[$0] }.filter { !$0.isDone }
            let hasOpenDrawingStatus = drawing.issueStatus == .open
                || drawing.issueStatus == .inProgress
                || (drawing.issueStatus != .closed && !drawing.issueNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            guard hasOpenDrawingStatus || !openTodos.isEmpty else { return nil }
            return ProjectDrawingOpenIssueRow(drawing: drawing, openTodos: openTodos)
        }
    }

    static func drawingDisplayName(_ drawing: ProjectDrawing) -> String {
        let name = drawing.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? drawing.fileName : name
    }

    static func drawingIssueStatusKey(_ status: DrawingIssueStatus) -> String {
        switch status {
        case .none: "none"
        case .open: "open"
        case .inProgress: "in_progress"
        case .closed: "closed"
        }
    }

    static func normalizedProjectDrawingFamilyKey(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: "[\\s_\\-]+", with: "", options: .regularExpression)
    }

    static func addGeneratedFileToProjectPackageZip(
        zip: inout StreamingZipArchiveWriter,
        data: Data,
        path: String,
        stagedRawBytes: inout Int
    ) throws {
        do {
            try zip.addFile(path: path, data: data)
        } catch {
            StorageIssueLog.recordEvent(
                "project_package.write_generated_file_failed",
                category: .zipArchive,
                details: [
                    "source": "ReportBuilder.addGeneratedFileToProjectPackageZip",
                    "path": path
                ],
                error: error
            )
            throw error
        }
        stagedRawBytes += data.count
    }

    static func addStoredFileToProjectPackageZip(
        zip: inout StreamingZipArchiveWriter,
        sourceFileURL: URL,
        fileBytes: Int,
        path: String,
        stagedRawBytes: inout Int
    ) throws {
        let resolvedFileBytes = max(fileBytes, QuickNoteAttachmentStorage.fileSize(at: sourceFileURL))
        do {
            try zip.addFile(path: path, sourceFileURL: sourceFileURL)
        } catch {
            StorageIssueLog.recordEvent(
                "project_package.write_stored_file_failed",
                category: .zipArchive,
                details: [
                    "source": "ReportBuilder.addStoredFileToProjectPackageZip",
                    "source_file": sourceFileURL.lastPathComponent,
                    "path": path
                ],
                error: error
            )
            throw error
        }
        stagedRawBytes += resolvedFileBytes
    }

    static func projectPreDeliveryInspectionTSVText(
        project: Project,
        financialRecords: [ProjectFinancialRecord],
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        todos: [SiteTodo],
        logs: [DailyLog],
        quickNotes: [QuickNote],
        backupState: ProjectDeliveryPackageBackupState = .current()
    ) -> String {
        let header = tsv([
            "check_key",
            "check_display",
            "status_raw",
            "status_display",
            "severity",
            "object_type",
            "object_id",
            "object_name",
            "owner",
            "due_date",
            "file_name",
            "detail",
            "recommended_action"
        ])
        let rows = projectPreDeliveryInspectionRows(
            project: project,
            financialRecords: financialRecords,
            documents: documents,
            drawings: drawings,
            todos: todos,
            logs: logs,
            quickNotes: quickNotes,
            backupState: backupState
        )
        return ([header] + rows.map { tsv($0.fields) }).joined(separator: "\n")
    }

    static func projectPackageMissingOriginalEntries(
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        logs: [DailyLog],
        quickNotes: [QuickNote],
        todos: [SiteTodo] = [], acceptanceRecords: [ProjectAcceptanceRecord] = []
    ) -> [String] {
        projectPackageSourceReferences(
            documents: documents, drawings: drawings, logs: logs, quickNotes: quickNotes, todos: todos,
            acceptanceRecords: acceptanceRecords
        ).filter { !$0.exists }.map(\.missingDescription)
    }

    static func appendAcceptancePhotos(
        _ records: [ProjectAcceptanceRecord], to references: inout [ProjectPackageSourceReference],
        uniqueArchivePath: (String) -> String
    ) {
        let label = loc("acceptance.section.basic")
        for record in records {
            let directory = "\(ProjectPackageSchema.photoDirectory)/acceptance/\(record.id.uuidString)"
            for name in record.photoFileNames where !name.isEmpty {
                references.append(ProjectPackageSourceReference(
                    storage: .photo, sourceID: record.id, fileName: name,
                    archivePath: uniqueArchivePath("\(directory)/\(name)"),
                    missingDescription: locFormat("照片 %@ %@", label, record.title),
                    checkProgress: locFormat("检查照片 %@ %@", label, record.title),
                    writeProgress: locFormat("打包照片 %@ %@", label, record.title),
                    issueDetails: ["asset_type": "acceptance_photo", "file_name": name, "acceptance_id": record.id.uuidString]
                ))
            }
        }
    }

    static func projectPackageDrawingGroupsWithoutCurrentVersion(_ drawings: [ProjectDrawing]) -> [String] {
        guard !drawings.isEmpty else { return [] }
        let grouped = Dictionary(grouping: drawings) { drawing in
            let key = normalizedProjectDrawingFamilyKey(drawing.name)
            return key.isEmpty ? drawing.fileName : key
        }
        return grouped.values.compactMap { group in
            guard !group.contains(where: \.isCurrentVersion) else { return nil }
            let sorted = group.sorted { lhs, rhs in
                if lhs.importedAt == rhs.importedAt {
                    return lhs.fileName < rhs.fileName
                }
                return lhs.importedAt > rhs.importedAt
            }
            guard let drawing = sorted.first else { return nil }
            let name = drawing.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? drawing.fileName : name
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func estimatedProjectPackageStepCount(
        sourceReferenceCount: Int,
        hasQuickNotes: Bool,
        hasContacts: Bool
    ) -> Int {
        // PDF, README, checklist, pre-delivery inspection and document/drawing TSVs.
        8 + sourceReferenceCount + (hasQuickNotes ? 1 : 0) + (hasContacts ? 1 : 0)
    }
}
