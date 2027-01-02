import Foundation
import Testing
@testable import sitekeeper

extension BackupPersistenceSafetyTests {
    @Test func recoveryUsesLastDistinctSaveOnlyAfterConfirmationAndKeepsDamagedFile() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let previous = url.appendingPathExtension("prev")
        let actor = DataStorePersistenceActor(storeURL: url)
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "First"))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "Second"))
        let expected = try Data(contentsOf: url)
        let latest = TestFixtures.projectSnapshot(projectName: "Third")
        try await actor.persist(snapshot: latest)
        #expect(try await actor.persist(snapshot: latest) == false)
        #expect(try Data(contentsOf: previous) == expected)
        #expect(try await actor.previousVersionOffer() == nil)
        let corrupt = Data("damaged database".utf8)
        try corrupt.write(to: url, options: .atomic)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let preview = try await store.persistenceActor.previousVersionOffer()
        let offer = try #require(preview)
        #expect(store.loadState == .failed)
        #expect(offer.projectCount == 1)
        #expect(try Data(contentsOf: url) == corrupt)
        try await store.restorePreviousVersion(offer)
        #expect(store.canEditBusinessData)
        #expect(store.projects.map(\.name) == ["Second"])
        #expect(try Data(contentsOf: url) == expected)
        let copies = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sitekeeper_before_recovery_") }
        #expect(try Data(contentsOf: #require(copies.first)) == corrupt)
        await #expect(throws: StorePreviousVersion.Failure.changed) {
            try await store.restorePreviousVersion(offer)
        }
    }

    @Test func rechecksBothFilesAfterPreviewAndRefusesFutureSchema() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "Original"))
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "Updated"))
        try FileManager.default.removeItem(at: url)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        #expect(store.loadState == .failed)
        let preview = try await store.persistenceActor.previousVersionOffer()
        let offer = try #require(preview)
        let newer = Data(#"{"schemaVersion":1000}"#.utf8)
        try newer.write(to: url, options: .atomic)
        await #expect(throws: StorePreviousVersion.Failure.changed) {
            try await store.restorePreviousVersion(offer)
        }
        #expect(try Data(contentsOf: url) == newer)
        store.loadAsync()
        await store.awaitInitialLoad()
        #expect(try await store.persistenceActor.previousVersionOffer() == nil)
        try FileManager.default.removeItem(at: url)
        store.loadAsync()
        await store.awaitInitialLoad()
        let different = try JSONEncoder().encode(TestFixtures.projectSnapshot(projectName: "Unverified"))
        try different.write(to: url.appendingPathExtension("prev"))
        await #expect(throws: StorePreviousVersion.Failure.unavailable) {
            try await store.restorePreviousVersion(offer)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func previousCopyWithMissingAttachmentCannotReplaceCorruptStore() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        var original = TestFixtures.projectSnapshot(projectName: "Missing attachment")
        original.quickNotes = [QuickNote(attachments: [
            QuickNoteAttachment(kind: .file, fileName: "\(UUID().uuidString).pdf")
        ])]
        try await actor.persist(snapshot: original)
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "No attachments"))
        let corrupt = Data("corrupt".utf8)
        try corrupt.write(to: url, options: .atomic)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        await #expect(throws: StorePreviousVersion.Failure.unavailable) {
            _ = try await store.persistenceActor.previousVersionOffer()
        }
        #expect(try Data(contentsOf: url) == corrupt)
    }

    @Test func replacingDatabaseAndClearingNeverRetainOldRecoveryCopy() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let url = store.storeURL
        let previous = url.appendingPathExtension("prev")
        let actor = store.persistenceActor
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "First"))
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "Second"))
        let first = try Data(contentsOf: previous)
        try Data("broken".utf8).write(to: url, options: .atomic)
        try await actor.persist(snapshot: TestFixtures.projectSnapshot(projectName: "Third"))
        #expect(try Data(contentsOf: previous) == first)
        let replacement = TestFixtures.projectSnapshot(projectName: "New library")
        store.applyLoadedSnapshot(replacement)
        try await store.persistAppliedBackup(encodedData: BackupArchiveRestoreJournal.encodeMetadata(replacement))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        store.replaceProjects([])
        try await store.flushSaveOrThrow()
        #expect(FileManager.default.fileExists(atPath: previous.path))
        #expect(await store.clearAllBusinessDataAsync(deleteStoredFiles: false))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        try first.write(to: previous)
        try first.write(to: previous.appendingPathExtension("pending"))
        try DataStoreDeferredFileCleanup.removePrivateCopies(in: directory)
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        #expect(!FileManager.default.fileExists(atPath: previous.appendingPathExtension("pending").path))
    }

    @Test func failedDatabaseReplacementDoesNotDestroyTheOnlyRecoveryCopy() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try Data([0]).write(to: url.appendingPathComponent("obstruction"))
        let previous = url.appendingPathExtension("prev")
        let expected = try JSONEncoder().encode(TestFixtures.projectSnapshot(projectName: "Keep"))
        try expected.write(to: previous)
        #expect(throws: (any Error).self) {
            try StorePreviousVersion(storeURL: url).writePrimary(Data([1]), policy: .discard)
        }
        #expect(try Data(contentsOf: previous) == expected)
        #expect(!FileManager.default.fileExists(atPath: previous.appendingPathExtension("pending").path))
    }
}

