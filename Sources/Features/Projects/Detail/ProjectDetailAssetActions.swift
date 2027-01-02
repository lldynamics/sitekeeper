import Foundation
import UIKit

@MainActor
enum ProjectDetailAssetActions {
    static func saveScannedDocument(
        target: ProjectScanTarget,
        data: Data,
        pageCount: Int,
        projectId: UUID,
        store: DataStore
    ) async -> String? {
        await ProjectDetailFinanceDocumentActions.saveScannedDocument(
            target: target,
            data: data,
            pageCount: pageCount,
            projectId: projectId,
            store: store
        )
    }

    static func previewDocumentURL(for document: ProjectDocument) -> ProjectDetailActionResult<URL> {
        ProjectDetailFinanceDocumentActions.previewURL(for: document)
    }

    static func saveDocumentEdit(_ document: ProjectDocument, store: DataStore) -> Bool {
        ProjectDetailFinanceDocumentActions.saveDocumentEdit(document, store: store)
    }

    static func importProjectDocuments(
        _ urls: [URL],
        projectId: UUID,
        linkedFinancialRecordId: UUID?,
        ledgerSettings: ProjectDocumentImportLedgerSettings? = nil,
        store: DataStore
    ) async -> [String] {
        await ProjectDetailFinanceDocumentActions.importProjectDocuments(
            urls,
            projectId: projectId,
            linkedFinancialRecordId: linkedFinancialRecordId,
            ledgerSettings: ledgerSettings,
            store: store
        )
    }

    static func importCapturedImage(
        _ image: UIImage,
        note: String,
        projectId: UUID,
        linkedFinancialRecordId: UUID?,
        store: DataStore
    ) -> String? {
        ProjectDetailFinanceDocumentActions.importCapturedImage(
            image,
            note: note,
            projectId: projectId,
            linkedFinancialRecordId: linkedFinancialRecordId,
            store: store
        )
    }

    static func saveDrawing(_ updated: ProjectDrawing, store: DataStore) {
        if let live = store.projectDrawings.first(where: { $0.id == updated.id && $0.projectId == updated.projectId }) {
            var value = updated
            // The drawing editor can stay open while the canvas changes.
            value.fileName = live.fileName
            value.fileType = live.fileType
            value.importedAt = live.importedAt
            value.cadWorkspace = live.cadWorkspace
            value.pdfWorkspace = live.pdfWorkspace
            // Preserve new preview links without undoing an explicit unlink in the editor.
            let pinned = Set(live.pdfWorkspace?.issuePins.map(\.todoID) ?? [])
            let newPins = pinned.subtracting(updated.pdfWorkspace?.issuePins.map(\.todoID) ?? [])
            var selected = Set(value.linkedTodoIDs)
            for id in live.linkedTodoIDs where newPins.contains(id) && selected.insert(id).inserted {
                value.linkedTodoIDs.append(id)
            }
            if !newPins.isEmpty {
                if value.issueStatus == .none { value.issueStatus = live.issueStatus }
                if value.issueNote.isEmpty { value.issueNote = live.issueNote }
            }
            value.version = ProjectDetailDrawingHelper.normalizedVersion(value.version)
            if value.isCurrentVersion {
                updateCurrentVersionFlags(for: value, store: store)
            }
            store.updateProjectDrawing(value)
            store.scheduleSave()
        }
    }

    static func setDrawingAsCurrentVersion(_ drawing: ProjectDrawing, store: DataStore) {
        var updated = drawing
        updated.isCurrentVersion = true
        saveDrawing(updated, store: store)
    }

    static func previewDrawingURL(for drawing: ProjectDrawing, store: DataStore? = nil) -> ProjectDetailActionResult<URL> {
        let url = DrawingStorage.fileURL(for: drawing.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            let message = AppLocalization.string("图纸文件不存在，可能已被清理。")
            if let store {
                recordDrawingOpenFailure(
                    drawingID: drawing.id,
                    availabilityStatus: .missing,
                    reason: ProjectDetailDrawingHelper.isCADDrawingFile(drawing.fileType) ? message : "",
                    store: store
                )
            }
            return .failure(message)
        }
        if let store {
            recordDrawingFileAvailable(drawingID: drawing.id, clearExternalFailure: false, store: store)
        }
        return .success(url)
    }

