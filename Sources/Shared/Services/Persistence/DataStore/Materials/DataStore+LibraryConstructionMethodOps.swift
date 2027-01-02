import Foundation

@MainActor
extension DataStore {
    func mergeConstructionMethodsByID(_ methods: [ConstructionMethod]) {
        replaceConstructionMethods(mergedUniqueByID(constructionMethods, with: methods))
    }

    func upsertConstructionMethod(
        _ method: ConstructionMethod,
        insertAtTopWhenNew: Bool = false
    ) {
        var currentMethods = constructionMethods
        if let index = currentMethods.firstIndex(where: { $0.id == method.id }) {
            currentMethods[index] = method
            replaceConstructionMethods(currentMethods)
            return
        }
        if insertAtTopWhenNew {
            currentMethods.insert(method, at: 0)
        } else {
            currentMethods.append(method)
        }
        replaceConstructionMethods(currentMethods)
    }

    func restoreConstructionMethods(from deletion: DataStoreRemovalResult<ConstructionMethod>) {
        replaceConstructionMethods(deletion.restoredItems(current: constructionMethods, id: \.id))
        guard !deletion.documentMethodLinks.isEmpty else { return }
        var documents = projectDocuments
        let deletedIDs = deletion.removedIDs(\.id)
        for i in documents.indices {
            guard let original = deletion.documentMethodLinks[documents[i].id] else { continue }
            var links = documents[i].linkedConstructionMethodIDs
            for (index, id) in original.enumerated() where deletedIDs.contains(id) && !links.contains(id) {
                links.insert(id, at: min(index, links.count))
            }
            documents[i].linkedConstructionMethodIDs = links
        }
        replaceProjectDocuments(documents)
    }

    @discardableResult
    func removeConstructionMethods(
        ids: Set<UUID>,
        audit: DataStoreDeletionAuditContext? = nil,
        deferredFileCleanup: DataStoreDeferredFileCleanup? = nil,
        recordsAuditImmediately: Bool = false
    ) -> DataStoreRemovalResult<ConstructionMethod> {
        var result = removeElements(
            from: constructionMethods,
            ids: ids,
            id: \.id,
            replace: replaceConstructionMethods,
            audit: audit,
            deferredFileCleanup: deferredFileCleanup,
            recordsAuditImmediately: recordsAuditImmediately
        )
        if !result.isEmpty {
            let removedIDs = Set(result.removed.map(\.id))
            var documents = projectDocuments
            var didChange = false
            for index in documents.indices where documents[index].linkedConstructionMethodIDs.contains(where: removedIDs.contains) {
                result.documentMethodLinks[documents[index].id] = documents[index].linkedConstructionMethodIDs
                documents[index].linkedConstructionMethodIDs.removeAll { removedIDs.contains($0) }
                didChange = true
            }
            if didChange {
                replaceProjectDocuments(documents)
            }
        }
        return result
    }
}
