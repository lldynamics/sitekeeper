import Foundation

extension DataHealthView {
    func applyDataHealthIssueRepair(_ repair: DataHealthIssueRepair) -> Bool {
        if let repaired = applyAttachmentIssueRepair(repair) {
            return repaired
        }
        return applyProjectLinkIssueRepair(repair)
    }

    private func applyAttachmentIssueRepair(_ repair: DataHealthIssueRepair) -> Bool? {
        switch repair {
        case .clearDailyLogLegacyPhoto(let logId, let fileName):
            return clearDailyLogLegacyPhoto(logId, fileName)

        case .removeDailyLogPhoto(let logId, let photoId):
            return removeDailyLogPhoto(logId, photoId)

        case .clearSiteTodoBeforePhoto(let todoId, let fileName):
            return clearSiteTodoBeforePhoto(todoId, fileName)

        case .clearSiteTodoAfterPhoto(let todoId, let fileName):
            return clearSiteTodoAfterPhoto(todoId, fileName)

        case .removeProjectDocument(let documentId):
            return removeProjectDocument(documentId)

        case .removeQuickNoteAttachment(let noteId, let attachmentId):
            return removeQuickNoteAttachment(noteId, attachmentId)

        case .removeConstructionMethodAttachment(let methodId, let attachmentId, let isTutorial):
            return removeConstructionMethodAttachment(methodId, attachmentId, isTutorial: isTutorial)

        default:
            return applyDocumentLinkRepair(repair)
        }
    }

    private func applyDocumentLinkRepair(_ repair: DataHealthIssueRepair) -> Bool? {
        switch repair {
        case .unlinkFinancialDocument(let recordId, let documentId):
            return unlinkFinancialDocument(recordId, documentId)

        case .unlinkWarehouseDocument(let movementId, let documentId):
            return unlinkWarehouseDocument(movementId, documentId)

        case .clearDocumentLinkedFinancialRecord(let documentId, let recordId):
            return clearDocumentLinkedFinancialRecord(documentId, recordId)

        case .clearInvalidLink(let link):
            repairAdditionalLinks([link])
            return true

        case .clearAcceptancePhoto(let projectID, let recordID, let name):
            var projects = store.projects
            guard let p = projects.firstIndex(where: { $0.id == projectID }),
                  let r = projects[p].acceptanceRecords.firstIndex(where: { $0.id == recordID }),
                  projects[p].acceptanceRecords[r].photoFileNames.contains(name),
                  !PhotoStorage.exists(fileName: name) else { return false }
            projects[p].acceptanceRecords[r].photoFileNames.removeAll { $0 == name }
            store.replaceProjects(projects)
            return true

        default:
            return nil
        }
    }

    private func applyProjectLinkIssueRepair(_ repair: DataHealthIssueRepair) -> Bool {
        switch repair {
        case .clearMaterialProject(let itemId):
            return clearMaterialProject(itemId)

        case .clearQuoteProject(let itemId):
            return clearQuoteProject(itemId)

        case .clearLaborProject(let recordId):
            return clearLaborProject(recordId)

        case .clearDailyLogProject(let logId):
            return clearDailyLogProject(logId)

        case .clearSiteTodoProject(let todoId):
            return clearSiteTodoProject(todoId)

        case .clearQuickNoteProject(let noteId):
            return clearQuickNoteProject(noteId)

        default:
            return false
        }
    }

    private func clearDailyLogLegacyPhoto(_ logId: UUID, _ fileName: String) -> Bool {
        var logs = store.dailyLogs
        guard let index = logs.firstIndex(where: { $0.id == logId }),
              logs[index].photoFileName == fileName else { return false }
        logs[index].photoFileName = nil
        store.replaceDailyLogs(logs)
        return true
    }

    private func removeDailyLogPhoto(_ logId: UUID, _ photoId: UUID) -> Bool {
        var logs = store.dailyLogs
        guard let index = logs.firstIndex(where: { $0.id == logId }) else { return false }
        let before = logs[index].photos.count
        logs[index].photos.removeAll { $0.id == photoId }
        guard logs[index].photos.count != before else { return false }
        store.replaceDailyLogs(logs)
        return true
    }

    private func clearSiteTodoBeforePhoto(_ todoId: UUID, _ fileName: String) -> Bool {
        var todos = store.siteTodos
        guard let index = todos.firstIndex(where: { $0.id == todoId }),
              todos[index].rectificationBeforePhotoFileName == fileName else { return false }
        todos[index].rectificationBeforePhotoFileName = nil
        store.replaceSiteTodos(todos)
        return true
    }

