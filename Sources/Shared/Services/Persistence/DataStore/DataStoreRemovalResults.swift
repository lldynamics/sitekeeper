import Foundation

struct DataStoreRemovalResult<Element> {
    let snapshot: [Element]
    let removed: [Element]
    var materialLinks: [UUID: [String: UUID]] = [:]
    var drawingLinks: [UUID: [UUID]] = [:]
    var removedIssuePins: [UUID: [PDFBlueprintIssuePin]] = [:]
    var documentMethodLinks: [UUID: [UUID]] = [:]
    var laborFinancialLinks: [UUID: UUID] = [:]
    var documentFinancialLinks: [UUID: UUID] = [:]
    var audit: DataStoreDeletionAuditContext?
    var deferredFileCleanup: DataStoreDeferredFileCleanup?

    var isEmpty: Bool { removed.isEmpty }
    var deletedCount: Int { removed.count }

    func removedIDs<ID: Hashable>(_ id: (Element) -> ID) -> Set<ID> {
        Set(removed.map(id))
    }

    func restoredItems<ID: Hashable>(
        current: [Element],
        id: (Element) -> ID
    ) -> [Element] {
        let snapshotIDs = Set(snapshot.map(id))
        let deletedIDs = removedIDs(id)
        var currentByID = Dictionary(current.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })

        for item in snapshot where deletedIDs.contains(id(item)) {
            currentByID[id(item)] = item
        }

        let newItems = current.filter { !snapshotIDs.contains(id($0)) }
        let restoredSnapshotItems = snapshot.compactMap { currentByID[id($0)] }
        return newItems + restoredSnapshotItems
    }

    func performDeferredFileCleanup() {
        deferredFileCleanup?.perform()
    }

    func recordAuditStarted() {
        audit?.record(outcome: .started)
    }

    func recordAuditSucceeded() {
        audit?.record(outcome: .succeeded)
    }
}

@MainActor
extension DataStore {
    func restoreDrawingLinks(_ links: [UUID: [UUID]], at key: WritableKeyPath<ProjectDrawing, [UUID]>) {
        guard !links.isEmpty else { return }
        var drawings = projectDrawings
        for index in drawings.indices {
            guard let removed = links[drawings[index].id] else { continue }
            var current = drawings[index][keyPath: key]
            var existing = Set(current)
            current.append(contentsOf: removed.filter { existing.insert($0).inserted })
            drawings[index][keyPath: key] = current
        }
        replaceProjectDrawings(drawings)
    }

    func mergedUniqueByID<Element: Identifiable>(_ current: [Element], with incoming: [Element]) -> [Element] {
        guard !incoming.isEmpty else { return current }
        var merged = current
        var existingIDs = Set(current.map(\.id))
        for item in incoming where existingIDs.insert(item.id).inserted {
            merged.append(item)
        }
        return merged
    }

    @discardableResult
    func removeElements<Element, ID: Hashable>(
        from current: [Element],
        ids: Set<ID>,
        id: (Element) -> ID,
        replace: ([Element]) -> Void,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<Element> {
        guard !ids.isEmpty else {
            return DataStoreRemovalResult(snapshot: current, removed: [], audit: audit, deferredFileCleanup: deferredFileCleanup)
        }
        return removeElements(
            from: current, where: { ids.contains(id($0)) }, replace: replace, audit: audit,
            deferredFileCleanup: deferredFileCleanup, recordsAuditImmediately: recordsAuditImmediately
        )
    }

    @discardableResult
    func removeElements<Element>(
        from current: [Element],
        where shouldRemove: (Element) -> Bool,
        replace: ([Element]) -> Void,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<Element> {
        let result = DataStoreRemovalResult(
            snapshot: current, removed: current.filter(shouldRemove), audit: audit, deferredFileCleanup: deferredFileCleanup
        )
        guard !result.isEmpty else { return result }
        replace(current.filter { !shouldRemove($0) })
        if recordsAuditImmediately {
            result.recordAuditStarted()
            result.performDeferredFileCleanup()
            result.recordAuditSucceeded()
        }
        return result
    }
}
