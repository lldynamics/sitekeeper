import PDFKit
import SwiftUI

private struct FieldReportPreviewLine: Identifiable {
    let id: Int
    let text: String
}

struct ProjectFieldReportView: View {
    let project: Project
    @Environment(DataStore.self) private var store
    @State private var startDate = Calendar.current.startOfDay(for: Date())
    @State private var endDate = Calendar.current.startOfDay(for: Date())
    @State private var kind: FieldReportKind = .daily
    @State private var selectedPhotoIDs: Set<String> = []
    @State private var preview = ProjectReportPreview()

    private var liveProject: Project { store.projects.first { $0.id == project.id } ?? project }
    private var period: ProjectReportPeriod {
        ProjectReportPeriod(start: startDate, end: kind == .daily ? startDate : endDate)
    }
    private var report: ProjectFieldReport {
        ProjectFieldReport(project: liveProject, period: period, logs: store.dailyLogs,
                           todos: store.siteTodos, tasks: store.progressTasks)
    }

    var body: some View {
        let snapshot = report
        let photos = snapshot.photos
        let photoIDs = Set(photos.map(\.id))
        let selection = selectedPhotoIDs.intersection(photoIDs)
        List {
            Section(AppLocalization.string("报表设置")) {
                Text(liveProject.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("field-report-project")
                Picker(AppLocalization.string("报表类型"), selection: $kind) {
                    ForEach(FieldReportKind.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .accessibilityIdentifier("field-report-kind")
                DatePicker(AppLocalization.string("开始日期"), selection: $startDate, displayedComponents: .date)
                if kind == .weekly {
                    DatePicker(AppLocalization.string("结束日期"), selection: $endDate, displayedComponents: .date)
                }
                if !period.isValid {
                    Text(AppLocalization.string("结束日期不能早于开始日期。")).foregroundStyle(Color.appRisk)
                }
            }
            FieldReportPhotoPicker(photos: photos, timeZone: snapshot.period.timeZone, count: selection.count, selected: $selectedPhotoIDs)
            Section {
                Button {
                    prepareCombined(snapshot, selection: selection)
                } label: {
                    Label(AppLocalization.string("report.preview.combined"), systemImage: "doc.richtext")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.appProminent())
                .disabled(!period.isValid || selection.isEmpty)
                .accessibilityIdentifier("field-report-combined")
                Button {
                    prepareBody(snapshot, selection: selection)
                } label: {
                    Label(AppLocalization.string("预览正文 PDF"), systemImage: "doc.text.magnifyingglass")
                        .frame(minHeight: 44)
                }
                .disabled(!period.isValid)
                .accessibilityIdentifier("field-report-body")
                Button {
                    preparePhotos(snapshot, selection: selection)
                } label: {
                    Label(AppLocalization.string("预览独立照片 PDF"), systemImage: "photo.on.rectangle")
                        .frame(minHeight: 44)
                }
                .disabled(!period.isValid || selection.isEmpty)
                .accessibilityIdentifier("field-report-photos")
            } footer: {
                Text(AppLocalization.string("打开 PDF 预览后，可手动点击分享；不会自动发送。"))
            }
            Section(AppLocalization.string("报表内容预览")) {
                let reportLines = ReportBuilder.fieldReportContentLines(snapshot, title: kind.title)
                    .enumerated()
                    .map { FieldReportPreviewLine(id: $0.offset, text: $0.element) }
                ForEach(reportLines) { line in
                    if !line.text.isEmpty {
                        Text(line.text).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .accessibilityIdentifier("field-report-list")
        .navigationTitle(AppLocalization.string("日报与周报"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(ProjectReportPreviewModifier(preview: preview))
        .onChange(of: photoIDs) { _, validIDs in selectedPhotoIDs.formIntersection(validIDs) }
        .onChange(of: kind) { _, newValue in
            if newValue == .weekly {
                endDate = Calendar.current.date(byAdding: .day, value: 6, to: startDate) ?? startDate
            }
        }
    }

    private func prepareCombined(_ report: ProjectFieldReport, selection: Set<String>) {
        let title = kind.title
        preview.prepare(name: "field-report-combined", recordMilestone: true) {
            try ReportBuilder.makeFieldReportCombinedPDF(report, title: title, selectedPhotoIDs: selection)
        }
    }

    private func prepareBody(_ report: ProjectFieldReport, selection: Set<String>) {
        let title = kind.title
        preview.prepare(name: "field-report", recordMilestone: true) {
            ReportBuilder.makeFieldReportPDF(report, title: title, selectedPhotoIDs: selection)
        }
    }

    private func preparePhotos(_ report: ProjectFieldReport, selection: Set<String>) {
        preview.prepare(name: "field-report-photos") {
            try ReportBuilder.makeFieldReportPhotosPDF(report, selectedPhotoIDs: selection)
        }
    }
}

private struct FieldReportPhotoPicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var minimumWidth: CGFloat = 132
    let photos: [ProjectFieldReportPhoto]
    let timeZone: TimeZone
    let count: Int
    @Binding var selected: Set<String>

    var body: some View {
        Section {
            if photos.isEmpty {
                Text(AppLocalization.string("本期间没有日志照片。")).foregroundStyle(.secondary)
            } else {
                selectionControls
                let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: minimumWidth))]
                LazyVGrid(columns: columns, spacing: AppSpacing.normal) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { index, item in
                        let isSelected = selected.contains(item.id)
                        Button {
                            if isSelected { selected.remove(item.id) } else { selected.insert(item.id) }
                        } label: {
                            FieldReportPhotoCard(item: item, timeZone: timeZone, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("field-report-photo-\(index)")
                    }
                }
            }
        } header: {
            Text(AppLocalization.string("可选照片"))
        } footer: {
            if !photos.isEmpty { Text(AppLocalization.string("report.photos.help")) }
        }
    }

    private var selectionControls: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(String(format: AppLocalization.string("已选 %lld / %lld 张"), Int64(count), Int64(photos.count)))
                .font(.body.weight(.medium))
                .monospacedDigit()
                .accessibilityIdentifier("field-report-photo-count")
            if !typeSize.isAccessibilitySize { Spacer() }
            Button {
                selected = count == photos.count ? [] : Set(photos.map(\.id))
            } label: {
                Text(count == photos.count ? AppLocalization.string("清空选择") : AppLocalization.string("全选"))
                    .foregroundStyle(Color.appPrimaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("field-report-select-all")
        }
    }
}

private struct FieldReportPhotoCard: View {
    let item: ProjectFieldReportPhoto
    let timeZone: TimeZone
    let isSelected: Bool
    @State private var image: UIImage?
    @State private var failed = false
    @State private var revision = 0

    var body: some View {
        let name = item.photo.fileName
        let shape = RoundedRectangle(cornerRadius: AppCornerRadius.medium)
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            thumbnail
            if failed {
                Text(AppLocalization.string("图片已丢失或不可读取")).foregroundStyle(Color.appRisk)
            }
            Text(item.date.calendarDay(in: timeZone)?.storageText ?? item.date.storageText).monospacedDigit()
            Text(item.photo.tag.displayName).fontWeight(.medium)
            if !item.photo.note.isEmpty { Text(item.photo.note).foregroundStyle(.secondary) }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(AppSpacing.tight)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color.appSubCardBackground, in: shape)
        .overlay(shape.stroke(isSelected ? Color.appPrimaryText : Color.appEngineeringStroke, lineWidth: isSelected ? 2 : 1))
        .contentShape(shape)
        .reloadThumbnail(onInvalidationOfCanonicalPath: PhotoStorage.cacheCanonicalPath(for: name)) {
            image = nil
            revision &+= 1
        }
        .task(id: revision) {
            failed = false
            let key = ThumbnailCacheKey(canonicalPath: PhotoStorage.cacheCanonicalPath(for: name), maxPixelSize: 512, variant: "fieldReport")
            let result = await StorageThumbnailCache.image(for: key) {
                ThumbnailImageDecoder.decode(at: PhotoStorage.fileURL(for: name), maxPixelSize: key.pixelSize)
            }
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }

    private var thumbnail: some View {
        Color.appCardBackground
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").font(.title2)
                } else {
                    ProgressView()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.small))
            .overlay(alignment: .topTrailing) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.appPrimaryText : Color.secondary)
                    .background(Color.appCardBackground, in: Circle())
                    .padding(6)
            }
            .accessibilityHidden(true)
    }
}

private enum FieldReportKind: String, CaseIterable, Identifiable {
    case daily, weekly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .daily: AppLocalization.string("施工日报")
        case .weekly: AppLocalization.string("施工周报")
        }
    }
}