    private func clearSiteTodoAfterPhoto(_ todoId: UUID, _ fileName: String) -> Bool {
        var todos = store.siteTodos
        guard let index = todos.firstIndex(where: { $0.id == todoId }),
              todos[index].rectificationAfterPhotoFileName == fileName else { return false }
        todos[index].rectificationAfterPhotoFileName = nil
        store.replaceSiteTodos(todos)
        return true
    }

    private func removeProjectDocument(_ documentId: UUID) -> Bool {
        let deletion = store.removeProjectDocuments(ids: [documentId])
        return !deletion.isEmpty
    }

    private func removeQuickNoteAttachment(_ noteId: UUID, _ attachmentId: UUID) -> Bool {
        var notes = store.quickNotes
        guard let index = notes.firstIndex(where: { $0.id == noteId }) else { return false }
        let before = notes[index].attachments.count
        notes[index].attachments.removeAll { $0.id == attachmentId }
        guard notes[index].attachments.count != before else { return false }
        store.replaceQuickNotes(notes)
        return true
    }

    private func removeConstructionMethodAttachment(
        _ methodId: UUID,
        _ attachmentId: UUID,
        isTutorial: Bool
    ) -> Bool {
        var methods = store.constructionMethods
        guard let index = methods.firstIndex(where: { $0.id == methodId }) else { return false }
        if isTutorial {
            let before = methods[index].tutorialAttachments.count
            methods[index].tutorialAttachments.removeAll { $0.id == attachmentId }
            guard methods[index].tutorialAttachments.count != before else { return false }
        } else {
            let before = methods[index].attachments.count
            methods[index].attachments.removeAll { $0.id == attachmentId }
            guard methods[index].attachments.count != before else { return false }
        }
        store.replaceConstructionMethods(methods)
        return true
    }

    private func unlinkFinancialDocument(_ recordId: UUID, _ documentId: UUID) -> Bool {
        var records = store.projectFinancialRecords
        guard let index = records.firstIndex(where: { $0.id == recordId }),
              records[index].linkedDocumentIds.contains(documentId) else { return false }
        records[index].linkedDocumentIds.removeAll { $0 == documentId }
        store.replaceProjectFinancialRecords(records)
        return true
    }

    private func unlinkWarehouseDocument(_ movementId: UUID, _ documentId: UUID) -> Bool {
        var movements = store.projectWarehouseMovements
        guard let index = movements.firstIndex(where: { $0.id == movementId }),
              movements[index].linkedDocumentIds.contains(documentId) else { return false }
        movements[index].linkedDocumentIds.removeAll { $0 == documentId }
        store.replaceProjectWarehouseMovements(movements)
        return true
    }

    private func clearDocumentLinkedFinancialRecord(_ documentId: UUID, _ recordId: UUID) -> Bool {
        var documents = store.projectDocuments
        guard let index = documents.firstIndex(where: { $0.id == documentId }),
              documents[index].linkedFinancialRecordId == recordId else { return false }
        documents[index].linkedFinancialRecordId = nil
        store.replaceProjectDocuments(documents)
        return true
    }

    private func clearMaterialProject(_ itemId: UUID) -> Bool {
        var items = store.materialItems
        guard let index = items.firstIndex(where: { $0.id == itemId }),
              items[index].projectId != nil else { return false }
        items[index].projectId = nil
        store.replaceMaterialItems(items)
        return true
    }

    private func clearQuoteProject(_ itemId: UUID) -> Bool {
        var items = store.quoteItems
        guard let index = items.firstIndex(where: { $0.id == itemId }),
              items[index].projectId != nil else { return false }
        items[index].projectId = nil
        store.replaceQuoteItems(items)
        return true
    }

    private func clearLaborProject(_ recordId: UUID) -> Bool {
        var records = store.laborRecords
        guard let index = records.firstIndex(where: { $0.id == recordId }),
              records[index].projectId != nil else { return false }
        records[index].projectId = nil
        store.replaceLaborRecords(records)
        return true
    }

    private func clearDailyLogProject(_ logId: UUID) -> Bool {
        var logs = store.dailyLogs
        guard let index = logs.firstIndex(where: { $0.id == logId }),
              logs[index].projectId != nil else { return false }
        logs[index].projectId = nil
        store.replaceDailyLogs(logs)
        return true
    }

