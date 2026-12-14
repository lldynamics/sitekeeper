import SwiftUI
import UniformTypeIdentifiers

struct DataHealthView: View {
    @Environment(DataStore.self) var store
    @State private var showReferenceFixConfirm = false
    @State private var showOrphanFileCleanupConfirm = false
    @State private var showRepairGuidanceDialog = false
    @State var exportPayload: ExportPayload?
    @State var showExporter = false
    @State var operationNotice: OperationToastNotice?
    @State var selectedIssueProjectFilter = DataHealthIssueProjectFilter.all
    @State var showsOnlyAutoFixableIssues = false
    @State var issueSearchText = ""
    @State var selectedIssueSort: DataHealthIssueSortOption = .severityDescending
    @State var expandedIssueSectionIDs: Set<String> = []
    @State private var handledRepairRequestID: UUID?
    private let showsNavigationTitle: Bool
    private let bottomContentInset: CGFloat
    private let onMobileScrollOffsetChange: ((CGFloat) -> Void)?
    private let repairRequestID: UUID?
    private let onRepairRequestConsumed: (() -> Void)?
    let issuePreviewLimit = 50
    let impactRecordPreviewLimit = 8

    init(
        showsNavigationTitle: Bool = true,
        bottomContentInset: CGFloat = 0,
        onMobileScrollOffsetChange: ((CGFloat) -> Void)? = nil,
        repairRequestID: UUID? = nil,
        onRepairRequestConsumed: (() -> Void)? = nil
    ) {
        self.showsNavigationTitle = showsNavigationTitle
        self.bottomContentInset = bottomContentInset
        self.onMobileScrollOffsetChange = onMobileScrollOffsetChange
        self.repairRequestID = repairRequestID
        self.onRepairRequestConsumed = onRepairRequestConsumed
    }

    func handleRepairRequestIfNeeded(_ requestID: UUID?) {
        guard let requestID, handledRepairRequestID != requestID else { return }
        handledRepairRequestID = requestID
        onRepairRequestConsumed?()

        if referenceIssueCount > 0 {
            showReferenceFixConfirm = true
            return
        }

        if orphanFileIssueCount > 0 {
            showOrphanFileCleanupConfirm = true
            return
        }

        AppHaptics.warning()
        if totalIssues > 0 {
            showRepairGuidanceDialog = true
            return
        }

        operationNotice = .info(loc("当前没有待修复的数据健康异常。"))
    }

    func loc(_ key: String) -> String {
        AppLocalization.string(key)
    }

    func locFormat(_ key: String, _ args: CVarArg...) -> String {
        String(format: loc(key), arguments: args)
    }

