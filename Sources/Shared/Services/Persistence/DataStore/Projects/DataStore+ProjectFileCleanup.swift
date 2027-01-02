import Foundation

extension Set where Element == String {
    func excludingFileAliases<S: Sequence>(in retained: S) -> Set<String> where S.Element == String {
        Set(Array(self).excludingFileAliases(in: retained))
    }
}

extension Array where Element == String {
    func excludingFileAliases<S: Sequence>(in retained: S) -> [String] where S.Element == String {
        let keys = Set(retained.map(AttachmentStoragePath.comparisonKey))
        return filter { !keys.contains(AttachmentStoragePath.comparisonKey($0)) }
    }
}

struct DataStoreProjectFileCleanupResult: Equatable {
    var photoFileNames: Set<String> = []
    var quickNoteAttachmentFileNames: Set<String> = []
    var projectDocumentFileNames: Set<String> = []
    var drawingFileNames: Set<String> = []

    var totalFileCount: Int {
        photoFileNames.count
            + quickNoteAttachmentFileNames.count
            + projectDocumentFileNames.count
            + drawingFileNames.count
    }
}

/// Build on value snapshots so file selection, link pruning and delta encoding can
/// run off the main actor. The caller checks the source revision before applying.
struct ProjectFileCleanupMutation: Sendable {
    private enum Collection: Sendable {
        case projects, dailyLogs, siteTodos, quickNotes, projectDrawings, projectDocuments
        case projectFinancialRecords, projectWarehouseMovements
    }

    private var changed = Set<Collection>()
    private let constructionMethods: [ConstructionMethod]
    private(set) var snapshot: StorageCleanupUndoSnapshot

    @MainActor
    init(store: DataStore) {
        snapshot = StorageCleanupUndoSnapshot.capture(from: store)
        constructionMethods = store.constructionMethods
    }

    @MainActor
    func apply(to store: DataStore) {
        store.projectStore.withBatchUpdates {
            if changed.contains(.projects), let projects = snapshot.projects { store.replaceProjects(projects) }
            if changed.contains(.dailyLogs) { store.replaceDailyLogs(snapshot.dailyLogs) }
            if changed.contains(.siteTodos) { store.replaceSiteTodos(snapshot.siteTodos) }
            if changed.contains(.quickNotes) { store.replaceQuickNotes(snapshot.quickNotes) }
            if changed.contains(.projectDrawings) { store.replaceProjectDrawings(snapshot.projectDrawings) }
            if changed.contains(.projectDocuments) { store.replaceProjectDocuments(snapshot.projectDocuments) }
            if changed.contains(.projectFinancialRecords) { store.replaceProjectFinancialRecords(snapshot.projectFinancialRecords) }
            if changed.contains(.projectWarehouseMovements) { store.replaceProjectWarehouseMovements(snapshot.projectWarehouseMovements) }
        }
    }

    private mutating func assign<T>(_ path: WritableKeyPath<StorageCleanupUndoSnapshot, T>, _ collection: Collection, _ value: T) {
        snapshot[keyPath: path] = value
        changed.insert(collection)
    }

    private mutating func removeDocuments(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        snapshot.projectDocuments.removeAll { ids.contains($0.id) }
        changed.insert(.projectDocuments)
    }

    @discardableResult
    mutating func clearProjectPhotoReferences(projectId: UUID) -> DataStoreProjectFileCleanupResult {
        var logs = snapshot.dailyLogs
        var todos = snapshot.siteTodos
        var selectedPhotoNames = Set<String>()

        for index in logs.indices where logs[index].projectId == projectId {
            selectedPhotoNames.formUnion(logs[index].allPhotoFileNames)
            logs[index].photoFileName = nil
            logs[index].photos = []
        }
        for index in todos.indices where todos[index].projectId == projectId {
            if let before = todos[index].rectificationBeforePhotoFileName {
                selectedPhotoNames.insert(before)
            }
            if let after = todos[index].rectificationAfterPhotoFileName {
                selectedPhotoNames.insert(after)
            }
            todos[index].rectificationBeforePhotoFileName = nil
            todos[index].rectificationAfterPhotoFileName = nil
        }

        assign(\.dailyLogs, .dailyLogs, logs)
        assign(\.siteTodos, .siteTodos, todos)

        if var updatedProjects = snapshot.projects,
           let pIndex = updatedProjects.firstIndex(where: { $0.id == projectId }),
           updatedProjects[pIndex].acceptanceRecords.contains(where: { !$0.photoFileNames.isEmpty }) {
            for aIndex in updatedProjects[pIndex].acceptanceRecords.indices {
                selectedPhotoNames.formUnion(updatedProjects[pIndex].acceptanceRecords[aIndex].photoFileNames)
                updatedProjects[pIndex].acceptanceRecords[aIndex].photoFileNames = []
            }
            assign(\.projects, .projects, updatedProjects)
        }

        let remainingPhotoNames = PhotoStorage.referencedFileNames(
            logs: snapshot.dailyLogs, todos: snapshot.siteTodos, projects: snapshot.projects ?? []
        )
        return DataStoreProjectFileCleanupResult(
            photoFileNames: selectedPhotoNames.excludingFileAliases(in: remainingPhotoNames)
        )
    }

