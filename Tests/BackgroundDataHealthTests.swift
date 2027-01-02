import Testing
import Foundation
@testable import sitekeeper

@MainActor
struct BackgroundDataHealthTests {
    nonisolated private static func summary(
        _ input: DataHealthScanInput, _ reason: DataHealthScanReason, _ includeMetrics: Bool
    ) -> DataHealthScanSummary {
        DataHealthScanSummary(
            scannedAt: Date(), reason: reason,
            missingPhotoFiles: input.siteTodos.count, missingDocumentFiles: 0,
            missingQuickNoteAttachmentFiles: 0, orphanPhotoFiles: 0, orphanDrawingFiles: 0,
            orphanDocumentFiles: 0, orphanQuickNoteAttachmentFiles: 0,
            orphanAttachmentMappings: 0, orphanWarehouseAttachmentMappings: 0,
            danglingDocumentLinks: 0, invalidProjectRefs: 0, storageIssues: 0,
            fileSnapshot: DataHealthScanFileSnapshot(
                missingPhotoFileNames: [], missingDocumentFileNames: [],
                missingQuickNoteAttachmentFileNames: [], orphanPhotoFileNames: [],
                orphanDrawingFileNames: [], orphanDocumentFileNames: [], orphanQuickNoteAttachmentFileNames: []
            ), storageIssueEntries: [], widgetHealth: nil,
            storageUsage: includeMetrics ? .zero : nil
        )
    }

    @Test func healthCleanupOnlyMovesFilesThatAreStillOrphansAndWereInThePreview() {
        func files(_ names: [String]) -> DataHealthScanFileSnapshot {
            DataHealthScanFileSnapshot(
                missingPhotoFileNames: [], missingDocumentFileNames: [], missingQuickNoteAttachmentFileNames: [],
                orphanPhotoFileNames: names, orphanDrawingFileNames: names,
                orphanDocumentFileNames: [], orphanQuickNoteAttachmentFileNames: []
            )
        }
        let preview = files(["old", "kept"])
        let live = files(["kept", "new"])
        let all = preview.orphanCleanupPlan(rechecking: live, selection: nil)
        #expect(all.totalFileCount == 2)
        #expect(all.photoFileNames == ["kept"])
        let single = preview.orphanCleanupPlan(rechecking: live, selection: .init(kind: .drawing, fileName: "kept"))
        #expect(single.totalFileCount == 1)
        #expect(single.drawingFileNames == ["kept"])
        let restored = preview.orphanCleanupPlan(rechecking: live, selection: .init(kind: .photo, fileName: "old"))
        #expect(restored.totalFileCount == 0)
    }