    private func clearSiteTodoProject(_ todoId: UUID) -> Bool {
        var todos = store.siteTodos
        guard let index = todos.firstIndex(where: { $0.id == todoId }),
              todos[index].projectId != nil else { return false }
        todos[index].projectId = nil
        store.replaceSiteTodos(todos)
        return true
    }

    private func clearQuickNoteProject(_ noteId: UUID) -> Bool {
        var notes = store.quickNotes
        guard let index = notes.firstIndex(where: { $0.id == noteId }),
              notes[index].projectId != nil else { return false }
        notes[index].projectId = nil
        store.replaceQuickNotes(notes)
        return true
    }

    func repairAdditionalLinks(_ links: Set<DataHealthInvalidLinks.Link>) {
        guard !links.isEmpty else { return }
        let kinds = Set(links.map(\.kind))
        var input = DataHealthScanInput(store: store)
        input.removeInvalidLinks(links)
        store.projectStore.withBatchUpdates {
            if kinds.contains(.materialDraft) { store.replaceMaterialSheetDrafts(input.materialSheetDrafts) }
            if kinds.contains(.sharedContact) { store.replaceProjectContacts(input.projectContacts) }
            if kinds.contains(.changeOrder) || kinds.contains(.acceptance) { store.replaceProjects(input.projects) }
            if kinds.contains(.predecessor) || kinds.contains(.successor) { store.replaceProjectDocuments(input.projectDocuments) }
            if kinds.contains(.drawingDocument) || kinds.contains(.drawingReference) { store.replaceProjectDrawings(input.projectDrawings) }
            if kinds.contains(.todoAnchor) { store.replaceSiteTodos(input.siteTodos) }
        }
    }
}

extension DataHealthScanInput {
    mutating func removeInvalidLinks(_ links: Set<DataHealthInvalidLinks.Link>) {
        for i in materialSheetDrafts.indices {
            if let id = materialSheetDrafts[i].projectId, links.contains(.init(.materialDraft, nil, materialSheetDrafts[i].id, id)) {
                materialSheetDrafts[i].projectId = nil
            }
        }
        for i in projectContacts.indices {
            let project = projectContacts[i].projectId, contact = projectContacts[i].id
            projectContacts[i].relatedProjectIds.removeAll { links.contains(.init(.sharedContact, project, contact, $0)) }
        }
        for i in projects.indices {
            let project = projects[i].id
            for o in projects[i].changeOrders.indices {
                let id = projects[i].changeOrders[o].id
                projects[i].changeOrders[o].documentIDs.removeAll { links.contains(.init(.changeOrder, project, id, $0)) }
            }
            for r in projects[i].acceptanceRecords.indices {
                let record = projects[i].acceptanceRecords[r]
                if let id = record.archivedDocumentID, links.contains(.init(.acceptance, project, record.id, id)) {
                    projects[i].acceptanceRecords[r].archivedDocumentID = nil
                }
            }
        }
        removeInvalidAssetLinks(links)
    }

    private mutating func removeInvalidAssetLinks(_ links: Set<DataHealthInvalidLinks.Link>) {
        for i in projectDocuments.indices {
            let doc = projectDocuments[i]
            if let id = doc.replacesDocumentId, links.contains(.init(.predecessor, doc.projectId, doc.id, id)) {
                projectDocuments[i].replacesDocumentId = nil
            }
            if let id = doc.replacedByDocumentId, links.contains(.init(.successor, doc.projectId, doc.id, id)) {
                projectDocuments[i].repairMissingSuccessor(validDocumentIDs: [])
            }
        }
        for i in projectDrawings.indices {
            let drawing = projectDrawings[i]
            projectDrawings[i].linkedDocumentIDs.removeAll { links.contains(.init(.drawingDocument, drawing.projectId, drawing.id, $0)) }
            if let references = drawing.cadWorkspace?.references {
                projectDrawings[i].cadWorkspace?.references = references.filter {
                    !links.contains(.init(.drawingReference, drawing.projectId, drawing.id, $0.value, $0.key))
                }
            }
        }
        for i in siteTodos.indices {
            let todo = siteTodos[i]
            if let anchor = todo.cadAnchor, links.contains(.init(.todoAnchor, todo.projectId, todo.id, anchor.drawingID)) {
                siteTodos[i].cadAnchor = nil
            }
        }
    }
}