    @discardableResult
    mutating func clearProjectVideoReferences(
        projectId: UUID,
        videoFileExtensions: Set<String>
    ) -> DataStoreProjectFileCleanupResult {
        var notes = snapshot.quickNotes
        var selectedAttachmentNames = Set<String>()

        for index in notes.indices where notes[index].projectId == projectId {
            let videos = notes[index].attachments.filter { $0.attachmentKind == .video }
            selectedAttachmentNames.formUnion(videos.map(\.fileName))
            notes[index].attachments.removeAll { $0.attachmentKind == .video }
        }
        assign(\.quickNotes, .quickNotes, notes)

        let videoDocumentIDs = Set(
            snapshot.projectDocuments
                .filter { $0.projectId == projectId }
                .filter { document in
                    let ext = document.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return videoFileExtensions.contains(ext) && !Self.isStorageCleanupTicketCategory(document.category)
                }
                .map(\.id)
        )
        let videoDocumentFileNames = Set(
            snapshot.projectDocuments
                .filter { videoDocumentIDs.contains($0.id) }
                .map(\.fileName)
        )
        removeDocuments(ids: videoDocumentIDs)
        unlinkProjectDocumentReferences(ids: videoDocumentIDs)

        let extraMethodAttachments = constructionMethods.flatMap(\.attachments)
            + constructionMethods.flatMap(\.tutorialAttachments)
        let remainingAttachmentNames = QuickNoteAttachmentStorage.referencedFileNames(
            for: snapshot.quickNotes,
            extraAttachments: extraMethodAttachments
        )
        let remainingDocumentNames = Set(snapshot.projectDocuments.map(\.fileName))

        return DataStoreProjectFileCleanupResult(
            quickNoteAttachmentFileNames: selectedAttachmentNames.excludingFileAliases(in: remainingAttachmentNames),
            projectDocumentFileNames: videoDocumentFileNames.excludingFileAliases(in: remainingDocumentNames)
        )
    }

    @discardableResult
    mutating func clearProjectDrawingSourceReferences(
        projectId: UUID,
        drawingFileExtensions: Set<String>
    ) -> DataStoreProjectFileCleanupResult {
        let drawingIDs = Set(
            snapshot.projectDrawings
                .filter { drawing in
                    let ext = drawing.fileType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return drawing.projectId == projectId && drawingFileExtensions.contains(ext)
                }
                .map(\.id)
        )
        let drawingFileNames = Set(
            snapshot.projectDrawings
                .filter { drawingIDs.contains($0.id) }
                .map(\.fileName)
        )

        if !drawingIDs.isEmpty {
            var remaining = snapshot.projectDrawings.filter { !drawingIDs.contains($0.id) }
            for index in remaining.indices {
                guard let links = remaining[index].cadWorkspace?.references else { continue }
                remaining[index].cadWorkspace?.references = links.filter { !drawingIDs.contains($0.value) }
            }
            assign(\.projectDrawings, .projectDrawings, remaining)
            var todos = snapshot.siteTodos
            for index in todos.indices where todos[index].cadAnchor.map({ drawingIDs.contains($0.drawingID) }) == true {
                todos[index].cadAnchor = nil
                changed.insert(.siteTodos)
            }
            snapshot.siteTodos = todos
        }

        let remainingDrawingNames = Set(snapshot.projectDrawings.map(\.fileName))
        return DataStoreProjectFileCleanupResult(
            drawingFileNames: drawingFileNames.excludingFileAliases(in: remainingDrawingNames)
        )
    }

    @discardableResult
    mutating func clearProjectTicketDocumentReferences(projectId: UUID) -> DataStoreProjectFileCleanupResult {
        let documentIDs = Set(
            snapshot.projectDocuments
                .filter { $0.projectId == projectId && Self.isStorageCleanupTicketCategory($0.category) }
                .map(\.id)
        )
        let documentFileNames = Set(
            snapshot.projectDocuments
                .filter { documentIDs.contains($0.id) }
                .map(\.fileName)
        )

        removeDocuments(ids: documentIDs)
        unlinkProjectDocumentReferences(ids: documentIDs)

        let remainingDocumentNames = Set(snapshot.projectDocuments.map(\.fileName))
        return DataStoreProjectFileCleanupResult(
            projectDocumentFileNames: documentFileNames.excludingFileAliases(in: remainingDocumentNames)
        )
    }

    mutating func unlinkProjectDocumentReferences(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }

