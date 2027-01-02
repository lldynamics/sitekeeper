import Foundation

extension BackupView {
    func recordBackupExport() {
        let now = Date()
        UserPreferencesStore.shared.setUnixDate(now, for: UserPreferenceKeys.localBackupLastExportAt)
        guard let verifiedExportVersion else { return }
        localBackupLastSuccessAt = now.timeIntervalSince1970
        store.verifiedBackupVersion = verifiedExportVersion
    }

    func exportBackupZIP() {
        guard !isBusy else { return }
        cleanupExportArchiveIfNeeded()
        lastExportSucceeded = false
        clearStatus()
        beginExportTask(currentItem: AppLocalization.string("准备导出"))
        let requestID = exportRequestID
        exportTask = Task {
            do {
                let version = store.dataVersion
                let outcome = try await store.withBackupExport {
                    let snapshot = store.makeSnapshot(includePhotoFiles: false)
                    return try await BackupExportCoordinator.exportBackup(
                        snapshot: snapshot,
                        suggestedFileName: "\(AppBrand.exportFilePrefix)_完整备份.zip",
                        progress: { progress in
                            Task { @MainActor in
                                guard requestID == exportRequestID else { return }
                                exportProgress = progress
                            }
                        },
                        shouldCancel: { Task.isCancelled }
                    )
                }
                guard requestID == exportRequestID, !Task.isCancelled else {
                    BackupTemporaryFileCleanup.schedule(outcome.preparedFileURL)
                    throw CancellationError()
                }
                verifiedExportVersion = outcome.verifiedComplete ? version : nil
                if try await completeUITestRoundTripExportIfNeeded(outcome, requestID: requestID) { return }
                await MainActor.run {
                    guard requestID == exportRequestID, !Task.isCancelled else {
                        BackupTemporaryFileCleanup.schedule(outcome.preparedFileURL)
                        if requestID == exportRequestID { finalizeExportTask() }
                        return
                    }
                    finalizeExportTask()
                    exportFileURL = outcome.preparedFileURL
                    exportSummary = outcome.summary
                    showExporter = true
                }
            } catch {
                await finishFailedExport(error, requestID: requestID)
            }
        }
    }

    private func finishFailedExport(_ error: Error, requestID: UUID) async {
        guard requestID == exportRequestID else { return }
        if Task.isCancelled {
            await MainActor.run {
                guard requestID == exportRequestID else { return }
                finalizeExportTask(status: AppLocalization.string("已取消导出"), cleanupExportFile: true)
            }
            return
        }
        if let archiveError = error as? BackupArchiveError, case .cancelled = archiveError {
            await MainActor.run {
                guard requestID == exportRequestID else { return }
                finalizeExportTask(status: AppLocalization.string("已取消导出"), cleanupExportFile: true)
            }
            return
        }
        await MainActor.run {
            guard requestID == exportRequestID else { return }
            finalizeExportTask(status: String(format: AppLocalization.string("备份生成失败：%@"), error.localizedDescription))
        }
    }

    private func completeUITestRoundTripExportIfNeeded(_ outcome: BackupExportOutcome, requestID: UUID) async throws -> Bool {
        guard let slotURL = uiTestRoundTripSlotURL else { return false }
        defer { BackupTemporaryFileCleanup.schedule(outcome.preparedFileURL) }
        try await stageAndValidateUITestBackup(from: outcome.preparedFileURL, at: slotURL)
        await MainActor.run {
            guard requestID == exportRequestID else { return }
            finalizeExportTask()
            recordBackupExport()
            hasCompletedBackupExportTask = true
            lastExportSucceeded = true
            lastImportSucceeded = false
            store.publishWidgetData()
            setStatus(AppLocalization.string("UI测试备份已生成并验证"))
        }
        return true
    }

    var isUITestRoundTripEnabled: Bool {
#if DEBUG
        let processInfo = ProcessInfo.processInfo
        return processInfo.arguments.contains("-ui-testing")
            && processInfo.environment["UITEST_BACKUP_ROUNDTRIP"] == "1"
            && uiTestRoundTripSlotURL != nil
#else
        false
#endif
    }

    var uiTestRoundTripSlotURL: URL? {
#if DEBUG
        let processInfo = ProcessInfo.processInfo
        guard processInfo.arguments.contains("-ui-testing"),
              processInfo.environment["UITEST_BACKUP_ROUNDTRIP"] == "1",
              let rawSlot = processInfo.environment["UITEST_BACKUP_ROUNDTRIP_SLOT"],
              !rawSlot.isEmpty,
              rawSlot.count <= 80,
              rawSlot.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            return nil
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-ui-backup-roundtrip", isDirectory: true)
            .appendingPathComponent(rawSlot, isDirectory: true)
            .appendingPathComponent("verified-backup.zip")
#else
        nil
#endif
    }

