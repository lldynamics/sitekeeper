import Foundation
import PDFKit
import Testing
@testable import sitekeeper

struct Batch3CapabilitiesTests {
    @Test func ganttLayoutEngineComputesBoundsCriticalTasksAndRendersLandscapePDF() throws {
        let project = Project(name: "A栋机电安装", location: "上海")
        let today = try #require(CalendarDay(year: 2026, month: 12, day: 15))
        let doneTask = ProgressTask(
            projectId: project.id,
            title: "桥架预埋",
            startDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 1))),
            dueDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 8))),
            completion: 1.0,
            note: ""
        )
        let overdueTask = ProgressTask(
            projectId: project.id,
            title: "主干电缆敷设",
            startDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 5))),
            dueDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 12))),
            completion: 0.5,
            note: "待复验"
        )
        let deadlineTask = ProgressTask(
            projectId: project.id,
            title: "配电箱调试送电",
            startDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 14))),
            dueDate: .day(try #require(CalendarDay(year: 2026, month: 12, day: 28))),
            completion: 0.2,
            note: ""
        )

        let plan = try #require(ProgressGanttLayoutEngine.build(
            projects: [project],
            tasks: [doneTask, overdueTask, deadlineTask],
            granularity: .week,
            today: today
        ))
        #expect(plan.totalTaskCount == 3)
        #expect(plan.completedCount == 1)
        #expect(plan.overdueCount == 1)
        #expect(plan.todayOffsetX != nil)
        #expect(plan.groups.count == 1)
        let items = plan.groups[0].tasks
        #expect(items.first(where: { $0.id == overdueTask.id })?.isOverdue == true)
        #expect(items.first(where: { $0.id == overdueTask.id })?.isCritical == true)
        #expect(items.first(where: { $0.id == deadlineTask.id })?.isCritical == true)
        #expect(items.first(where: { $0.id == doneTask.id })?.isCritical == false)

        let pdfData = ProgressGanttPDFBuilder.makePDF(plan: plan, title: project.name, generatedAt: "2026-12-15 10:00")
        let pdf = try #require(PDFDocument(data: pdfData))
        #expect(pdf.pageCount >= 1)
        let bounds = try #require(pdf.page(at: 0)?.bounds(for: .mediaBox))
        #expect(bounds.width > bounds.height) // Landscape A4
        let text = try #require(pdf.page(at: 0)?.string)
        #expect(text.contains("A栋机电安装"))
        #expect(text.contains("配电箱调试送电"))
    }

    @Test func incrementalBackupStoreDeduplicatesMaterializesValidV3ArchiveAndPrunesOrphans() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-inc-test-\(UUID().uuidString)", isDirectory: true)
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let storeDir = root.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let drawingName = "plan-v1.dxf"
        let docName = "invoice-1.pdf"
        let drawingData = Data(String(repeating: "0\nLINE\n10\n0\n20\n0\n", count: 80).utf8)
        let docData = Data(String(repeating: "%PDF-1.4 sample content\n", count: 60).utf8)
        try drawingData.write(to: srcDir.appendingPathComponent(drawingName))
        try docData.write(to: srcDir.appendingPathComponent(docName))

        let project = Project(name: "增量测试项目", location: "杭州")
        var snapshot = RepositoryTestFixture.sample()
        snapshot.projects = [project]
        snapshot.dailyLogs = []
        snapshot.siteTodos = []
        snapshot.quickNotes = []
        snapshot.constructionMethods = []
        snapshot.projectDrawings = [ProjectDrawing(projectId: project.id, name: "一层平面", fileName: drawingName, fileType: "dxf")]
        snapshot.projectDocuments = [ProjectDocument(projectId: project.id, title: "发票", fileName: docName, fileType: "pdf")]

        let resolver: (IncrementalBlobFamily, String) -> URL = { _, name in
            srcDir.appendingPathComponent(name)
        }

        // Snapshot 1: baseline writes all attachments
        let first = try IncrementalBackupStore.createSnapshot(from: snapshot, in: storeDir, attachmentResolver: resolver)
        #expect(first.delta.writtenBlobCount == 2)
        #expect(first.delta.reusedBlobCount == 0)
        #expect(first.manifest.missingFiles.isEmpty)

        // Snapshot 2: unchanged attachments are 100% deduplicated
        let second = try IncrementalBackupStore.createSnapshot(from: snapshot, in: storeDir, attachmentResolver: resolver)
        #expect(second.delta.writtenBlobCount == 0)
        #expect(second.delta.reusedBlobCount == 2)
        #expect(second.delta.deduplicationRatio == 1.0)
        #expect(second.manifest.baseSnapshotID == first.manifest.snapshotID)

        // Snapshot 3: replace drawing with v2 -> only 1 new blob written
        let drawingV2Name = "plan-v2.dxf"
        try Data("0\nSECTION\nUPDATED\n".utf8).write(to: srcDir.appendingPathComponent(drawingV2Name))
        snapshot.projectDrawings = [ProjectDrawing(projectId: project.id, name: "一层平面V2", fileName: drawingV2Name, fileType: "dxf")]
        let third = try IncrementalBackupStore.createSnapshot(from: snapshot, in: storeDir, attachmentResolver: resolver)
        #expect(third.delta.writtenBlobCount == 1)
        #expect(third.delta.reusedBlobCount == 1)

        // Materialize snapshot 3 into standard v3 .zip and validate via BackupArchiveService
        let archiveURL = try IncrementalBackupStore.materializeFullArchive(snapshotID: third.manifest.snapshotID, in: storeDir)
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        let archiveManifest = try BackupArchiveService.validateArchive(at: archiveURL)
        #expect(archiveManifest.schemaVersion == BackupSnapshot.currentSchemaVersion)

        // Prune keeping only latest 1 snapshot -> old v1 drawing + old metadata blobs reclaimed
        let pruneReport = try IncrementalBackupStore.pruneSnapshots(in: storeDir, keepMostRecent: 1)
        #expect(pruneReport.removedSnapshots == 2)
        #expect(pruneReport.reclaimedBlobs >= 2)
        #expect(try IncrementalBackupStore.listSnapshots(in: storeDir).count == 1)
    }

    @Test func incomingExternalFileServiceClassifiesStagesAndCleansUp() throws {
        #expect(IncomingExternalFileService.classify(fileExtension: "DWG") == .cadDrawing)
        #expect(IncomingExternalFileService.classify(fileExtension: "dxf") == .cadDrawing)
        #expect(IncomingExternalFileService.classify(fileExtension: "pdf") == .pdf)
        #expect(IncomingExternalFileService.classify(fileExtension: "HEIC") == .image)
        #expect(IncomingExternalFileService.classify(fileExtension: "zip") == .backupArchive)
        #expect(IncomingFileKind.cadDrawing.defaultTarget == .drawing)
        #expect(IncomingFileKind.image.defaultTarget == .receiptOCR)

        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("sk-in-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let src = tmpRoot.appendingPathComponent("一层配电图.dxf")
        let payload = Data("0\nEOF\n".utf8)
        try payload.write(to: src)

        let staged = try IncomingExternalFileService.stageIncomingFile(from: src, stagingDirectory: tmpRoot.appendingPathComponent("inbox"))
        #expect(staged.kind == .cadDrawing)
        #expect(staged.suggestedTitle == "一层配电图")
        #expect(staged.byteSize == payload.count)
        #expect(FileManager.default.fileExists(atPath: staged.stagedURL.path))

        IncomingExternalFileService.cleanupStagedFile(staged)
        #expect(!FileManager.default.fileExists(atPath: staged.stagedURL.path))
    }
}

