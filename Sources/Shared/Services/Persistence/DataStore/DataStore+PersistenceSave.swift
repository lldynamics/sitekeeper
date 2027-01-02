import Foundation

extension DataStore {
    func cancelAndDrainInFlightPersistence() async {
        cancelScheduledSave()
        while persistTask != nil || !activeFlushTasks.isEmpty {
            if let inFlightPersistTask = persistTask {
                persistTask = nil
                inFlightPersistTask.cancel()
                _ = await inFlightPersistTask.result
            }
            let flushes = Array(activeFlushTasks.values)
            for task in flushes {
                task.cancel()
            }
            for task in flushes {
                _ = await task.result
            }
        }
    }

    private func runTrackedFlush(
        snapshot: BackupSnapshot,
        versions: [String: UInt64],
        edits: [String: SnapshotSectionEncoder.Edit],
        epoch: UInt64,
        revision: UInt64
    ) async throws {
        let persistenceActor = self.persistenceActor
        let flushToken = UUID()
        let flushTask = Task {
            try await persistenceActor.persist(
                snapshot: snapshot, versions: versions, edits: edits, epoch: epoch, revision: revision
            )
            return ()
        }
        activeFlushTasks[flushToken] = flushTask
        defer { activeFlushTasks.removeValue(forKey: flushToken) }
        try await withTaskCancellationHandler {
            try await flushTask.value
        } onCancel: {
            flushTask.cancel()
        }
    }

    func flushSaveOrThrow() async throws {
        let previousFirstMutationAt = autosaveFirstMutationAt
        let hadPendingAutosave = autosaveLastMutationAt != nil
        cancelScheduledSave()
        persistTask?.cancel()
        await awaitInitialLoad()
        guard loadState == .ready, !isApplyingBackup else {
            throw PersistenceBlockedError(message: persistenceErrorMessage)
        }
        let targetEpoch = persistenceEpoch
        let targetRevision = mutationRevision
        let versions = persistenceVersions
        let edits = persistenceEdits
        let snapshot = makeSnapshot(includePhotoFiles: false, backupCreatedAt: lastMutationTimestamp)
        do {
            try await runTrackedFlush(
                snapshot: snapshot,
                versions: versions,
                edits: edits,
                epoch: targetEpoch,
                revision: targetRevision
            )
        } catch let error as CancellationError {
            if loadState == .ready, !isApplyingBackup, hadPendingAutosave || hasUnpersistedMutations {
                if autosaveFirstMutationAt == nil {
                    autosaveFirstMutationAt = previousFirstMutationAt ?? autosaveClock.now
                }
                scheduleSave()
            }
            throw error
        } catch {
            persistenceErrorMessage = String(
                format: AppLocalization.string("保存本地数据失败：%@"),
                error.localizedDescription
            )
            throw error
        }
        if targetEpoch == persistenceEpoch, targetRevision > lastPersistedMutationRevision {
            lastPersistedMutationRevision = targetRevision
        }
        persistenceErrorMessage = nil
        publishWidgetData()
        scheduleDataHealthScan(reason: .dataChanged)
    }

    func flushSave() async {
        do {
            try await flushSaveOrThrow()
        } catch {
            // Actual save failures are reported by flushSaveOrThrow; cancellation re-arms autosave.
        }
    }

    func save(includePhotoFiles: Bool = false) {
        if let initialLoadTask, !initialLoadTask.isCancelled {
            needsSaveAfterInitialLoad = true
            return
        }
        guard loadState == .ready, !isApplyingBackup else { return }
        let targetEpoch = persistenceEpoch
        let targetRevision = mutationRevision
        let versions = persistenceVersions
        let edits = persistenceEdits
        let snapshot = makeSnapshot(includePhotoFiles: includePhotoFiles, backupCreatedAt: lastMutationTimestamp)
        latestPersistToken += 1
        let persistToken = latestPersistToken
        let persistenceActor = self.persistenceActor

        persistTask?.cancel()
        persistTask = Task(priority: .utility) {
            do {
                try await persistenceActor.persist(
                    snapshot: snapshot,
                    versions: versions,
                    edits: edits,
                    epoch: targetEpoch,
                    revision: targetRevision
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.latestPersistToken == persistToken {
                        self.persistTask = nil
                    }
                    guard targetEpoch == self.persistenceEpoch,
                          targetRevision > self.lastPersistedMutationRevision else { return }
                    if self.latestPersistToken == persistToken { self.persistenceErrorMessage = nil }
                    self.lastPersistedMutationRevision = targetRevision
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.latestPersistToken == persistToken {
                        self.persistTask = nil
                    }
                    guard !Task.isCancelled,
                          persistToken == self.latestPersistToken else { return }
                    self.persistenceErrorMessage = String(
                        format: AppLocalization.string("保存本地数据失败：%@"),
                        error.localizedDescription
                    )
                }
            }
        }
        scheduleWidgetDataPublish()
        scheduleDataHealthScan(reason: .dataChanged)
    }
}

extension DataStore {
    struct PersistenceBlockedError: LocalizedError {
        let message: String?
        var errorDescription: String? {
            message ?? AppLocalization.string("本地数据尚未安全加载或正在恢复，已暂停保存。")
        }
    }

    /// Only a user-confirmed backup transaction may replace a store that failed to load.
    func persistAppliedBackup(
        encodedData: Data? = nil, previousPolicy: StorePreviousVersion.Policy = .discard
    ) async throws {
        await cancelAndDrainInFlightPersistence()
        try Task.checkCancellation()
        let wasFailed = loadState == .failed
        persistenceEpoch &+= 1
        let appliedEpoch = persistenceEpoch
        let appliedRevision = mutationRevision
        if let encodedData {
            try await persistenceActor.persistPreparedBackup(
                data: encodedData, preservingExistingFile: wasFailed, previousPolicy: previousPolicy,
                dateProvenance: legacyDateProvenance,
                respectRestoreReserve: true, epoch: appliedEpoch, revision: appliedRevision
            )
        } else {
            try await persistenceActor.persist(
                snapshot: makeSnapshot(includePhotoFiles: false), preservingExistingFile: wasFailed,
                previousPolicy: previousPolicy, epoch: appliedEpoch, revision: appliedRevision
            )
        }
        setLoadState(.ready)
        lastPersistedMutationRevision = appliedRevision
        persistenceErrorMessage = nil
        publishWidgetData()
        scheduleDataHealthScan(reason: .dataChanged)
    }
}
