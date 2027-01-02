import Foundation

struct StorageCleanupUndoSnapshot: Codable, Sendable {
    var dailyLogs: [DailyLog]
    var siteTodos: [SiteTodo]
    var quickNotes: [QuickNote]
    var projectDrawings: [ProjectDrawing]
    var projectDocuments: [ProjectDocument]
    var projectFinancialRecords: [ProjectFinancialRecord]
    var projectWarehouseMovements: [ProjectWarehouseMovement]
    var projects: [Project]?
    var delta: StorageCleanupRestoreDelta?

    @MainActor
    static func capture(from store: DataStore) -> StorageCleanupUndoSnapshot {
        StorageCleanupUndoSnapshot(
            dailyLogs: store.dailyLogs,
            siteTodos: store.siteTodos,
            quickNotes: store.quickNotes,
            projectDrawings: store.projectDrawings,
            projectDocuments: store.projectDocuments,
            projectFinancialRecords: store.projectFinancialRecords,
            projectWarehouseMovements: store.projectWarehouseMovements,
            projects: store.projects
        )
    }

    @MainActor
    func scopedForRestoration(after store: DataStore) throws -> StorageCleanupUndoSnapshot {
        try scopedForRestoration(after: .capture(from: store))
    }

    func scopedForRestoration(after value: StorageCleanupUndoSnapshot) throws -> StorageCleanupUndoSnapshot {
        var snapshot = StorageCleanupUndoSnapshot(
            dailyLogs: [], siteTodos: [], quickNotes: [], projectDrawings: [],
            projectDocuments: [], projectFinancialRecords: [], projectWarehouseMovements: []
        )
        snapshot.delta = try StorageCleanupRestoreDelta(before: self, after: value)
        return snapshot
    }

    func validateRestoration() throws {
        guard delta != nil else { throw StorageCleanupRestoreError.legacySnapshot }
    }

    @MainActor
    func restore(into store: DataStore) throws {
        try validateRestoration()
        delta?.restore(into: store)
    }

    /// Only for an unchanged revision. Merging a later user edit requires the scoped delta.
    @MainActor
    func rollback(into store: DataStore) {
        if let projects { store.replaceProjects(projects) }
        store.replaceDailyLogs(dailyLogs)
        store.replaceSiteTodos(siteTodos)
        store.replaceQuickNotes(quickNotes)
        store.replaceProjectDrawings(projectDrawings)
        store.replaceProjectDocuments(projectDocuments)
        store.replaceProjectFinancialRecords(projectFinancialRecords)
        store.replaceProjectWarehouseMovements(projectWarehouseMovements)
    }
}

struct DeferredProjectFileCleanupPlan: Codable, Sendable {
    var photoFileNames: Set<String> = []
    var quickNoteAttachmentFileNames: Set<String> = []
    var projectDocumentFileNames: Set<String> = []
    var drawingFileNames: Set<String> = []

    init(
        photoFileNames: Set<String> = [],
        quickNoteAttachmentFileNames: Set<String> = [],
        projectDocumentFileNames: Set<String> = [],
        drawingFileNames: Set<String> = []
    ) {
        self.photoFileNames = photoFileNames
        self.quickNoteAttachmentFileNames = quickNoteAttachmentFileNames
        self.projectDocumentFileNames = projectDocumentFileNames
        self.drawingFileNames = drawingFileNames
    }

    init(_ result: DataStoreProjectFileCleanupResult) {
        self.init(
            photoFileNames: result.photoFileNames,
            quickNoteAttachmentFileNames: result.quickNoteAttachmentFileNames,
            projectDocumentFileNames: result.projectDocumentFileNames,
            drawingFileNames: result.drawingFileNames
        )
    }

    var totalFileCount: Int {
        photoFileNames.count
            + quickNoteAttachmentFileNames.count
            + projectDocumentFileNames.count
            + drawingFileNames.count
    }

    mutating func merge(_ other: DeferredProjectFileCleanupPlan) {
        photoFileNames.formUnion(other.photoFileNames)
        quickNoteAttachmentFileNames.formUnion(other.quickNoteAttachmentFileNames)
        projectDocumentFileNames.formUnion(other.projectDocumentFileNames)
        drawingFileNames.formUnion(other.drawingFileNames)
    }
}