    var body: some View {
        List {
            if onMobileScrollOffsetChange != nil {
                DataManagementMobileScrollProbeRow(onOffsetChange: onMobileScrollOffsetChange)
            }

            Section(loc("健康概览")) {
                LabeledContent(loc("问题总数"), value: "\(totalIssues)")
                LabeledContent(loc("缺失照片"), value: "\(missingPhotoFiles.count)")
                LabeledContent(loc("缺失票据文件"), value: "\(missingDocumentFiles.count)")
                LabeledContent(loc("缺失随手记附件"), value: "\(missingQuickNoteAttachmentFiles.count)")
                LabeledContent(loc("孤立照片文件"), value: "\(orphanPhotoFiles.count)")
                LabeledContent(loc("孤立图纸文件"), value: "\(orphanDrawingFiles.count)")
                LabeledContent(loc("孤立票据文件"), value: "\(orphanDocumentFiles.count)")
                LabeledContent(loc("孤立随手记附件"), value: "\(orphanQuickNoteAttachmentFiles.count)")
                LabeledContent(loc("孤立附件映射"), value: "\(orphanAttachmentMappings.count)")
                LabeledContent(loc("仓库悬空附件映射"), value: "\(orphanWarehouseAttachmentMappings.count)")
                LabeledContent(loc("资料悬空关联"), value: "\(danglingDocumentLinks.count)")
                LabeledContent(loc("无效项目关联"), value: "\(invalidProjectRefs.count)")
                LabeledContent(loc("可自动修复项目关联"), value: "\(autoFixableInvalidProjectRefs.count)")
                LabeledContent(loc("需手动处理项目关联"), value: "\(manualInvalidProjectRefs.count)")
                LabeledContent(loc("存储错误记录"), value: "\(storageIssues.count)")
            }

            Section(loc("存储空间")) {
                LabeledContent(loc("照片"), value: QuickNoteAttachmentStorage.formattedFileSize(photoStorageBytes))
                LabeledContent(loc("资料（票据/图纸/附件）"), value: QuickNoteAttachmentStorage.formattedFileSize(projectAssetBytes))
                LabeledContent(loc("备份（iCloud）"), value: QuickNoteAttachmentStorage.formattedFileSize(cloudBackupBytes))
                LabeledContent(
                    loc("历史计算"),
                    value: locFormat(
                        "%lld 条 · %@",
                        Int64(store.historyRecords.count),
                        QuickNoteAttachmentStorage.formattedFileSize(historyRecordBytes)
                    )
                )
                LabeledContent(loc("缩略图缓存"), value: QuickNoteAttachmentStorage.formattedFileSize(mediaThumbnailCacheBytes))
                LabeledContent(loc("合计"), value: QuickNoteAttachmentStorage.formattedFileSize(totalStorageBytes))
            }

            Section(loc("Widget 与缓存")) {
                LabeledContent(loc("App Group 可读"), value: widgetHealth.appGroupReadable ? loc("是") : loc("否"))
                LabeledContent(loc("Widget 项目数"), value: "\(widgetHealth.projectCount)")
                LabeledContent(loc("Widget 待办数"), value: "\(widgetHealth.pendingTodos)")
                LabeledContent(
                    loc("Widget 最近同步"),
                    value: widgetHealth.lastUpdatedAt.map { Formatters.dateTime.string(from: $0) } ?? loc("暂无")
                )
                LabeledContent(loc("照片缩略图缓存"), value: QuickNoteAttachmentStorage.formattedFileSize(photoThumbnailCacheBytes))
                LabeledContent(loc("附件缩略图缓存"), value: QuickNoteAttachmentStorage.formattedFileSize(quickNoteThumbnailCacheBytes))
                LabeledContent(loc("缩略图缓存合计"), value: QuickNoteAttachmentStorage.formattedFileSize(mediaThumbnailCacheBytes))
                Button(role: .destructive) {
                    clearMediaThumbnailCaches()
                } label: {
                    Label(loc("清理缩略图缓存"), systemImage: "trash")
                }
                .disabled(mediaThumbnailCacheBytes == 0)
            }

            Section(loc("处理")) {
                Button {
                    showReferenceFixConfirm = true
                } label: {
                    Label(loc("修复引用与关联（不删原件）"), systemImage: "wrench.and.screwdriver")
                }
                .disabled(referenceIssueCount == 0)
                Button(role: .destructive) {
                    showOrphanFileCleanupConfirm = true
                } label: {
                    Label(loc("清理孤立原文件"), systemImage: "trash")
                }
                .disabled(orphanFileIssueCount == 0)
                Button {
                    createDataHealthRepairTodo()
                } label: {
                    Label(loc("生成健康整改待办"), systemImage: "checklist.checked")
                }
                .disabled(totalIssues == 0)
                Button {
                    exportHealthReport()
                } label: {
                    Label(loc("导出健康报告"), systemImage: "square.and.arrow.up")
                }
                if !storageIssues.isEmpty {
                    Button(role: .destructive) {
                        StorageIssueLog.clear()
                        store.runDataHealthScanNow(reason: .manual)
                    } label: {
                        Label(loc("清空存储错误记录"), systemImage: "trash")
                    }
                }
            }

            issueRepairImpactPreviewSection

            issueRepairRecordPreviewSection

            issueFilterSection

            ForEach(displayedIssueSections) { section in
                issueSection(section)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: bottomContentInset)
        }
        .modifier(OptionalInlineTitleModifier(
            isEnabled: showsNavigationTitle,
            title: loc("数据健康检查")
        ))
        .searchable(text: $issueSearchText, prompt: Text(loc("搜索问题标题、详情、项目")))
        .task {
            if store.latestDataHealthSnapshot == nil {
                store.runDataHealthScanNow(reason: .manual)
            } else {
                store.scheduleDataHealthScanIfStale(reason: .scheduled, maxAge: 15 * 60)
            }
        }
        .onAppear {
            handleRepairRequestIfNeeded(repairRequestID)
        }
        .onChange(of: repairRequestID) { _, newValue in
            handleRepairRequestIfNeeded(newValue)
        }
        .alert(loc("修复引用与关联？"), isPresented: $showReferenceFixConfirm) {
            Button(loc("取消"), role: .cancel) {}
            Button(loc("修复"), role: .destructive) {
                Task { await repairReferenceIssues() }
            }
        } message: {
            Text(referenceRepairConfirmMessage)
        }
        .alert(loc("清理孤立原文件？"), isPresented: $showOrphanFileCleanupConfirm) {
            Button(loc("取消"), role: .cancel) {}
            Button(loc("清理"), role: .destructive) {
                Task { await cleanupOrphanFiles() }
            }
        } message: {
            Text(orphanCleanupConfirmMessage)
        }
        .confirmationDialog(loc("当前异常需要逐项处理"), isPresented: $showRepairGuidanceDialog) {
            Button(loc("生成健康整改待办")) {
                createDataHealthRepairTodo()
            }
            Button(loc("展开异常列表")) {
                expandedIssueSectionIDs = Set(issueSections.map(\.id))
                operationNotice = .info(loc("已展开异常列表，请按分组逐项处理。"))
            }
            Button(loc("取消"), role: .cancel) {}
        } message: {
            Text(
                String(
                    format: loc("检测到 %lld 项异常，但当前没有可一键执行的引用修复。可先生成整改待办，或直接展开异常列表处理。"),
                    Int64(totalIssues)
                )
            )
        }
        .fileExporter(
            isPresented: $showExporter,
            document: ExportDocument(data: exportPayload?.data ?? Data()),
            contentType: exportPayload?.contentType ?? .plainText,
            defaultFilename: exportPayload?.defaultFilename ?? loc("数据健康报告.txt")
        ) { result in
            handleHealthReportExportCompletion(result)
        }
        .operationToast(notice: $operationNotice)
    }
}
