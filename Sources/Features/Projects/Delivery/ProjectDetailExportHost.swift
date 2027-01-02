import SwiftUI
import Foundation

struct ProjectDetailExportHost: ViewModifier {
    @Binding var exportPayload: ExportPayload?
    @Binding var showExporter: Bool
    @Binding var pendingPackageProject: Project?
    @Binding var packageSizeWarningMessage: String
    @Binding var showPackageSizeWarning: Bool

    @State private var exportError = ""

    let onContinuePackageExport: (Project) -> Void

    func body(content: Content) -> some View {
        let showDataExporter = Binding<Bool>(
            get: { showExporter && exportPayload?.sourceFileURL == nil },
            set: { if !$0 { showExporter = false } }
        )
        let showFileURLExporter = Binding<Bool>(
            get: { showExporter && exportPayload?.sourceFileURL != nil },
            set: { if !$0 { showExporter = false } }
        )

        content
            .alert(AppLocalization.string("导出失败"), isPresented: Binding(
                get: { !exportError.isEmpty }, set: { if !$0 { exportError = "" } }
            )) {
                Button(AppLocalization.string("确定")) {}
            } message: { Text(exportError) }
            .fileExporter(
                isPresented: showDataExporter,
                document: ExportDocument(data: exportPayload?.data ?? Data()),
                contentType: exportPayload?.contentType ?? .pdf,
                defaultFilename: exportPayload?.defaultFilename ?? AppLocalization.string("项目资料包.pdf")
            ) { result in
                reportExport(result)
                exportPayload = nil
            }
            .sheet(isPresented: showFileURLExporter, onDismiss: {
                if let sourceFileURL = exportPayload?.sourceFileURL {
                    ExportFileURLPreparer.cleanup(fileURL: sourceFileURL)
                }
                exportPayload = nil
            }) {
                fileExportSheet
            }
            .onChange(of: showExporter) { _, isShowing in
                if isShowing {
                    AppHaptics.impact(.light)
                }
            }
            .alert(AppLocalization.string("交付包较大"), isPresented: $showPackageSizeWarning) {
                Button(AppLocalization.string("取消"), role: .cancel) {
                    pendingPackageProject = nil
                }
                Button(AppLocalization.string("继续导出")) {
                    AppHaptics.warning()
                    if let project = pendingPackageProject {
                        onContinuePackageExport(project)
                    }
                    pendingPackageProject = nil
                }
            } message: {
                Text(packageSizeWarningMessage)
            }
    }

    private func reportExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            AppHaptics.success()
            AppReviewPrompter.shared.recordCompletedMilestone(.documentExport)
        case .failure(let error):
            if !ExportCompletionHandler.isCancellation(error) {
                exportError = error.localizedDescription
                AppHaptics.error()
            }
        }
    }

    @ViewBuilder
    private var fileExportSheet: some View {
        if let sourceFileURL = exportPayload?.sourceFileURL {
            FileURLDocumentExporter(fileURL: sourceFileURL) { result in
                reportExport(result)
                showExporter = false
                ExportFileURLPreparer.cleanup(fileURL: sourceFileURL)
                exportPayload = nil
            }
        } else {
            ProgressView(AppLocalization.string("正在准备导出文件..."))
                .padding()
        }
    }
}

extension View {
    func projectDetailExportHost(
        exportPayload: Binding<ExportPayload?>,
        showExporter: Binding<Bool>,
        pendingPackageProject: Binding<Project?>,
        packageSizeWarningMessage: Binding<String>,
        showPackageSizeWarning: Binding<Bool>,
        onContinuePackageExport: @escaping (Project) -> Void
    ) -> some View {
        modifier(ProjectDetailExportHost(
            exportPayload: exportPayload,
            showExporter: showExporter,
            pendingPackageProject: pendingPackageProject,
            packageSizeWarningMessage: packageSizeWarningMessage,
            showPackageSizeWarning: showPackageSizeWarning,
            onContinuePackageExport: onContinuePackageExport
        ))
    }
}