    private func makeStore(worker: DataHealthScanWorker) async throws -> (DataStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("background-health-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = DataStore(storageDirectory: directory, dataHealthWorker: worker)
        await store.awaitInitialLoad()
        store.invalidateDataHealthScan()
        return (store, directory)
    }

    @Test func invalidLinksAreSharedByScanAndRepairWithoutRemovingSameProjectLinks() {
        var project = Project(name: "A", location: "")
        let other = Project(name: "B", location: "")
        var local = ProjectDocument(projectId: project.id, title: "one", fileName: "one.pdf")
        let foreign = ProjectDocument(projectId: other.id, title: "two", fileName: "two.pdf")
        local.replacesDocumentId = local.id
        local.replacedByDocumentId = foreign.id
        local.versionState = .superseded
        project.acceptanceRecords = [ProjectAcceptanceRecord(title: "Inspection", archivedDocumentID: foreign.id)]
        project.changeOrders = [ProjectChangeOrder(title: "Extra", documentIDs: [local.id, foreign.id])]
        let missing = UUID()
        var input = DataHealthScanInput(
            projects: [project, other], projectDocuments: [local, foreign],
            materialSheetDrafts: [MaterialSheetDraft(projectId: missing)],
            projectContacts: [ProjectContact(projectId: project.id, relatedProjectIds: [missing, other.id], name: "Test")]
        )
        let ids: Set<UUID> = [project.id, other.id]
        let invalid = DataHealthScanner.invalidReferences(input, projectIDs: ids)
        #expect(invalid.additional.count == 6)
        input.removeInvalidLinks(invalid.additional)
        #expect(input.projectDocuments[0].versionState == .current)
        #expect(input.projects[0].acceptanceRecords[0].archivedDocumentID == nil)
        #expect(input.projects[0].changeOrders[0].documentIDs == [local.id])
        #expect(input.projectContacts[0].relatedProjectIds == [other.id])
        #expect(input.materialSheetDrafts[0].projectId == nil)
        #expect(DataHealthScanner.invalidReferences(input, projectIDs: ids).additional.isEmpty)
    }

    @Test func workerScansOffTheMainThread() async throws {
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            #expect(!Thread.isMainThread)
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scanned = await store.scanDataHealthNow()
        #expect(scanned != nil)
        #expect(store.latestDataHealthScan == scanned)
        #expect(store.latestDataHealthSnapshot != nil)
    }

    @Test func mutationDuringScanRejectsOldResultAndPreservesMetricsRequest() async throws {
        let started = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            started.continuation.yield(())
            #expect(gate.wait(timeout: .now() + 5) == .success)
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            gate.signal()
            started.continuation.finish()
            store.cancelScheduledSave()
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        let first = Task { await store.scanDataHealthNow() }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        // This MainActor mutation executes while the worker is blocked on its own executor.
        store.projectStore.setSiteTodos([SiteTodo(title: "new revision")])
        gate.signal()
        #expect(await first.value == nil)
        #expect(store.latestDataHealthScan == nil)
        gate.signal()
        let fresh = await store.scanDataHealthNow(reason: .dataChanged, includeSupplementalMetrics: false)
        #expect(fresh?.missingPhotoFiles == 1)
        #expect(fresh?.storageUsage != nil)
    }

    @Test func explicitSaveSchedulingReplacesAnInFlightScan() async throws {
        let started = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            if reason == .manual {
                started.continuation.yield(())
                #expect(gate.wait(timeout: .now() + 5) == .success)
            }
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            gate.signal()
            started.continuation.finish()
            store.cancelScheduledSave()
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        let first = Task { await store.scanDataHealthNow() }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        store.scheduleSave()
        store.cancelScheduledSave()
        let replacement = store.dataHealthScanTask
        gate.signal()
        #expect(await first.value == nil)
        #expect(await replacement?.value != nil)
        #expect(store.latestDataHealthScan?.reason == .dataChanged)
    }

    @Test func newerRequestWinsWithoutDataMutation() async throws {
        let started = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            if reason == .scheduled {
                started.continuation.yield(())
                #expect(gate.wait(timeout: .now() + 5) == .success)
            }
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            gate.signal()
            started.continuation.finish()
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        let first = Task { await store.scanDataHealthNow(reason: .scheduled) }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        store.runDataHealthScanNow(reason: .manual)
        let newest = store.dataHealthScanTask
        gate.signal()
        #expect(await first.value == nil)
        #expect(await newest?.value != nil)
        #expect(store.latestDataHealthScan?.reason == .manual)
    }

    @Test func cancelledCallerDoesNotPublishScan() async throws {
        let started = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            started.continuation.yield(())
            #expect(gate.wait(timeout: .now() + 5) == .success)
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            gate.signal()
            started.continuation.finish()
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        let scan = Task { await store.scanDataHealthNow() }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        scan.cancel()
        gate.signal()
        #expect(await scan.value == nil)
        #expect(store.latestDataHealthScan == nil)
    }

    @Test func unchangedAutomaticScanKeepsPublishedSnapshotAndUpdatesFreshness() async throws {
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        _ = await store.scanDataHealthNow()
        let published = store.latestDataHealthScan
        let snapshot = store.latestDataHealthSnapshot
        let automatic = await store.scanDataHealthNow(reason: .dataChanged, includeSupplementalMetrics: false)
        #expect(automatic != nil)
        #expect(store.latestDataHealthScan == published)
        #expect(store.latestDataHealthSnapshot == snapshot)
        #expect(store.dataHealthLastCompletedAt == automatic?.scannedAt)
        store.scheduleDataHealthScanIfStale(maxAge: 60)
        #expect(store.dataHealthScanTask == nil)
    }

    @Test func restoreAndFailedLoadDoNotStartScans() async throws {
        let worker = DataHealthScanWorker { input, reason, includeMetrics in
            Issue.record("Scan must not start while persistence is unavailable")
            return Self.summary(input, reason, includeMetrics)
        }
        let (store, directory) = try await makeStore(worker: worker)
        defer {
            store.invalidateDataHealthScan()
            try? FileManager.default.removeItem(at: directory)
        }
        store.isApplyingBackup = true
        #expect(await store.scanDataHealthNow() == nil)
        #expect(store.dataHealthScanTask == nil)
        store.isApplyingBackup = false
        store.setLoadState(.failed)
        #expect(await store.scanDataHealthNow() == nil)
        #expect(store.dataHealthScanTask == nil)
    }
}

extension BackgroundDataHealthTests {
    @Test func crossProjectFinancialLinksAndDrawingAnchorsUseTheSameScanKeys() {
        let first = Project(name: "A", location: ""), other = Project(name: "B", location: "")
        let external = ProjectDocument(projectId: other.id, title: "B", fileName: "b.pdf")
        let record = ProjectFinancialRecord(projectId: first.id, linkedDocumentIds: [external.id])
        let document = ProjectDocument(projectId: other.id, title: "B2", fileName: "b2.pdf", linkedFinancialRecordId: record.id)
        let movement = ProjectWarehouseMovement(projectId: first.id, linkedDocumentIds: [external.id])
        var plan = ProjectDrawing(projectId: first.id, name: "A", fileName: "a.dxf", fileType: "dxf", linkedDocumentIDs: [external.id])
        let reference = ProjectDrawing(projectId: first.id, name: "Ref", fileName: "ref.dxf", fileType: "dxf")
        plan.cadWorkspace = CADWorkspace(references: ["self.dxf": plan.id, "ref.dxf": reference.id])
        var todo = SiteTodo(title: "Check", projectId: other.id)
        todo.cadAnchor = CADAnchor(drawingID: plan.id, version: "V1", location: "(1,2)", x: 1, y: 2)
        var input = DataHealthScanInput(projects: [first, other], siteTodos: [todo],
                                        projectDocuments: [external, document], projectFinancialRecords: [record],
                                        projectWarehouseMovements: [movement], projectDrawings: [plan, reference])
        let findings = DataHealthScanner.invalidReferences(input, projectIDs: [first.id, other.id])
        #expect(findings.financial.contains(.init(record.id, external.id)))
        #expect(findings.warehouse.contains(.init(movement.id, external.id)))
        #expect(findings.documents.contains(.init(document.id, record.id)))
        #expect(findings.additional.count == 3)
        input.removeInvalidLinks(findings.additional)
        #expect(input.projectDrawings[0].cadWorkspace?.references == ["ref.dxf": reference.id])
        #expect(input.projectDrawings[0].linkedDocumentIDs.isEmpty)
        #expect(input.siteTodos[0].cadAnchor == nil)
    }
}