        var records = snapshot.projectFinancialRecords
        var didChangeRecords = false
        for index in records.indices where records[index].linkedDocumentIds.contains(where: ids.contains) {
            records[index].linkedDocumentIds.removeAll { ids.contains($0) }
            didChangeRecords = true
        }
        if didChangeRecords {
            assign(\.projectFinancialRecords, .projectFinancialRecords, records)
        }

        var movements = snapshot.projectWarehouseMovements
        var didChangeMovements = false
        for index in movements.indices where movements[index].linkedDocumentIds.contains(where: ids.contains) {
            movements[index].linkedDocumentIds.removeAll { ids.contains($0) }
            didChangeMovements = true
        }
        if didChangeMovements {
            assign(\.projectWarehouseMovements, .projectWarehouseMovements, movements)
        }

        var drawings = snapshot.projectDrawings
        var didChangeDrawings = false
        for index in drawings.indices where drawings[index].linkedDocumentIDs.contains(where: ids.contains) {
            drawings[index].linkedDocumentIDs.removeAll { ids.contains($0) }
            didChangeDrawings = true
        }
        if didChangeDrawings {
            assign(\.projectDrawings, .projectDrawings, drawings)
        }
        unlinkDocumentVersions(ids: ids)
        unlinkChangeOrderDocuments(ids: ids)
    }

    private mutating func unlinkDocumentVersions(ids: Set<UUID>) {
        var documents = snapshot.projectDocuments
        var didChangeDocuments = false
        for index in documents.indices {
            if let replacesId = documents[index].replacesDocumentId, ids.contains(replacesId) {
                documents[index].replacesDocumentId = nil
                didChangeDocuments = true
            }
            if let replacedById = documents[index].replacedByDocumentId, ids.contains(replacedById) {
                documents[index].replacedByDocumentId = nil
                if documents[index].versionState == .superseded {
                    documents[index].versionState = .current
                }
                didChangeDocuments = true
            }
        }
        if didChangeDocuments {
            assign(\.projectDocuments, .projectDocuments, documents)
        }
    }

    private mutating func unlinkChangeOrderDocuments(ids: Set<UUID>) {
        var updatedProjects = snapshot.projects ?? []
        var didChangeProjects = false
        for pIndex in updatedProjects.indices {
            for oIndex in updatedProjects[pIndex].changeOrders.indices
                where updatedProjects[pIndex].changeOrders[oIndex].documentIDs.contains(where: ids.contains) {
                updatedProjects[pIndex].changeOrders[oIndex].documentIDs.removeAll { ids.contains($0) }
                didChangeProjects = true
            }
            for aIndex in updatedProjects[pIndex].acceptanceRecords.indices {
                if let docID = updatedProjects[pIndex].acceptanceRecords[aIndex].archivedDocumentID,
                   ids.contains(docID) {
                    updatedProjects[pIndex].acceptanceRecords[aIndex].archivedDocumentID = nil
                    didChangeProjects = true
                }
            }
        }
        if didChangeProjects {
            assign(\.projects, .projects, updatedProjects)
        }
    }

    private static func isStorageCleanupTicketCategory(_ category: ProjectDocumentCategory) -> Bool {
        switch category {
        case .invoice, .receipt, .paymentRequest:
            return true
        default:
            return false
        }
    }
}

@MainActor
extension DataStore {
    private func updateCleanupReferences<T>(_ update: (inout ProjectFileCleanupMutation) -> T) -> T {
        var value = ProjectFileCleanupMutation(store: self)
        let result = update(&value)
        value.apply(to: self)
        return result
    }

    @discardableResult
    func clearProjectPhotoReferences(projectId: UUID) -> DataStoreProjectFileCleanupResult {
        updateCleanupReferences { $0.clearProjectPhotoReferences(projectId: projectId) }
    }

    @discardableResult
    func clearProjectVideoReferences(projectId: UUID, videoFileExtensions: Set<String>) -> DataStoreProjectFileCleanupResult {
        updateCleanupReferences { $0.clearProjectVideoReferences(projectId: projectId, videoFileExtensions: videoFileExtensions) }
    }

    @discardableResult
    func clearProjectDrawingSourceReferences(projectId: UUID, drawingFileExtensions: Set<String>) -> DataStoreProjectFileCleanupResult {
        updateCleanupReferences { $0.clearProjectDrawingSourceReferences(projectId: projectId, drawingFileExtensions: drawingFileExtensions) }
    }

    @discardableResult
    func clearProjectTicketDocumentReferences(projectId: UUID) -> DataStoreProjectFileCleanupResult {
        updateCleanupReferences { $0.clearProjectTicketDocumentReferences(projectId: projectId) }
    }

    func unlinkProjectDocumentReferences(ids: Set<UUID>) {
        updateCleanupReferences { $0.unlinkProjectDocumentReferences(ids: ids) }
    }
}