    static func recordDrawingExternalOpenResult(completed: Bool, drawingID: UUID?, store: DataStore) {
        guard let drawingID else { return }
        if completed {
            recordDrawingFileAvailable(drawingID: drawingID, clearExternalFailure: true, store: store)
        } else {
            recordDrawingOpenFailure(
                drawingID: drawingID,
                availabilityStatus: .available,
                reason: AppLocalization.string("外部打开未完成，可能是未选择外部专业看图软件或已取消。"),
                store: store
            )
        }
    }

    private static func recordDrawingFileAvailable(
        drawingID: UUID,
        clearExternalFailure: Bool,
        store: DataStore
    ) {
        let now = BusinessDateValue.now()
        var changed = false
        store.mutateProjectDrawing(id: drawingID) { drawing in
            if drawing.fileAvailabilityStatus != .available {
                drawing.fileAvailabilityStatus = .available
                changed = true
            }
            if drawing.fileAvailabilityCheckedAt != now {
                drawing.fileAvailabilityCheckedAt = now
                changed = true
            }
            if clearExternalFailure {
                if !drawing.externalOpenFailureReason.isEmpty {
                    drawing.externalOpenFailureReason = ""
                    changed = true
                }
                if !drawing.externalOpenFailedAt.isEmpty {
                    drawing.externalOpenFailedAt = .empty
                    changed = true
                }
            }
        }
        if changed {
            store.scheduleSave()
        }
    }

    private static func recordDrawingOpenFailure(
        drawingID: UUID,
        availabilityStatus: ProjectDrawingFileAvailabilityStatus,
        reason: String,
        store: DataStore
    ) {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = BusinessDateValue.now()
        var changed = false
        store.mutateProjectDrawing(id: drawingID) { drawing in
            if drawing.fileAvailabilityStatus != availabilityStatus {
                drawing.fileAvailabilityStatus = availabilityStatus
                changed = true
            }
            if drawing.fileAvailabilityCheckedAt != now {
                drawing.fileAvailabilityCheckedAt = now
                changed = true
            }
            if !trimmedReason.isEmpty {
                if drawing.externalOpenFailureReason != trimmedReason {
                    drawing.externalOpenFailureReason = trimmedReason
                    changed = true
                }
                if drawing.externalOpenFailedAt != now {
                    drawing.externalOpenFailedAt = now
                    changed = true
                }
            }
        }
        if changed {
            store.scheduleSave()
        }
    }

    static func deleteDrawing(_ drawing: ProjectDrawing, store: DataStore) {
        guard let current = store.projectDrawings.first(where: { $0.id == drawing.id }) else { return }
        let retained = store.projectDrawings.filter { $0.id != current.id }.map(\.fileName)
        let deletion = store.removeProjectDrawings(
            ids: Set([drawing.id]),
            audit: DataStoreDeletionAuditContext(
                summary: AppLocalization.string("删除项目图纸"),
                detail: drawing.fileName,
                source: "ProjectDetailView"
            ),
            deferredFileCleanup: DataStoreDeferredFileCleanup.drawingFiles(
                [current.fileName].excludingFileAliases(in: retained),
                summary: "projectDetail.drawings"
            ),
            recordsAuditImmediately: true
        )
        guard !deletion.isEmpty else { return }
        store.scheduleSave()
    }

    static func timelineDrawings(name: String, relatedDrawings: [ProjectDrawing]) -> [ProjectDrawing] {
        let key = ProjectDetailDrawingHelper.normalizedDrawingNameKey(name)
        return relatedDrawings
            .filter { ProjectDetailDrawingHelper.normalizedDrawingNameKey($0.name) == key }
            .sorted { lhs, rhs in
                let lv = ProjectDetailDrawingHelper.versionNumber(lhs.version) ?? 0
                let rv = ProjectDetailDrawingHelper.versionNumber(rhs.version) ?? 0
                if lv == rv {
                    return lhs.importedAt > rhs.importedAt
                }
                return lv > rv
            }
    }

    static func updateCurrentVersionFlags(for drawing: ProjectDrawing, store: DataStore) {
        let key = ProjectDetailDrawingHelper.normalizedDrawingNameKey(drawing.name)
        var drawings = store.projectDrawings
        for index in drawings.indices {
            if drawings[index].projectId == drawing.projectId,
               ProjectDetailDrawingHelper.normalizedDrawingNameKey(drawings[index].name) == key,
               drawings[index].id != drawing.id {
                drawings[index].isCurrentVersion = false
            }
        }
        store.replaceProjectDrawings(drawings)
    }
}
