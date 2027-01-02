import SwiftUI

extension ProjectDetailContainer {
    func updateProjectPhoto(context: ProjectPhotoContext, note: String, tag: PhotoTag) {
        guard store.updateDailyLogPhoto(
            logId: context.logId,
            photoId: context.photoId,
            legacyFileName: context.legacyFileName,
            note: note,
            tag: tag
        ) else { return }
        store.scheduleSave()
    }

    func deleteProjectPhoto(context: ProjectPhotoContext) {
        flushPendingProjectDeletionIfNeeded()
        let snapshot = store.dailyLogs
        guard let deletedFileName = store.removeDailyLogPhoto(
            logId: context.logId,
            photoId: context.photoId,
            legacyFileName: context.legacyFileName
        ) else { return }
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已删除项目照片"),
            commit: {
                DataStoreDeferredFileCleanup.photoFiles(
                    store.unreferencedPhotos([deletedFileName]),
                    summary: "projectDetail.photoFiles"
                )?.perform()
                store.scheduleSave()
            },
            undo: {
                store.replaceDailyLogs(UndoableDeletionCoordinator.restoringItems(
                    snapshot: snapshot,
                    current: store.dailyLogs,
                    deletedIDs: Set([context.logId])
                ))
                store.scheduleSave()
            },
            audit: UndoableDeletionAuditContext(
                summary: AppLocalization.string("删除项目照片"),
                detail: projectDetailAuditDetail([deletedFileName]),
                source: "ProjectDetailView"
            )
        )
    }

    func deleteDocument(_ document: ProjectDocument) {
        deleteProjectDocumentWithUndo(document)
    }

    func saveDocumentEdit(_ document: ProjectDocument) -> Bool {
        ProjectDetailAssetActions.saveDocumentEdit(document, store: store)
    }

    func saveDrawing(_ updated: ProjectDrawing) {
        ProjectDetailAssetActions.saveDrawing(updated, store: store)
    }

    func saveContact(_ updated: ProjectContact) {
        if projectStore.projectContacts.contains(where: { $0.id == updated.id }) {
            store.upsertProjectContact(updated)
            store.scheduleSave()
        }
    }

    func deleteContact(_ target: ProjectContact) {
        guard let original = projectStore.projectContacts.first(where: { $0.id == target.id }),
              original.projectId == projectId || original.relatedProjectIds.contains(projectId) else { return }
        removeContactAssociation(contactID: target.id, from: projectId)
        undoableDeletion.queue(
            notice: $operationNotice,
            message: AppLocalization.string("已解除项目联系人关联"),
            commit: { store.scheduleSave() },
            undo: {
                guard projectStore.projects.contains(where: { $0.id == projectId }) else { return }
                if var current = projectStore.projectContacts.first(where: { $0.id == original.id }) {
                    if current.projectId != projectId, !current.relatedProjectIds.contains(projectId) {
                        if original.projectId == projectId {
                            current.relatedProjectIds.insert(current.projectId, at: 0)
                            current.projectId = projectId
                        } else {
                            current.relatedProjectIds.append(projectId)
                        }
                        store.upsertProjectContact(current)
                    }
                } else {
                    store.upsertProjectContact(original)
                }
                store.scheduleSave()
            }
        )
    }

    func removeContactAssociation(contactID: UUID, from currentProjectID: UUID) {
        guard let contact = projectStore.projectContacts.first(where: { $0.id == contactID }) else { return }
        var updatedContact = contact
        if contact.projectId == currentProjectID {
            if let promotedProjectID = contact.relatedProjectIds.first(where: { $0 != currentProjectID }) {
                updatedContact.projectId = promotedProjectID
                updatedContact.relatedProjectIds.removeAll { $0 == currentProjectID || $0 == promotedProjectID }
                store.upsertProjectContact(updatedContact)
            } else {
                store.removeProjectContact(id: contactID)
            }
        } else {
            updatedContact.relatedProjectIds.removeAll { $0 == currentProjectID }
            store.upsertProjectContact(updatedContact)
        }
    }

    func setDrawingAsCurrentVersion(_ drawing: ProjectDrawing) {
        ProjectDetailAssetActions.setDrawingAsCurrentVersion(drawing, store: store)
    }

    func deleteDrawing(_ drawing: ProjectDrawing) {
        ProjectDetailAssetActions.deleteDrawing(drawing, store: store)
    }

    func timelineDrawings(name: String, drawings: [ProjectDrawing]) -> [ProjectDrawing] {
        ProjectDetailAssetActions.timelineDrawings(name: name, relatedDrawings: drawings)
    }
}