@MainActor
@Observable
final class ProjectReportPreview {
    private(set) var pdf: ShareablePDF?
    var errorMessage: String?
    private var task: Task<Void, Never>?
    var isPreparing: Bool { task != nil }

    func prepare(name: String, recordMilestone: Bool = false, render: @escaping @Sendable () throws -> Data) {
        guard !isPreparing, pdf == nil else { return }
        errorMessage = nil
        task = Task {
            // A cancelled job can finish after the next one starts.
            defer { if !Task.isCancelled { task = nil } }
            do {
                let result = try await ProjectReportPreviewFile.prepare(name: name, render: render)
                guard !Task.isCancelled else {
                    ProjectReportPreviewFile.discard(result.url)
                    return
                }
                pdf = result
                if recordMilestone { AppReviewPrompter.shared.recordCompletedMilestone(.reportPrepared) }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                errorMessage = error is ReportBuilder.FieldReportError
                    ? AppLocalization.string("report.photoPDF.incomplete")
                    : AppLocalization.string("报表文件写入失败，请重试。")
            }
        }
    }

    func close() {
        task?.cancel()
        task = nil
        if let pdf { ProjectReportPreviewFile.discard(pdf.url) }
        pdf = nil
    }
}

struct ProjectReportPreviewModifier: ViewModifier {
    let preview: ProjectReportPreview

