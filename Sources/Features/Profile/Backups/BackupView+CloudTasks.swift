import SwiftUI
import Foundation

extension BackupView {
    func refreshCloudBackups(force: Bool = false) {
        guard !isBusy, !cloudState.isRefreshingCloudBackups else { return }

        beginCloudRefreshTask()
        let requestID = UUID()
        cloudRequestID = requestID
        cloudState.cloudBackupTask = Task {
            do {
                let files = try await BackupCloudTaskCoordinator.refreshBackups()
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard cloudRequestID == requestID else { return }
                    applyCloudBackupsRefreshSuccess(files: files, force: force)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard cloudRequestID == requestID else { return }
                    applyCloudBackupsRefreshFailure(error: error)
                }
            }
        }
    }

    func uploadBackupToICloud() {
        lastExportSucceeded = false
        clearAllStatusMessages()
        guard !isBusy else { return }
        let options = cloudBackupOptions
        guard options.hasSelectedContent else {
            setCloudStatus(CloudBackupContentError.noSelection.localizedDescription)
            return
        }
        beginCloudUploadTask(currentItem: AppLocalization.string("准备生成云备份"))
        let requestID = UUID()
        cloudRequestID = requestID
        cloudState.cloudBackupTask = Task {
            do {
                let result = try await store.withBackupExport {
                    let snapshot = store.makeCloudBackupSnapshot(options: options)
                    return try await BackupCloudTaskCoordinator.uploadBackup(
                        snapshot: snapshot,
                        scope: options.archiveScope,
                        progress: { progress in
                            Task { @MainActor in
                                guard cloudRequestID == requestID else { return }
                                exportProgress = progress
                            }
                        }
                    )
                }

                guard !Task.isCancelled else {
                    await finishCancelledCloudUpload(requestID)
                    return
                }

                await MainActor.run {
                    completeCloudUpload(result, requestID: requestID)
                }
            } catch {
                guard !Task.isCancelled else {
                    await finishCancelledCloudUpload(requestID)
                    return
                }
                await MainActor.run {
                    guard cloudRequestID == requestID else { return }
                    finalizeCloudBackupTask(status: String(format: AppLocalization.string("iCloud 备份失败：%@"), error.localizedDescription))
                }
            }
        }
    }

    private func finishCancelledCloudUpload(_ requestID: UUID) async {
        await MainActor.run {
            guard cloudRequestID == requestID else { return }
            finalizeCloudBackupTask(status: AppLocalization.string("已取消 iCloud 备份"))
        }
    }

    private func completeCloudUpload(_ result: CloudBackupExecutionResult, requestID: UUID) {
        guard cloudRequestID == requestID else { return }
        cloudState.cloudBackups = result.allBackups
        setCloudStatus(result.savedFile.uploadStatusMessage)
        if result.savedFile.hasConfirmedUpload {
            hasCompletedBackupExportTask = true
            hasSeenBackupGuide = true
        }
        store.publishWidgetData()
        finalizeCloudBackupTask()
    }

    func applyCloudBackupsRefreshSuccess(files: [CloudBackupFile], force: Bool) {
        cloudState.cloudBackups = files
        if files.isEmpty && force {
            setCloudStatus(AppLocalization.string("iCloud 中还没有备份。"))
        } else if let latest = files.first {
            setCloudStatus(latest.uploadStatusMessage)
            if latest.hasConfirmedUpload {
                hasCompletedBackupExportTask = true
            }
        } else if !files.isEmpty && cloudState.cloudStatusMessage.contains(AppLocalization.string("没有备份")) {
            clearCloudStatus()
        }
        cloudRequestID = nil
        cloudState.isRefreshingCloudBackups = false
        cloudState.cloudBackupTask = nil
    }

    func applyCloudBackupsRefreshFailure(error: Error) {
        cloudState.cloudBackups = []
        setCloudStatus(String(format: AppLocalization.string("iCloud 读取失败：%@"), error.localizedDescription))
        cloudRequestID = nil
        cloudState.isRefreshingCloudBackups = false
        cloudState.cloudBackupTask = nil
    }

    @MainActor
    func finalizeCloudBackupTask(status: String? = nil) {
        cloudRequestID = nil
        BackupTaskStateReducer.finalizeCloud(state: &cloudState, status: status)
    }

    func beginCloudRefreshTask() {
        cloudState.cloudBackupTask?.cancel()
        cloudState.isRefreshingCloudBackups = true
    }

    func beginCloudUploadTask(currentItem: String) {
        cloudState.cloudBackupTask?.cancel()
        cloudState.isRefreshingCloudBackups = false
        cloudState.isUploadingCloudBackup = true
        exportProgress = BackupArchiveProgress(completedSteps: 0, totalSteps: 1, currentItem: currentItem)
    }
}
