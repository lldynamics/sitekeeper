import SwiftUI

struct ProjectAcceptanceRecordsView: View {
    @Environment(DataStore.self) private var store
    let projectID: UUID
    @State private var selectedTemplateID = "mep"
    @State private var editing: AcceptanceSelection?
    @State private var previewPDF: ShareablePDF?
    @State private var archivedPreviewURL: URL?
    @State private var busyRecordID: UUID?
    @State private var notice: OperationToastNotice?
    @State private var errorMessage = ""

    init(project: Project) {
        projectID = project.id
    }

    private var currentProject: Project? {
        store.projects.first { $0.id == projectID }
    }

    private var candidatePhotos: [AcceptancePhotoAttachment] {
        Self.projectLogPhotos(for: projectID, logs: store.dailyLogs)
    }

    private var taggedPhotoCount: Int {
        store.dailyLogs
            .filter { $0.projectId == projectID }
            .flatMap(\.photoAttachments)
            .filter { $0.tag == .hiddenWork || $0.tag == .completionAcceptance }
            .count
    }

    var body: some View {
        List {
            if let project = currentProject {
                templateCreateSection(project)
                savedRecordsSection(project)
            } else {
                ContentUnavailableView(AppLocalization.string("项目不存在"), systemImage: "questionmark.folder")
            }
        }
        .navigationTitle(AppLocalization.string("acceptance.template.entry"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { selection in
            ProjectAcceptanceEditorSheet(
                projectID: projectID,
                record: selection.record,
                expected: selection.expected,
                candidatePhotos: candidatePhotos
            )
        }
        .sheet(item: Binding(
            get: { previewPDF },
            set: { if $0 == nil { cleanupPreviewPDF() } }
        )) { item in
            AppPDFPreviewSheet(
                url: item.url,
                title: AppLocalization.string("acceptance.template.exportPDF"),
                shareablePDF: item,
                onClose: { cleanupPreviewPDF() }
            )
        }
        .appFilePreview($archivedPreviewURL)
        .alert(AppLocalization.string("操作失败"), isPresented: Binding(
            get: { !errorMessage.isEmpty },
            set: { if !$0 { errorMessage = "" } }
        )) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        .operationToast(notice: $notice)
        .onDisappear { cleanupPreviewPDF() }
    }

    private func templateCreateSection(_ project: Project) -> some View {
        Section(AppLocalization.string("acceptance.template.select")) {
            Picker(AppLocalization.string("acceptance.template.type"), selection: $selectedTemplateID) {
                ForEach(ProjectAcceptanceRecord.builtInTemplates) { template in
                    Text(AppLocalization.string(String.LocalizationValue(template.titleKey))).tag(template.id)
                }
            }
            LabeledContent(
                AppLocalization.string("acceptance.template.photoCount"),
                value: "\(taggedPhotoCount)"
            )
            .monospacedDigit()
            Button {
                let template = ProjectAcceptanceRecord.builtInTemplates.first { $0.id == selectedTemplateID }
                    ?? ProjectAcceptanceRecord.builtInTemplates[0]
                var draft = ProjectAcceptanceRecord.makeFromTemplate(template)
                draft.inspector = project.managerName
                editing = AcceptanceSelection(record: draft, expected: nil)
            } label: {
                Label(AppLocalization.string("acceptance.action.createFromTemplate"), systemImage: "plus.circle.fill")
            }
            .disabled(!store.canEditBusinessData)
            .accessibilityIdentifier("acceptance.create-from-template")
        }
    }

    private func savedRecordsSection(_ project: Project) -> some View {
        Section(AppLocalization.string("acceptance.records.sectionTitle")) {
            if project.acceptanceRecords.isEmpty {
                Text(AppLocalization.string("acceptance.records.empty"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(project.acceptanceRecords) { record in
                    recordCard(record, project: project)
                }
            }
        }
    }

    private func recordCard(_ record: ProjectAcceptanceRecord, project: Project) -> some View {
        let archivedDoc = record.archivedDocumentID.flatMap { id in
            store.projectDocuments.first { $0.id == id && $0.projectId == project.id }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                editing = AcceptanceSelection(record: record, expected: record)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(record.title).font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Text("\(record.passedCount)/\(record.items.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(record.passedCount == record.items.count ? Color.appSuccess : Color.appWarning)
                    }
                    let meta = [
                        record.location,
                        Formatters.displayDateText(record.inspectedAt),
                        String(format: AppLocalization.string("acceptance.photoCountFmt"), Int64(record.photoFileNames.count))
                    ].filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(meta).font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            recordActionButtons(record, project: project, archivedDoc: archivedDoc)
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await deleteRecord(record) }
            } label: {
                Label(AppLocalization.string("删除"), systemImage: "trash")
            }
            .disabled(!store.canEditBusinessData || busyRecordID != nil)
        }
    }

    private func recordActionButtons(
        _ record: ProjectAcceptanceRecord,
        project: Project,
        archivedDoc: ProjectDocument?
    ) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { await exportPreview(record, project: project) }
            } label: {
                Label(AppLocalization.string("acceptance.template.exportPDF"), systemImage: "doc.richtext")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(busyRecordID != nil)

            if let archivedDoc {
                Button { openArchivedDocument(archivedDoc) } label: {
                    Label(AppLocalization.string("acceptance.action.openArchived"), systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(Color.appSuccess)
            } else {
                Button {
                    Task { await archiveToDocuments(record, project: project) }
                } label: {
                    Label(AppLocalization.string("acceptance.action.archiveToDocs"), systemImage: "folder.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(!store.canEditBusinessData || busyRecordID != nil)
            }
        }
    }

    private struct AcceptanceSelection: Identifiable {
        var id: UUID { record.id }
        let record: ProjectAcceptanceRecord
        let expected: ProjectAcceptanceRecord?
    }
}

extension ProjectAcceptanceRecordsView {
    private func exportPreview(_ record: ProjectAcceptanceRecord, project: Project) async {
        busyRecordID = record.id
        defer { busyRecordID = nil }
        let selectedPhotos = Self.resolvePhotos(for: record, in: candidatePhotos)
        let pdfData = await Self.renderPDFData(project: project, record: record, photos: selectedPhotos)
        do {
            let url = try ProjectReportPreviewFile.write(pdfData, name: "Acceptance-\(record.templateID)")
            AppReviewPrompter.shared.recordCompletedMilestone(.reportPrepared)
            previewPDF = ShareablePDF(url: url, data: pdfData)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func archiveToDocuments(_ record: ProjectAcceptanceRecord, project: Project) async {
        busyRecordID = record.id
        defer { busyRecordID = nil }
        let selectedPhotos = Self.resolvePhotos(for: record, in: candidatePhotos)
        let pdfData = await Self.renderPDFData(project: project, record: record, photos: selectedPhotos)
        do {
            let title = "\(record.title) (\(Formatters.displayDateText(record.inspectedAt)))"
            try await store.archiveGeneratedPDFDocument(
                pdfData: pdfData,
                projectID: project.id,
                source: .acceptance(record),
                title: title,
                category: record.archiveCategory,
                responsiblePerson: record.inspector,
                formedAt: record.inspectedAt,
                workSection: record.location,
                note: record.conclusion
            )
            notice = .info(AppLocalization.string("acceptance.notice.archived"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteRecord(_ record: ProjectAcceptanceRecord) async {
        busyRecordID = record.id
        defer { busyRecordID = nil }
        do {
            try await store.deleteProjectAcceptanceRecord(id: record.id, projectID: projectID, expected: record)
            notice = .info(AppLocalization.string("acceptance.notice.deleted"))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openArchivedDocument(_ document: ProjectDocument) {
        switch ProjectDetailFinanceDocumentActions.previewURL(for: document) {
        case .success(let url): archivedPreviewURL = url
        case .failure(let message): errorMessage = message
        }
    }

    private func cleanupPreviewPDF() {
        guard let url = previewPDF?.url else { return }
        previewPDF = nil
        ExportFileURLPreparer.cleanup(fileURL: url)
    }

    static func projectLogPhotos(for projectID: UUID, logs: [DailyLog]) -> [AcceptancePhotoAttachment] {
        var seen = Set<String>()
        var result: [AcceptancePhotoAttachment] = []
        let projectLogs = logs
            .filter { $0.projectId == projectID }
            .sorted { $0.date.storageText > $1.date.storageText }
        for log in projectLogs {
            let dateText = Formatters.displayDateText(log.date)
            for photo in log.photoAttachments where seen.insert(photo.fileName).inserted {
                result.append(AcceptancePhotoAttachment(
                    fileName: photo.fileName,
                    dateText: dateText,
                    tagText: photo.tag.displayName,
                    note: photo.note
                ))
            }
        }
        return result
    }

    static func resolvePhotos(
        for record: ProjectAcceptanceRecord,
        in candidates: [AcceptancePhotoAttachment]
    ) -> [AcceptancePhotoAttachment] {
        let lookup = Dictionary(candidates.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
        return record.photoFileNames.map { fileName in
            lookup[fileName] ?? AcceptancePhotoAttachment(
                fileName: fileName,
                dateText: Formatters.displayDateText(record.inspectedAt),
                tagText: PhotoTag.hiddenWork.displayName,
                note: ""
            )
        }
    }

    static func renderPDFData(
        project: Project,
        record: ProjectAcceptanceRecord,
        photos: [AcceptancePhotoAttachment]
    ) async -> Data {
        var images: [String: UIImage] = [:]
        for photo in photos {
            if let img = await PhotoStorage.thumbnailAsync(for: photo.fileName, maxPixelSize: 900) {
                images[photo.fileName] = img
            }
        }
        return ReportBuilder.makeAcceptancePDF(
            project: project,
            record: record,
            photos: photos,
            imagesByFileName: images
        )
    }
}
