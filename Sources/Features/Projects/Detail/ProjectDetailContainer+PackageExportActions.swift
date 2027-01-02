import SwiftUI
import UniformTypeIdentifiers

extension ProjectDetailContainer {
    func requestExportProjectPackage(_ project: Project, snapshot: ProjectDetailSnapshot) {
        switch ProjectDetailExportWorkflow.packageRequestDecision(
            documents: snapshot.relatedDocuments,
            drawings: snapshot.relatedDrawings,
            logs: snapshot.relatedLogs,
            quickNotes: snapshot.relatedQuickNotes,
            todos: snapshot.relatedTodos, acceptanceRecords: project.acceptanceRecords
        ) {
        case .proceed:
            exportProjectPackage(project, snapshot: snapshot)
        case .warn(let warningMessage):
            exportState.pendingPackageProject = project
            exportState.packageSizeWarningMessage = warningMessage
            exportState.showPackageSizeWarning = true
        case .reject(let errorMessage):
            presentImportError(errorMessage)
        }
    }

    func exportProjectPackage(_ project: Project, snapshot: ProjectDetailSnapshot) {
        exportState.projectPackageExportTask?.cancel()
        let requestID = UUID()
        exportState.packageExportID = requestID
        exportState.isExportingProjectPackage = true
        exportState.projectPackageExportProgress = ProjectPackageExportProgress(completedSteps: 0, totalSteps: 1, currentItem: "准备导出")

        exportState.projectPackageExportTask = ProjectDetailExportWorkflow.makeProjectPackageExportTask(
            project: project,
            projectId: projectId,
            materials: snapshot.relatedMaterials,
            quotes: snapshot.relatedQuotes,
            labor: snapshot.relatedLabor,
            logs: snapshot.relatedLogs,
            tasks: snapshot.relatedProgress,
            todos: snapshot.relatedTodos,
            drawings: snapshot.relatedDrawings,
            contacts: snapshot.relatedContacts,
            financialRecords: snapshot.relatedFinancialRecords,
            documents: snapshot.relatedDocuments,
            quickNotes: snapshot.relatedQuickNotes,
            paidAmountOverride: paidAmount(project, snapshot: snapshot),
            onProgress: { progress in
                guard exportState.packageExportID == requestID else { return }
                exportState.projectPackageExportProgress = progress
            },
            onCancelled: {
                guard exportState.packageExportID == requestID else { return }
                exportState.packageExportID = nil
                exportState.isExportingProjectPackage = false
                exportState.projectPackageExportTask = nil
            },
            onCompletion: { result in
                completePackageExport(result, requestID: requestID)
            }
        )
    }

    private func completePackageExport(_ result: ProjectDetailPackageExportTaskResult, requestID: UUID) {
        guard exportState.packageExportID == requestID else {
            if case .success(let payload) = result, let url = payload.sourceFileURL {
                ExportFileURLPreparer.cleanup(fileURL: url)
            }
            return
        }
        exportState.packageExportID = nil
        exportState.isExportingProjectPackage = false
        exportState.projectPackageExportTask = nil
        switch result {
        case .success(let payload):
            exportState.exportPayload = payload
            exportState.showExporter = true
        case .failure(let message):
            if message != ProjectPackageArchiveError.cancelled.localizedDescription {
                presentImportError(message)
            }
        }
    }

    func exportProjectHandoffPackage(_ project: Project) {
        exportState.projectPackageExportTask?.cancel()
        let requestID = UUID()
        exportState.packageExportID = requestID
        exportState.isExportingProjectPackage = true
        exportState.projectPackageExportProgress = ProjectPackageExportProgress(
            completedSteps: 0,
            totalSteps: 1,
            currentItem: AppLocalization.string("handoff.export.preparing")
        )
        let projectID = project.id
        let projectName = project.name
        exportState.projectPackageExportTask = Task {
            do {
                let outcome = try await ProjectHandoffPackageService.exportArchive(
                    projectID: projectID,
                    projectName: projectName,
                    store: store,
                    progress: { progress in
                        Task { @MainActor in
                            guard exportState.packageExportID == requestID else { return }
                            exportState.projectPackageExportProgress = ProjectPackageExportProgress(
                                completedSteps: progress.completedSteps,
                                totalSteps: max(progress.totalSteps, 1),
                                currentItem: progress.currentItem
                            )
                        }
                    },
                    shouldCancel: { Task.isCancelled }
                )
                if Task.isCancelled {
                    ExportFileURLPreparer.cleanup(fileURL: outcome.preparedFileURL)
                    throw CancellationError()
                }
                let payload = ExportPayload(
                    fileURL: outcome.preparedFileURL,
                    contentType: .zip,
                    defaultFilename: outcome.preparedFileURL.lastPathComponent
                )
                completePackageExport(.success(payload), requestID: requestID)
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? BackupArchiveError)?.errorDescription == BackupArchiveError.cancelled.errorDescription {
                    guard exportState.packageExportID == requestID else { return }
                    exportState.packageExportID = nil
                    exportState.isExportingProjectPackage = false
                    exportState.projectPackageExportTask = nil
                } else {
                    completePackageExport(.failure(error.localizedDescription), requestID: requestID)
                }
            }
        }
    }

    func exportPreDeliveryInspection(_ project: Project, snapshot: ProjectDetailSnapshot) {
        exportState.exportPayload = ProjectDetailExportWorkflow.makePreDeliveryInspectionPayload(
            project: project,
            financialRecords: snapshot.relatedFinancialRecords,
            documents: snapshot.relatedDocuments,
            drawings: snapshot.relatedDrawings,
            todos: snapshot.relatedTodos,
            logs: snapshot.relatedLogs,
            quickNotes: snapshot.relatedQuickNotes
        )
        exportState.showExporter = true
    }

    func cancelProjectPackageExport() {
        exportState.projectPackageExportProgress = ProjectPackageExportProgress(
            completedSteps: exportState.projectPackageExportProgress.completedSteps,
            totalSteps: max(exportState.projectPackageExportProgress.totalSteps, 1),
            currentItem: "正在取消..."
        )
        exportState.projectPackageExportTask?.cancel()
    }

    private func paidAmount(_ project: Project, snapshot: ProjectDetailSnapshot) -> MoneyValue {
        ProjectDetailMetrics.paidAmount(
            project: project,
            relatedFinancialRecords: snapshot.relatedFinancialRecords
        )
    }
}