// MARK: - Scheduled backup and profitability reports

extension Batch3CapabilitiesTests {
    @Test func incomingBackupConsumesOnlyTheSuccessfulSystemCopyAndRejectsSymlinks() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        let stage = root.appendingPathComponent("staging", isDirectory: true)
        try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let copy = inbox.appendingPathComponent("backup.skbackup")
        let original = root.appendingPathComponent("backup.skbackup")
        let link = inbox.appendingPathComponent("link.zip")
        let snapshot = BackupSnapshot(materialItems: [], quoteItems: [], laborRecords: [],
                                      projects: [Project(name: "Inbox", location: "")], dailyLogs: [], historyRecords: [], templates: [])
        let archive = try BackupArchiveService.makeArchive(from: snapshot)
        defer { try? manager.removeItem(at: archive.fileURL) }
        let payload = try Data(contentsOf: archive.fileURL)
        try payload.write(to: copy)
        try payload.write(to: original)
        try manager.createSymbolicLink(at: link, withDestinationURL: original)
        #expect(throws: (any Error).self) {
            _ = try IncomingExternalFileService.stageIncomingFile(from: link, stagingDirectory: stage, documentsDirectory: root)
        }
        #expect(throws: (any Error).self) {
            _ = try IncomingExternalFileService.stageIncomingFile(from: copy, stagingDirectory: stage, maximumBytes: 2, documentsDirectory: root)
        }
        #expect(try Data(contentsOf: copy) == payload)
        let staged = try IncomingExternalFileService.stageIncomingFile(from: copy, stagingDirectory: stage, documentsDirectory: root)
        #expect(staged.kind == .backupArchive)
        #expect(staged.stagedURL.pathExtension == "zip")
        let preview = try BackupArchiveService.previewBackup(from: staged.stagedURL)
        #expect(preview.snapshot.projects.map(\.id) == snapshot.projects.map(\.id))
        #expect(!manager.fileExists(atPath: copy.path))
        #expect(try Data(contentsOf: staged.stagedURL) == payload)
        _ = try IncomingExternalFileService.stageIncomingFile(from: original, stagingDirectory: stage, documentsDirectory: root)
        try IncomingExternalFileService.clearInboxes(documentsDirectory: root, stagingDirectory: stage)
        #expect(try manager.contentsOfDirectory(atPath: inbox.path).isEmpty)
        #expect(try manager.contentsOfDirectory(atPath: stage.path).isEmpty)
        #expect(try Data(contentsOf: original) == payload)
    }

    @Test func incrementalAutoBackupSchedulerSkipsNotDueAndUnchangedSnapshots() async throws {
        let now = Date(timeIntervalSince1970: 1_798_300_000)
        verifyBackupSchedule(now: now)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sk-auto-inc-\(UUID().uuidString)", isDirectory: true)
        let storeDir = root.appendingPathComponent("store", isDirectory: true)
        try FileManager.default.createDirectory(at: storeDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var snapshot = emptyAttachmentSnapshot()

        let scheduler = IncrementalAutoBackupScheduler()
        let notDue = await scheduler.runIfDue(
            snapshot: snapshot,
            storeDirectory: storeDir,
            now: now,
            lastRunAt: now.addingTimeInterval(-1000),
            intervalHours: 24
        )
        #expect(notDue == .skippedNotDue)

        let first = await scheduler.runIfDue(
            snapshot: snapshot,
            storeDirectory: storeDir,
            now: now,
            lastRunAt: nil,
            intervalHours: 24
        )
        guard case .created = first else {
            Issue.record("Expected first auto snapshot to be created, got \(first)")
            return
        }

        // A production snapshot is regenerated on each launch with a new export timestamp.
        snapshot.backupCreatedAt = "2045-05-30 07:00:00Z"
        let unchanged = await scheduler.runIfDue(
            snapshot: snapshot,
            storeDirectory: storeDir,
            now: now.addingTimeInterval(48 * 3600),
            lastRunAt: now,
            intervalHours: 24
        )
        #expect(unchanged == .skippedUnchanged)
        #expect(try IncrementalBackupStore.listSnapshots(in: storeDir).count == 1)

        // Mutate data -> creates new incremental snapshot
        snapshot.projects.append(Project(name: "新增工程", location: "苏州"))
        let updated = await scheduler.runIfDue(
            snapshot: snapshot,
            storeDirectory: storeDir,
            now: now.addingTimeInterval(48 * 3600),
            lastRunAt: now,
            intervalHours: 24
        )
        guard case .created = updated else {
            Issue.record("Expected mutated snapshot to be created, got \(updated)")
            return
        }
        #expect(try IncrementalBackupStore.listSnapshots(in: storeDir).count == 2)
    }

    private func verifyBackupSchedule(now: Date) {
        #expect(IncrementalAutoBackupScheduler.isDue(now: now, lastRunAt: nil, intervalHours: 24))
        #expect(!IncrementalAutoBackupScheduler.isDue(now: now, lastRunAt: now.addingTimeInterval(-3600), intervalHours: 24))
        #expect(IncrementalAutoBackupScheduler.isDue(now: now, lastRunAt: now.addingTimeInterval(-25 * 3600), intervalHours: 24))
    }

    private func emptyAttachmentSnapshot() -> BackupSnapshot {
        var snapshot = RepositoryTestFixture.sample()
        snapshot.dailyLogs = []
        snapshot.siteTodos = []
        snapshot.quickNotes = []
        snapshot.constructionMethods = []
        snapshot.projectDrawings = []
        snapshot.projectDocuments = []
        return snapshot
    }

    @Test func projectProfitabilityAnalyticsComputesMarginsRisksAndExportsXLSXAndPDF() throws {
        let healthy = Project(
            name: "虹桥办公楼改造",
            location: "上海",
            status: .active,
            contractAmount: NumericInputSupport.money("100000"),
            paidAmount: NumericInputSupport.money("60000")
        )
        let overBudget = Project(
            name: "临港厂房抢修",
            location: "上海",
            status: .active,
            contractAmount: NumericInputSupport.money("50000"),
            paidAmount: NumericInputSupport.money("10000")
        )
        let (materials, labor) = profitabilityInputs(healthy: healthy, overBudget: overBudget)
        let summary = ProjectProfitabilityAnalytics.build(
            projects: [healthy, overBudget],
            materials: materials,
            laborRecords: labor,
            financialRecords: [],
            filter: .all,
            sort: .profitDesc
        )
        #expect(summary.rows.count == 2)
        #expect(summary.totalContract == Decimal(150_000))
        #expect(summary.totalReferenceCost == Decimal(85_000))
        #expect(summary.totalGrossProfit == Decimal(65_000))
        #expect(summary.atRiskCount == 1)

        let healthyRow = try #require(summary.rows.first { $0.id == healthy.id })
        #expect(healthyRow.grossProfit == Decimal(70_000))
        #expect(healthyRow.risk == .healthy)

        let riskRow = try #require(summary.rows.first { $0.id == overBudget.id })
        #expect(riskRow.referenceCost == Decimal(55_000))
        #expect(riskRow.grossProfit == Decimal(-5_000))
        #expect(riskRow.risk == .overBudget)

        let xlsx = ProjectProfitabilityAnalytics.makeXLSX(summary: summary)
        let entries = try SimpleZipArchiveReader.read(xlsx, limits: .backup)
        let sheet1 = String(decoding: try #require(entries.first(where: { $0.path == "xl/worksheets/sheet1.xml" })?.data), as: UTF8.self)
        #expect(sheet1.contains("SUM(C2:C3)"))
        #expect(sheet1.contains("虹桥办公楼改造"))

        let pdfData = ProjectProfitabilityAnalytics.makePDF(summary: summary, generatedAt: "2026-12-27 09:30")
        let pdf = try #require(PDFDocument(data: pdfData))
        #expect(pdf.pageCount >= 1)
        let pdfText = try #require(pdf.page(at: 0)?.string)
        #expect(pdfText.contains("虹桥办公楼改造"))
        #expect(pdfText.contains("临港厂房抢修"))
    }

    private func profitabilityInputs(healthy: Project, overBudget: Project) -> ([MaterialItem], [LaborRecord]) {
        let materials = [
            MaterialItem(name: "电缆", quantity: NumericInputSupport.quantity("100"), unit: "m", unitPrice: NumericInputSupport.money("200"), projectId: healthy.id),
            MaterialItem(name: "钢构", quantity: NumericInputSupport.quantity("10"), unit: "吨", unitPrice: NumericInputSupport.money("4500"), projectId: overBudget.id)
        ]
        let labor = [
            LaborRecord(
                date: BusinessDateValue(legacyText: "2026-12-26"),
                workers: NumericInputSupport.quantity("2"),
                hours: NumericInputSupport.quantity("10"),
                workloadUnit: .workday,
                unitRate: NumericInputSupport.money("500"),
                workType: "电工",
                teamName: "一班",
                isSettled: true,
                note: "",
                projectId: healthy.id
            ),
            LaborRecord(
                date: BusinessDateValue(legacyText: "2026-12-26"),
                workers: NumericInputSupport.quantity("2"),
                hours: NumericInputSupport.quantity("10"),
                workloadUnit: .workday,
                unitRate: NumericInputSupport.money("500"),
                workType: "焊工",
                teamName: "二班",
                isSettled: false,
                note: "",
                projectId: overBudget.id
            )
        ]
        return (materials, labor)
    }
}

extension Batch3CapabilitiesTests {
    @Test func revokedCloudWriteCannotPublishCoordinatedDataOrCopiedAttachment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source")
        let data = Data([1, 2, 3])
        try data.write(to: source)
        let digest = IncrementalBackupStore.sha256Hex(of: data)
        let target = IncrementalBackupStore.blobURL(for: digest, blobsRoot: root)
        #expect(throws: CancellationError.self) {
            try IncrementalBackupStore.storeBlobDataIfNeeded(data, digest: digest, blobsRoot: root) {
                throw CancellationError()
            }
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        var checks = 0
        #expect(throws: CancellationError.self) {
            try IncrementalBackupStore.storeBlobFileIfNeeded(from: source, digest: digest, blobsRoot: root) {
                checks += 1
                if checks > 1 { throw CancellationError() }
            }
        }
        #expect(checks == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path).isEmpty)
    }

    @Test func cloudSnapshotBudgetPreflightsAllBytesBeforePublication() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = emptyAttachmentSnapshot()
        #expect(throws: IncrementalBackupError.cloudBudgetReached) {
            try IncrementalBackupStore.createSnapshot(from: snapshot, in: root, cloudLimitBytes: 1)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("blobs").path).isEmpty)
        let first = try IncrementalBackupStore.createSnapshot(from: snapshot, in: root, cloudLimitBytes: 10_000_000)
        let list = try IncrementalBackupStore.snapshotList(in: root)
        let bytes = try IncrementalCloudUsage(list: list).bytes
        let firstBytes = try Data(contentsOf: first.manifestURL).count
        #expect(bytes == first.manifest.metadataByteSize + Int64(firstBytes))
        #expect(throws: IncrementalBackupError.cloudBudgetReached) {
            try IncrementalBackupStore.createSnapshot(from: snapshot, in: root, cloudLimitBytes: bytes)
        }
        let second = try IncrementalBackupStore.createSnapshot(from: snapshot, in: root, cloudLimitBytes: 10_000_000)
        let updated = try IncrementalBackupStore.snapshotList(in: root)
        #expect(updated.snapshots.count == 2)
        let secondBytes = try Data(contentsOf: second.manifestURL).count
        #expect(try IncrementalCloudUsage(list: updated).bytes == bytes + Int64(secondBytes))
        try Data([1]).write(to: first.manifestURL)
        #expect(throws: IncrementalBackupError.cloudInventoryUnavailable) {
            try IncrementalBackupStore.createSnapshot(from: snapshot, in: root, cloudLimitBytes: 10_000_000)
        }
        #expect(FileManager.default.fileExists(atPath: second.manifestURL.path))
    }
}
