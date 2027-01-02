import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VisionKit

struct BatchReceiptOCRQueueView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let projectID: UUID
    var showsDismissButton: Bool = false

    @State private var coordinator = BatchReceiptOCRQueueCoordinator()
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var photoSelections: [PhotosPickerItem] = []
    @State private var showDuplicateConfirm = false
    @State private var operationNotice: OperationToastNotice?

    private var existingRecords: [ProjectFinancialRecord] {
        store.projectFinancialRecords.filter { $0.projectId == projectID }
    }

    var body: some View {
        List {
            intakeSection
            if !coordinator.items.isEmpty {
                summarySection
                queueSection
            }
        }
        .navigationTitle(AppLocalization.string("finance.batchOCR.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { dismiss() }
                }
            }
            if !coordinator.selectedValidItems.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(
                        format: AppLocalization.string("finance.batchOCR.postActionFormat"),
                        Int64(coordinator.selectedValidItems.count)
                    )) {
                        requestPostSelected()
                    }
                    .disabled(coordinator.isPosting || coordinator.isRunningOCR || coordinator.isImportingPhotos)
                    .accessibilityIdentifier("batch-receipt-ocr-post")
                }
            }
        }
        .sheet(isPresented: $showScanner) {
            DocumentScannerView(
                onSave: { data, pageCount in
                    showScanner = false
                    coordinator.enqueueScannedPDF(data, pageCount: pageCount)
                },
                onError: { message in
                    showScanner = false
                    coordinator.lastError = message
                },
                onCancel: {
                    showScanner = false
                }
            )
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: ProjectFinancialReceiptOCRSupport.allowedImportTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                coordinator.enqueueImportedURLs(urls)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    coordinator.lastError = error.localizedDescription
                }
            }
        }
        .onChange(of: photoSelections) { _, items in
            guard !items.isEmpty else { return }
            let picked = items
            photoSelections = []
            coordinator.importPickedPhotos(count: picked.count) { index in
                guard let image = await ImageDownsampleService.pickerImage(picked[index]) else { return nil }
                return await Task.detached(priority: .userInitiated) {
                    Task.isCancelled ? nil : image.jpegData(compressionQuality: 0.85)
                }.cancellationLinkedValue
            }
        }
        .alert(AppLocalization.string("重复票据风险"), isPresented: $showDuplicateConfirm) {
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("finance.batchOCR.confirmDuplicatePost")) {
                executePostSelected()
            }
        } message: {
            Text(AppLocalization.string("finance.batchOCR.duplicateAlertMessage"))
        }
        .onDisappear {
            coordinator.cleanupStagingFiles()
        }
        .operationToast(notice: $operationNotice)
    }

    private var intakeSection: some View {
        Section(AppLocalization.string("finance.batchOCR.intakeSection")) {
            if VNDocumentCameraViewController.isSupported {
                Button {
                    showScanner = true
                } label: {
                    Label(AppLocalization.string("finance.batchOCR.scanMultiple"), systemImage: "doc.viewfinder.fill")
                }
                .accessibilityIdentifier("batch-receipt-ocr-scan")
                Toggle(AppLocalization.string("finance.batchOCR.splitPagesToggle"), isOn: $coordinator.splitMultiPageScan)
                    .font(.subheadline)
            }
            PhotosPicker(
                selection: $photoSelections,
                maxSelectionCount: 20,
                matching: .images
            ) {
                Label(AppLocalization.string("finance.batchOCR.pickPhotos"), systemImage: "photo.on.rectangle.angled")
            }
            .accessibilityIdentifier("batch-receipt-ocr-photos")

            Button {
                showFileImporter = true
            } label: {
                Label(AppLocalization.string("finance.batchOCR.importFiles"), systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("batch-receipt-ocr-files")
            if coordinator.isImportingPhotos { ProgressView() }

            if !coordinator.lastError.isEmpty {
                Text(coordinator.lastError)
                    .font(.footnote)
                    .foregroundStyle(Color.appRisk)
            }
            Text(AppLocalization.string("finance.batchOCR.intakeHint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .disabled(coordinator.isImportingPhotos || coordinator.isPosting)
    }

    private var summarySection: some View {
        Section(AppLocalization.string("finance.batchOCR.summarySection")) {
            LabeledContent(
                AppLocalization.string("finance.batchOCR.queueTotal"),
                value: String(format: AppLocalization.string("%lld 项"), Int64(coordinator.items.count))
            )
            LabeledContent(
                AppLocalization.string("finance.batchOCR.readyCount"),
                value: String(format: AppLocalization.string("%lld 笔"), Int64(coordinator.selectedValidItems.count))
            )
            if let total = coordinator.selectedTotalAmount {
                LabeledContent(
                    AppLocalization.string("finance.batchOCR.selectedAmount"),
                    value: AppPrivacyMask.displayMoney(total)
                )
                .font(.headline)
            }
            if coordinator.isRunningOCR {
                HStack(spacing: AppSpacing.tight) {
                    ProgressView()
                    Text(AppLocalization.string("finance.batchOCR.recognizing"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !coordinator.selectedValidItems.isEmpty {
                Button {
                    requestPostSelected()
                } label: {
                    Label(
                        String(
                            format: AppLocalization.string("finance.batchOCR.postButtonFormat"),
                            Int64(coordinator.selectedValidItems.count)
                        ),
                        systemImage: "checkmark.circle.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.appProminent(tint: .appPrimaryAction))
                .disabled(coordinator.isPosting || coordinator.isRunningOCR || coordinator.isImportingPhotos)
            }
        }
    }

    private var queueSection: some View {
        Section(AppLocalization.string("finance.batchOCR.queueSection")) {
            ForEach($coordinator.items) { $item in
                let warnings = coordinator.duplicateWarnings(
                    for: item,
                    projectID: projectID,
                    existingRecords: existingRecords
                )
                BatchReceiptOCRQueueRowView(
                    item: $item,
                    warnings: warnings,
                    onRetryOCR: { coordinator.retryOCR(itemID: item.id) },
                    onRemove: { coordinator.removeItem(id: item.id) }
                )
            }
        }
    }

    private func requestPostSelected() {
        guard !coordinator.selectedValidItems.isEmpty else { return }
        if coordinator.hasAnyDuplicateWarnings(projectID: projectID, existingRecords: existingRecords) {
            showDuplicateConfirm = true
        } else {
            executePostSelected()
        }
    }

    private func executePostSelected() {
        Task { @MainActor in
            do {
                let count = try await coordinator.postSelectedItems(projectID: projectID, store: store)
                if count > 0 {
                    AppHaptics.success()
                    operationNotice = .info(String(
                        format: AppLocalization.string("finance.batchOCR.postedNoticeFormat"),
                        Int64(count)
                    ))
                }
            } catch {
                AppHaptics.error()
                coordinator.lastError = error.localizedDescription
            }
        }
    }
}