    func body(content: Content) -> some View {
        content
            .disabled(preview.isPreparing)
            .overlay {
                if preview.isPreparing {
                    VStack {
                        ProgressView(AppLocalization.string("export.status.generating"))
                        Button(role: .cancel) { preview.close() } label: {
                            Text(AppLocalization.string("取消")).frame(minWidth: 44, minHeight: 44)
                        }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium))
                }
            }
            .sheet(item: Binding(get: { preview.pdf }, set: { if $0 == nil { preview.close() } })) { pdf in
                AppPDFPreviewSheet(url: pdf.url, shareablePDF: pdf, onClose: { preview.close() })
            }
            .onDisappear { preview.close() }
            .alert(AppLocalization.string("无法生成报表"), isPresented: Binding(
                get: { preview.errorMessage != nil },
                set: { if !$0 { preview.errorMessage = nil } }
            )) {
                Button(AppLocalization.string("关闭"), role: .cancel) { preview.errorMessage = nil }
            } message: { Text(preview.errorMessage ?? "") }
    }
}

/// Preview URLs are newly generated temporary files; no project data is edited.
enum ProjectReportPreviewFile {
    private static let pdfIO = SerialFileIO(label: "com.chengjinfang.sitekeeper.field-report", qos: .userInitiated)

    static func prepare(name: String, render: @escaping @Sendable () throws -> Data) async throws -> ShareablePDF {
        try await pdfIO.run {
            let data = try render()
            try Task.checkCancellation()
            guard let document = PDFDocument(data: data), document.pageCount > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let url = try write(data, name: name)
            return ShareablePDF(url: url, data: data)
        }
    }

    static func discard(_ url: URL) {
        Task { try? await pdfIO.run { ExportFileURLPreparer.cleanup(fileURL: url) } }
    }

    static func write(_ data: Data, name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectReportPreviews", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(name)-\(UUID().uuidString).pdf")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        BackupArchiveSecurity.applyDataProtection(to: url)
        return url
    }
}