    var isUITestRoundTripBackupReady: Bool {
        guard let uiTestRoundTripSlotURL else { return false }
        return FileManager.default.fileExists(atPath: uiTestRoundTripSlotURL.path)
    }

    func startUITestRoundTripImport() {
        guard let slotURL = uiTestRoundTripSlotURL,
              FileManager.default.fileExists(atPath: slotURL.path) else {
            setStatus(AppLocalization.string("UI测试备份槽位不可用"))
            return
        }
        startPreviewImport(from: slotURL, onCopied: cleanupUITestRoundTripSlot)
    }

    private func stageAndValidateUITestBackup(from sourceURL: URL, at slotURL: URL) async throws {
        try await FileIOTaskRunner.runWithRelay(
            priority: .userInitiated,
            logContext: .init(
                event: "backup.ui_test.stage_roundtrip",
                source: "BackupView.stageAndValidateUITestBackup",
                category: .zipArchive,
                details: ["slot": slotURL.deletingLastPathComponent().lastPathComponent]
            )
        ) { relay in
            let directoryURL = slotURL.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: slotURL.path) {
                    try FileManager.default.removeItem(at: slotURL)
                }
                guard !relay.isCancelled(), !Task.isCancelled else {
                    throw BackupArchiveError.cancelled
                }
                try FileManager.default.copyItem(at: sourceURL, to: slotURL)
                _ = try BackupArchiveService.previewBackup(
                    from: slotURL,
                    shouldCancel: { relay.isCancelled() || Task.isCancelled }
                )
                guard FileManager.default.fileExists(atPath: slotURL.path),
                      !relay.isCancelled(),
                      !Task.isCancelled else {
                    throw BackupArchiveError.cancelled
                }
            } catch {
                try? FileManager.default.removeItem(at: directoryURL)
                throw error
            }
        }
    }

    private func cleanupUITestRoundTripSlot() {
        guard let directoryURL = uiTestRoundTripSlotURL?.deletingLastPathComponent() else { return }
        try? FileManager.default.removeItem(at: directoryURL)
    }

    func injectUITestPreview() {
        let snapshot = BackupSnapshot(
            materialItems: [],
            quoteItems: [],
            laborRecords: [],
            projects: [],
            dailyLogs: [],
            historyRecords: [],
            templates: []
        )

        let archive: BackupArchive
        do {
            archive = try BackupArchiveService.makeArchive(from: snapshot)
        } catch {
            StorageIssueLog.recordEvent(
                "backup_view.ui_test_preview_archive_failed",
                category: .zipArchive,
                details: [
                    "source": "BackupViewExportCleanup.injectUITestPreview"
                ],
                error: error
            )
            return
        }

        cleanupPendingImportFileIfNeeded()
        pendingImportFileURL = archive.fileURL
        pendingImportPreview = BackupImportPreview(
            snapshot: snapshot,
            manifest: BackupArchiveManifest(
                schemaVersion: snapshot.schemaVersion,
                appVersion: snapshot.appVersion,
                appBuild: snapshot.appBuild,
                appName: AppBrand.displayName,
                exportedAt: snapshot.backupCreatedAt,
                metadataPath: BackupArchiveService.metadataPath
            ),
            incomingFiles: BackupFileImpactSummary(),
            overwrittenLocalFiles: BackupImportCoordinator.overwrittenLocalFiles(
                previous: store.makeSnapshot(includePhotoFiles: false),
                imported: snapshot
            )
        )
        importMode = .overwrite
        isOverwriteImportArmed = false
        showPreview = false
        Task { @MainActor in
            showPreview = true
        }
    }

    func cleanupExportArchiveIfNeeded() {
        guard let exportFileURL else { return }
        self.exportFileURL = nil
        BackupTemporaryFileCleanup.schedule(exportFileURL)
    }

    func cleanupPendingImportFileIfNeeded() {
        guard let pendingImportFileURL else { return }
        self.pendingImportFileURL = nil
        self.pendingImportPreview = nil
        pendingImportByteCount = 1
        previewVersion = nil
        BackupTemporaryFileCleanup.schedule(pendingImportFileURL)
    }
}

/// Only receives unique temporary URLs created by the ZIP writer or sandbox copy.
/// Release ownership on the main actor first. Disposal must survive view cancellation.
enum BackupTemporaryFileCleanup {
    @discardableResult
    static func schedule(_ fileURL: URL) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            ExportFileURLPreparer.cleanup(fileURL: fileURL)
        }
    }
}