extension BackupPersistenceSafetyTests {
    @Test func confirmedRestorePreservesCorruptOriginalAndUnlocksSaving() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let corrupt = Data("original-corrupt-bytes".utf8)
        try corrupt.write(to: url)
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        var snapshot = TestFixtures.projectSnapshot(projectName: "备份恢复项目")
        snapshot.materialSheetDrafts = [MaterialSheetDraft(title: "备份草稿")]
        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer { try? FileManager.default.removeItem(at: archive.fileURL) }
        let transaction = try BackupArchiveService.prepareEmbeddedFileRestore(from: archive.fileURL)
        _ = try await BackupImportCoordinator.commitAndPersistImport(
            restoreTransaction: transaction, importedSnapshot: snapshot,
            previousSnapshot: store.makeSnapshot(includePhotoFiles: false),
            importMode: .overwrite, store: store, sourceFileName: archive.fileURL.lastPathComponent
        )
        #expect(store.loadState == .ready)
        #expect(store.persistenceErrorMessage == nil)
        let preserved = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sitekeeper_before_recovery_") }
        #expect(preserved.count == 1)
        #expect(try Data(contentsOf: #require(preserved.first)) == corrupt)
        let reloaded = DataStore(storageDirectory: directory)
        await reloaded.awaitInitialLoad()
        #expect(reloaded.projects.first?.name == "备份恢复项目")
        #expect(reloaded.materialSheetDrafts.first?.title == "备份草稿")
    }

    @Test func mergeDraftsKeepsLocalConflictsAndAddsIncomingIDs() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        let existing = MaterialSheetDraft(title: "本地版本")
        store.replaceMaterialSheetDrafts([existing])
        var snapshot = TestFixtures.projectSnapshot(projectName: "草稿合并")
        snapshot.materialSheetDrafts = [MaterialSheetDraft(id: existing.id, title: "冲突版本"), MaterialSheetDraft(title: "新增草稿")]
        BackupImportCoordinator.applyImportMetadata(snapshot: snapshot, mode: .merge, store: store)
        #expect(store.materialSheetDrafts.map(\.title) == ["本地版本", "新增草稿"])
        try await store.flushSaveOrThrow()
        let reloaded = DataStore(storageDirectory: directory)
        await reloaded.awaitInitialLoad()
        #expect(reloaded.materialSheetDrafts.map(\.title) == ["本地版本", "新增草稿"])
    }

    @Test func persistenceRecreatesMissingFileWhenSnapshotMatchesCache() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        let snapshot = TestFixtures.projectSnapshot(projectName: "相同快照")
        #expect(try await actor.persist(snapshot: snapshot))
        try FileManager.default.removeItem(at: url)
        #expect(try await actor.persist(snapshot: snapshot))
        #expect(try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: url)).projects.first?.name == "相同快照")
    }

    @Test func persistenceDoesNotTreatExternallyReplacedBytesAsANoOp() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        let snapshot = TestFixtures.projectSnapshot(projectName: "应保存快照")
        #expect(try await actor.persist(snapshot: snapshot))
        try JSONEncoder().encode(TestFixtures.projectSnapshot(projectName: "外部替换内容")).write(to: url, options: .atomic)
        #expect(try await actor.persist(snapshot: snapshot))
        #expect(try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: url)).projects.first?.name == "应保存快照")
        #expect(try await actor.persist(snapshot: snapshot) == false)
    }

    @Test func recoveryBypassesCacheAndPreservesExternallyChangedOriginal() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        let snapshot = TestFixtures.projectSnapshot(projectName: "恢复快照")
        #expect(try await actor.persist(snapshot: snapshot))
        let corrupt = Data("changed-original".utf8)
        try corrupt.write(to: url, options: .atomic)
        #expect(try await actor.persist(snapshot: snapshot, preservingExistingFile: true))
        let preserved = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sitekeeper_before_recovery_") }
        #expect(preserved.count == 1)
        #expect(try Data(contentsOf: #require(preserved.first)) == corrupt)
    }

    @Test func failedReadInvalidatesCacheBeforeRecovery() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: url)
        let snapshot = TestFixtures.projectSnapshot(projectName: "读取失败后恢复")
        #expect(try await actor.persist(snapshot: snapshot))
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        do {
            _ = try await actor.loadSnapshot()
            Issue.record("Reading a directory as store data must fail")
        } catch {}
        // The original obstruction is resolved before retrying the same snapshot.
        try FileManager.default.removeItem(at: url)
        #expect(try await actor.persist(snapshot: snapshot, preservingExistingFile: true))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func cancelledFlushSaveReArmsAutosaveForUnpersistedMutations() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()

        store.replaceProjects([Project(name: "取消刷新仍需保存", location: "", status: .active)])
        #expect(store.hasUnpersistedMutations)

        let cancelledTask = Task { @MainActor in
            await store.flushSave()
        }
        cancelledTask.cancel()
        await cancelledTask.value

        if store.hasUnpersistedMutations {
            #expect(store.scheduledSaveTask != nil)
            try await store.flushSaveOrThrow()
        }
        #expect(!store.hasUnpersistedMutations)
        let persisted = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: store.storeURL))
        #expect(persisted.projects.first?.name == "取消刷新仍需保存")
    }

    @Test func repeatedCorruptLoadRetriesReuseExistingPreservedCopy() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("same-corrupt-payload".utf8).write(to: directory.appendingPathComponent("sitekeeper.json"))
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        store.loadAsync()
        await store.awaitInitialLoad()
        let copies = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sitekeeper_corrupt_") }
        #expect(copies.count == 1)
    }

    @Test func persistenceActorRejectsStaleRevisionAndAllowsHigherEpoch() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("sitekeeper.json")
        let actor = DataStorePersistenceActor(storeURL: storeURL)

        let rev2 = TestFixtures.projectSnapshot(projectName: "Revision 2")
        let rev1 = TestFixtures.projectSnapshot(projectName: "Stale Revision 1")
        let epoch2 = TestFixtures.projectSnapshot(projectName: "Restored Epoch 2")

        #expect(try await actor.persist(snapshot: rev2, epoch: 1, revision: 2) == true)
        #expect(try await actor.persist(snapshot: rev1, epoch: 1, revision: 1) == false)

        let afterStale = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: storeURL))
        #expect(afterStale.projects.first?.name == "Revision 2")

        #expect(try await actor.persist(snapshot: epoch2, epoch: 2, revision: 0) == true)
        let afterEpoch2 = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: storeURL))
        #expect(afterEpoch2.projects.first?.name == "Restored Epoch 2")
    }

    @Test func persistAppliedBackupDrainsInFlightFlushAndSupersedesIt() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()
        store.replaceProjects([Project(name: "Local Before Restore", location: "", status: .active)])

        let flushTask = Task { @MainActor in
            try? await store.flushSaveOrThrow()
        }
        let restored = TestFixtures.projectSnapshot(projectName: "Restored Snapshot")
        store.applyLoadedSnapshot(restored)
        try await store.persistAppliedBackup()
        await flushTask.value

        let onDisk = try JSONDecoder().decode(BackupSnapshot.self, from: Data(contentsOf: store.storeURL))
        #expect(onDisk.projects.map(\.name) == ["Restored Snapshot"])
    }
}

extension BackupPersistenceSafetyTests {
    @Test func unchangedFlushReusesMutationTimestampAndDigestSkipsRewrite() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DataStore(storageDirectory: directory)
        await store.awaitInitialLoad()

        store.replaceProjects([Project(name: "Stable Timestamp", location: "", status: .active)])
        try await store.flushSaveOrThrow()
        #expect(!store.hasPendingPersistenceWork)

        let firstBytes = try Data(contentsOf: store.storeURL)
        let firstSnapshot = try JSONDecoder().decode(BackupSnapshot.self, from: firstBytes)
        let stableTimestamp = store.lastMutationTimestamp
        #expect(firstSnapshot.backupCreatedAt == stableTimestamp)

        let secondDidWrite = try await store.persistenceActor.persist(
            snapshot: store.makeSnapshot(includePhotoFiles: false, backupCreatedAt: store.lastMutationTimestamp),
            versions: store.persistenceVersions,
            epoch: store.persistenceEpoch,
            revision: store.mutationRevision
        )
        #expect(!secondDidWrite)
        try await store.flushSaveOrThrow()
        #expect(try Data(contentsOf: store.storeURL) == firstBytes)
    }
}
