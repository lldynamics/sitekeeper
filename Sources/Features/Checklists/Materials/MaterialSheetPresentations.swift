import SwiftUI

private struct MaterialSheetPresentationsModifier: ViewModifier {
    @Binding var showExportChoice: Bool
    @Binding var exportFileURL: URL?
    @State private var sharing = false
    @Binding var showExporter: Bool
    let onCleanupExportFile: () -> Void

    @Binding var showCreateDraftSheet: Bool
    @Binding var draftTitleInput: String
    @Binding var draftProjectIdInput: UUID?
    let projects: [Project]
    let onCreateDraft: (String, UUID?) -> Void

    @Binding var showRenameDraftSheet: Bool
    @Binding var renameDraftTitleInput: String
    let onRenameDraft: (String) -> Void

    @Binding var showClearConfirm: Bool
    let sheetItemCount: Int
    let onConfirmClear: () -> Void

    @Binding var showDeleteItemConfirm: Bool
    let pendingDeleteItemCount: Int
    let onConfirmDeleteItems: () -> Void
    let onCancelDeleteItems: () -> Void

    func body(content: Content) -> some View {
        exportPresentations(content)
            .sheet(isPresented: $showCreateDraftSheet) {
                MaterialSheetCreateDraftSheet(
                    titleInput: $draftTitleInput,
                    projectIdInput: $draftProjectIdInput,
                    projects: projects,
                    onCancel: {
                        showCreateDraftSheet = false
                    },
                    onCreate: {
                        onCreateDraft(draftTitleInput, draftProjectIdInput)
                        showCreateDraftSheet = false
                    }
                )
            }
            .sheet(isPresented: $showRenameDraftSheet) {
                MaterialSheetRenameDraftSheet(
                    renameTitleInput: $renameDraftTitleInput,
                    onCancel: {
                        showRenameDraftSheet = false
                    },
                    onSave: {
                        onRenameDraft(renameDraftTitleInput)
                        showRenameDraftSheet = false
                    }
                )
            }
            .alert(AppLocalization.string("清空材料单？"), isPresented: $showClearConfirm) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("清空"), role: .destructive) {
                    onConfirmClear()
                }
            } message: {
                Text(String(format: AppLocalization.string("当前材料单中的 %lld 项材料将被移除。"), Int64(sheetItemCount)))
            }
            .confirmationDialog(AppLocalization.string("删除材料项"), isPresented: $showDeleteItemConfirm, titleVisibility: .visible) {
                Button(AppLocalization.string("删除"), role: .destructive) {
                    onConfirmDeleteItems()
                }
                Button(AppLocalization.string("取消"), role: .cancel) {
                    onCancelDeleteItems()
                }
            } message: {
                Text(String(format: AppLocalization.string("确认删除 %lld 项材料吗？"), Int64(pendingDeleteItemCount)))
            }
    }

    private func exportPresentations(_ content: Content) -> some View {
        content
            .confirmationDialog(AppLocalization.string("导出方式"), isPresented: $showExportChoice) {
                if exportFileURL != nil {
                    Button {
                        showExporter = true
                    } label: {
                        Label(AppLocalization.string("保存到文件"), systemImage: "folder")
                    }
                    Button { sharing = true } label: {
                        Label(AppLocalization.string("分享"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(AppLocalization.string("关闭"), role: .cancel) {
                    onCleanupExportFile()
                }
            } message: {
                Text(AppLocalization.string("选择保存位置或分享给其他人"))
            }
            .onChange(of: showExportChoice) { _, presented in
                if !presented, !sharing, !showExporter { onCleanupExportFile() }
            }
            .onDisappear {
                if !sharing, !showExporter { onCleanupExportFile() }
            }
            .sheet(isPresented: $sharing, onDismiss: onCleanupExportFile) {
                if let url = exportFileURL {
                    ActivityShareSheet(activityItems: [url], onComplete: { _ in sharing = false })
                }
            }
            .sheet(isPresented: $showExporter, onDismiss: onCleanupExportFile) {
                AppPreparedFileExporterSheet(fileURL: exportFileURL) { result in
                    if case .success = result {
                        AppReviewPrompter.shared.recordCompletedMilestone(.documentExport)
                    }
                    showExporter = false
                }
            }
    }
}

extension View {
    func materialSheetPresentations(
        showExportChoice: Binding<Bool>,
        exportFileURL: Binding<URL?>,
        showExporter: Binding<Bool>,
        onCleanupExportFile: @escaping () -> Void,
        showCreateDraftSheet: Binding<Bool>,
        draftTitleInput: Binding<String>,
        draftProjectIdInput: Binding<UUID?>,
        projects: [Project],
        onCreateDraft: @escaping (String, UUID?) -> Void,
        showRenameDraftSheet: Binding<Bool>,
        renameDraftTitleInput: Binding<String>,
        onRenameDraft: @escaping (String) -> Void,
        showClearConfirm: Binding<Bool>,
        sheetItemCount: Int,
        onConfirmClear: @escaping () -> Void,
        showDeleteItemConfirm: Binding<Bool>,
        pendingDeleteItemCount: Int,
        onConfirmDeleteItems: @escaping () -> Void,
        onCancelDeleteItems: @escaping () -> Void
    ) -> some View {
        modifier(
            MaterialSheetPresentationsModifier(
                showExportChoice: showExportChoice,
                exportFileURL: exportFileURL,
                showExporter: showExporter,
                onCleanupExportFile: onCleanupExportFile,
                showCreateDraftSheet: showCreateDraftSheet,
                draftTitleInput: draftTitleInput,
                draftProjectIdInput: draftProjectIdInput,
                projects: projects,
                onCreateDraft: onCreateDraft,
                showRenameDraftSheet: showRenameDraftSheet,
                renameDraftTitleInput: renameDraftTitleInput,
                onRenameDraft: onRenameDraft,
                showClearConfirm: showClearConfirm,
                sheetItemCount: sheetItemCount,
                onConfirmClear: onConfirmClear,
                showDeleteItemConfirm: showDeleteItemConfirm,
                pendingDeleteItemCount: pendingDeleteItemCount,
                onConfirmDeleteItems: onConfirmDeleteItems,
                onCancelDeleteItems: onCancelDeleteItems
            )
        )
    }
}
