import Foundation

extension ProjectStore {
    func appendActivityElement<Value>(
        _ value: Value,
        collectionName: String,
        to itemsKeyPath: ReferenceWritableKeyPath<ProjectStore, [Value]>,
        groupedKeyPath: ReferenceWritableKeyPath<ProjectStore, [UUID: [Value]]>,
        projectID: (Value) -> UUID?,
        atTop: Bool = false,
        refreshesFileSearch: Bool = false,
        refreshesDueReminder: Bool = false
    ) {
        performIncrementalActivityUpdate {
            if atTop {
                self[keyPath: itemsKeyPath].insert(value, at: 0)
            } else {
                self[keyPath: itemsKeyPath].append(value)
            }
            if let pid = projectID(value) {
                if atTop {
                    self[keyPath: groupedKeyPath][pid, default: []].insert(value, at: 0)
                } else {
                    self[keyPath: groupedKeyPath][pid, default: []].append(value)
                }
                markActivityForRebuild(pid)
            }
        }
        finishIncrementalActivityUpdate(collectionName, fileSearch: refreshesFileSearch, dueReminder: refreshesDueReminder)
    }

    @discardableResult
    func updateActivityElement<Value: Identifiable>(
        _ value: Value,
        collectionName: String,
        in itemsKeyPath: ReferenceWritableKeyPath<ProjectStore, [Value]>,
        groupedKeyPath: ReferenceWritableKeyPath<ProjectStore, [UUID: [Value]]>,
        projectID: (Value) -> UUID?,
        activityEqual: (Value, Value) -> Bool,
        refreshesFileSearch: Bool = false,
        refreshesDueReminder: Bool = false
    ) -> Bool where Value.ID == UUID {
        let index: Int
        if let hint = editedIndex(for: collectionName),
           self[keyPath: itemsKeyPath].indices.contains(hint),
           self[keyPath: itemsKeyPath][hint].id == value.id {
            index = hint
        } else if let found = self[keyPath: itemsKeyPath].firstIndex(where: { $0.id == value.id }) {
            index = found
        } else {
            return false
        }
        let old = self[keyPath: itemsKeyPath][index]
        let oldProjectID = projectID(old)
        let newProjectID = projectID(value)

        performIncrementalActivityUpdate {
            self[keyPath: itemsKeyPath][index] = value
            if oldProjectID == newProjectID {
                if let pid = newProjectID {
                    var bucket = self[keyPath: groupedKeyPath][pid] ?? []
                    if let bucketIndex = bucket.firstIndex(where: { $0.id == value.id }) {
                        bucket[bucketIndex] = value
                        self[keyPath: groupedKeyPath][pid] = bucket
                    } else {
                        self[keyPath: groupedKeyPath][pid] = self[keyPath: itemsKeyPath].filter { projectID($0) == pid }
                    }
                    if !activityEqual(old, value) {
                        markActivityForRebuild(pid)
                    }
                }
            } else {
                if let oldPID = oldProjectID {
                    var oldBucket = self[keyPath: groupedKeyPath][oldPID] ?? []
                    oldBucket.removeAll { $0.id == value.id }
                    self[keyPath: groupedKeyPath][oldPID] = oldBucket.isEmpty ? nil : oldBucket
                    markActivityForRebuild(oldPID)
                }
                if let newPID = newProjectID {
                    self[keyPath: groupedKeyPath][newPID] = self[keyPath: itemsKeyPath].filter { projectID($0) == newPID }
                    markActivityForRebuild(newPID)
                }
            }
        }
        finishIncrementalActivityUpdate(collectionName, replacedAt: index, fileSearch: refreshesFileSearch, dueReminder: refreshesDueReminder)
        return true
    }
}
