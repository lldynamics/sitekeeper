import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import PDFKit
import VisionKit

struct ProjectFinancialAttachmentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var store
    let initialRecord: ProjectFinancialRecord
    private var liveRecord: ProjectFinancialRecord? {
        store.projectFinancialRecords.first { $0.id == initialRecord.id }
    }
    private var record: ProjectFinancialRecord { liveRecord ?? initialRecord }
    private var documents: [ProjectDocument] { store.projectDocuments.filter { $0.projectId == record.projectId } }
    @State private var showScanner = false
    let onDetach: (ProjectDocument) -> Void
    let onAttach: (ProjectDocument) -> Void
    let onBulkSetCategory: ([ProjectDocument], ProjectDocumentCategory) -> Void
    let onScan: (Data, Int) -> Void
    let onImportFiles: ([URL], ProjectDocumentImportLedgerSettings) -> Void
    let onImportImage: (UIImage, String) -> Void

    @State private var pickerError = ""
    @State private var showFileImporter = false
    @State private var pendingDocumentImportRequest: ProjectDocumentImportConfirmationRequest?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showImagePicker = false
    @State private var imagePickerSource: UIImagePickerController.SourceType = .photoLibrary
    @State private var selectedLinkedDocumentIds: Set<UUID> = []
    @State private var selectedUnlinkedDocumentIds: Set<UUID> = []
    @State private var bulkCategory: ProjectDocumentCategory = .receipt
    @State private var previewURL: URL?

    private static let allowedImportTypes: [UTType] = [.item]

    private var linkedDocuments: [ProjectDocument] {
        let idSet = Set(record.linkedDocumentIds)
        return documents.filter { $0.linkedFinancialRecordId == record.id || idSet.contains($0.id) }
    }

    private var unlinkedDocuments: [ProjectDocument] {
        let linkedSet = Set(linkedDocuments.map(\.id))
        return documents.filter { !linkedSet.contains($0.id) }.sorted { Formatters.isLater($0.createdAt, than: $1.createdAt) }
    }

    private var selectedDocuments: [ProjectDocument] {
        let ids = selectedLinkedDocumentIds.union(selectedUnlinkedDocumentIds)
        return documents.filter { ids.contains($0.id) }
    }

    private var selectedDocumentURLs: [URL] {
        selectedDocuments.compactMap { try? ProjectDocumentStorage.validatedFileURL(for: $0.fileName) }
    }

    private var autoMatchedDocuments: [FinancialRecordDocumentSuggestion] {
        ProjectFinancialDocumentMatcher.suggestedDocuments(
            for: record,
            in: unlinkedDocuments,
            limit: 3
        )
    }
}

extension ProjectFinancialAttachmentSheet {
    var body: some View {
        NavigationStack {
            List {
                if !selectedDocuments.isEmpty {
                    Section(AppLocalization.string("选中操作")) {
                        LabeledContent(
                            AppLocalization.string("已选附件"),
                            value: String(format: AppLocalization.string("%lld 份"), Int64(selectedDocuments.count))
                        )
                        Button {
                            guard let firstDoc = selectedDocuments.first,
                                  let url = try? ProjectDocumentStorage.validatedFileURL(for: firstDoc.fileName) else {
                                pickerError = AppLocalization.string("项目资料原文件缺失")
                                return
                            }
                            previewURL = url
                        } label: {
                            Label(AppLocalization.string("预览第一份"), systemImage: "eye")
                        }
                        let urls = selectedDocumentURLs
                        if urls.count == selectedDocuments.count {
                            ShareLink(items: urls) {
                                Label(AppLocalization.string("导出/分享选中附件"), systemImage: "square.and.arrow.up")
                            }
                        } else {
                            Text(AppLocalization.string("项目资料原文件缺失")).foregroundStyle(.secondary)
                        }
                        Picker(AppLocalization.string("批量分类"), selection: $bulkCategory) {
                            ForEach(ProjectDocumentCategory.allCases, id: \.self) { category in
                                Text(category.displayName).tag(category)
                            }
                        }
                        Button {
                            onBulkSetCategory(selectedDocuments, bulkCategory)
                            selectedLinkedDocumentIds.removeAll()
                            selectedUnlinkedDocumentIds.removeAll()
                        } label: {
                            Label(AppLocalization.string("应用分类到选中附件"), systemImage: "tag.fill")
                        }
                    }
                }

                Section(String(format: AppLocalization.string("已关联附件 (%lld)"), Int64(linkedDocuments.count))) {
                    if linkedDocuments.isEmpty {
                        ContentUnavailableView(
                            AppLocalization.string("暂无附件"),
                            systemImage: "paperclip",
                            description: Text(AppLocalization.string("可拍照、扫描或关联已有项目资料。"))
                        )
                    } else {
                        if !selectedLinkedDocumentIds.isEmpty {
                            Button(String(format: AppLocalization.string("移除选中 %lld 项"), Int64(selectedLinkedDocumentIds.count))) {
                                for document in linkedDocuments where selectedLinkedDocumentIds.contains(document.id) {
                                    onDetach(document)
                                }
                                selectedLinkedDocumentIds.removeAll()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        ForEach(linkedDocuments) { document in
                            ProjectFinancialAttachmentRow(
                                document: document,
                                isSelected: selectedLinkedDocumentIds.contains(document.id),
                                trailingTitle: AppLocalization.string("移除"),
                                onToggleSelection: { toggleLinked(document.id) },
                                onAction: { onDetach(document) }
                            )
                        }
                    }
                }

                Section(AppLocalization.string("新增附件")) {
                    Button(AppLocalization.string("扫描添加")) {
                        showScanner = true
                    }
                    Button(AppLocalization.string("从文件导入附件")) {
                        showFileImporter = true
                    }
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label(AppLocalization.string("从相册选择照片"), systemImage: "photo.on.rectangle")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button(AppLocalization.string("拍照保存")) {
                            imagePickerSource = .camera
                            showImagePicker = true
                        }
                    }
                }

                Section(AppLocalization.string("缺票自动匹配")) {
                    if autoMatchedDocuments.isEmpty {
                        ContentUnavailableView(
                            AppLocalization.string("暂无匹配建议"),
                            systemImage: "wand.and.stars",
                            description: Text(AppLocalization.string("建议先在资料里补录金额、日期或单位名称，再回来一键关联。"))
                        )
                    } else {
                        ForEach(autoMatchedDocuments) { suggestion in
                            HStack(alignment: .top, spacing: AppSpacing.tight) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion.document.title)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(suggestion.document.category.displayName)
                                        if suggestion.document.amount.isPositive {
                                            Text(AppPrivacyMask.displayMoney(suggestion.document.amount))
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    Text(Formatters.displayDateText(suggestion.document.createdAt))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(AppLocalization.string("关联")) {
                                    onAttach(suggestion.document)
                                }
                                .buttonStyle(.appProminent())
                                .font(.caption2.weight(.semibold))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section(AppLocalization.string("关联已有资料")) {
                    if unlinkedDocuments.isEmpty {
                        ContentUnavailableView(
                            AppLocalization.string("暂无可关联资料"),
                            systemImage: "doc.badge.plus",
                            description: Text(AppLocalization.string("导入项目资料后可在这里关联到当前流水。"))
                        )
                    } else {
                        if !selectedUnlinkedDocumentIds.isEmpty {
                            Button(String(format: AppLocalization.string("关联选中 %lld 项"), Int64(selectedUnlinkedDocumentIds.count))) {
                                for document in unlinkedDocuments where selectedUnlinkedDocumentIds.contains(document.id) {
                                    onAttach(document)
                                }
                                selectedUnlinkedDocumentIds.removeAll()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        ForEach(unlinkedDocuments) { document in
                            ProjectFinancialAttachmentRow(
                                document: document,
                                isSelected: selectedUnlinkedDocumentIds.contains(document.id),
                                trailingTitle: AppLocalization.string("关联"),
                                warning: document.linkedFinancialRecordId != nil && document.linkedFinancialRecordId != record.id ? AppLocalization.string("已关联其他账目，点击后将重新关联") : nil,
                                onToggleSelection: { toggleUnlinked(document.id) },
                                onAction: { onAttach(document) }
                            )
                        }
                    }
                }
            }
            .disabled(liveRecord == nil || !store.canEditBusinessData)
            .navigationTitle(AppLocalization.string("票据附件管理"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
        }
        .alert(pickerError, isPresented: Binding(get: { !pickerError.isEmpty }, set: { if !$0 { pickerError = "" } })) {
            Button(AppLocalization.string("确定")) { pickerError = "" }
        }
        .onChange(of: liveRecord == nil) { _, removed in if removed { dismiss() } }
        .sheet(isPresented: $showScanner) {
            if VNDocumentCameraViewController.isSupported {
                DocumentScannerView(onSave: { data, pages in
                    showScanner = false
                    if liveRecord != nil { onScan(data, pages) }
                }, onError: { message in
                    showScanner = false
                    pickerError = message
                }, onCancel: { showScanner = false })
            } else {
                Button(AppLocalization.string("关闭")) { showScanner = false }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: Self.allowedImportTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                pendingDocumentImportRequest = ProjectDocumentImportConfirmationRequest(
                    urls: urls,
                    defaultSettings: importLedgerDefaultSettings
                )
            } else if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                pickerError = error.localizedDescription
            }
        }
        .sheet(item: $pendingDocumentImportRequest) { request in
            ProjectDocumentImportConfirmationSheet(
                urls: request.urls,
                defaultSettings: request.defaultSettings
            ) { settings in
                onImportFiles(request.urls, settings)
                pendingDocumentImportRequest = nil
            }
        }
        .sheet(isPresented: $showImagePicker) {
            ImagePickerView(sourceType: imagePickerSource) { image in
                onImportImage(image, AppLocalization.string("来源: 拍照"))
            }
        }
        .appFilePreview($previewURL)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                await importPhotoLibraryItem(item)
            }
        }
    }

    private func importPhotoLibraryItem(_ item: PhotosPickerItem) async {
        let image = await ImageDownsampleService.pickerImage(item)
        await MainActor.run {
            if let image {
                onImportImage(image, AppLocalization.string("来源: 相册"))
            } else if !Task.isCancelled {
                pickerError = AppLocalization.string("图片导入失败。")
            }
            selectedPhotoItem = nil
        }
    }

    private var importLedgerDefaultSettings: ProjectDocumentImportLedgerSettings {
        ProjectDocumentImportLedgerSettings(
            category: ProjectDetailFinanceDocumentHelper.documentCategory(for: record.category),
            formedAt: record.date
        )
    }

    private func toggleLinked(_ id: UUID) {
        if selectedLinkedDocumentIds.contains(id) {
            selectedLinkedDocumentIds.remove(id)
        } else {
            selectedLinkedDocumentIds.insert(id)
        }
    }

    private func toggleUnlinked(_ id: UUID) {
        if selectedUnlinkedDocumentIds.contains(id) {
            selectedUnlinkedDocumentIds.remove(id)
        } else {
            selectedUnlinkedDocumentIds.insert(id)
        }
    }
}
