import SwiftUI
import PDFKit

struct ProjectDetailView: View {
    let projectId: UUID
    let initialMode: ProjectDetailMode?
    let focus: ProjectDetailFocus?
    let autoOpenFinancialAdd: Bool
    let autoOpenDocumentScanSetup: Bool
    let autoOpenDeliveryGuide: Bool

    init(
        projectId: UUID,
        initialMode: ProjectDetailMode? = nil,
        focus: ProjectDetailFocus? = nil,
        autoOpenFinancialAdd: Bool = false,
        autoOpenDocumentScanSetup: Bool = false,
        autoOpenDeliveryGuide: Bool = false
    ) {
        self.projectId = projectId
        self.initialMode = initialMode
        self.focus = focus
        self.autoOpenFinancialAdd = autoOpenFinancialAdd
        self.autoOpenDocumentScanSetup = autoOpenDocumentScanSetup
        self.autoOpenDeliveryGuide = autoOpenDeliveryGuide
    }

    var body: some View {
        ProjectDetailContainer(
            projectId: projectId,
            initialMode: initialMode,
            focus: focus,
            autoOpenFinancialAdd: autoOpenFinancialAdd,
            autoOpenDocumentScanSetup: autoOpenDocumentScanSetup,
            autoOpenDeliveryGuide: autoOpenDeliveryGuide
        )
    }
}

/// Only data explicitly approved on the preparation screen may reach the client UI.
/// Keep the contents in memory. A relaunch restores just the authentication gate.
struct ClientPresentation: Identifiable {
    enum Selection: Hashable {
        case task(UUID)
        case photo(UUID)
        case drawing(UUID)
    }
    let id = UUID()
    let version: UUID
    let showReview: Bool
    struct Progress: Identifiable {
        let id: UUID
        let title: String
        let fraction: Double
    }
    struct Drawing: Identifiable {
        let id: UUID
        let title: String
        let fileName: String
        let type: String
    }
    struct Photo: Identifiable {
        let id: UUID
        let fileName: String
    }
    let project: String
    let progress: [Progress]
    let reviewCount: Int
    let doneCount: Int
    let quote: MoneyValue?
    let photos: [Photo]
    let drawings: [Drawing]

    init(project: Project, tasks: [ProgressTask], todos: [SiteTodo], quotes: [QuoteItem],
         logs: [DailyLog], drawings: [ProjectDrawing], selected: Set<Selection>, showQuote: Bool,
         showReview: Bool = false, version: UUID = UUID()) {
        self.version = version
        self.showReview = showReview
        self.project = project.name
        progress = tasks.filter { $0.projectId == project.id && selected.contains(.task($0.id)) }
            .map { Progress(id: $0.id, title: $0.title, fraction: $0.clampedCompletion) }
        let reviews = showReview ? todos.filter { $0.projectId == project.id && $0.review != nil } : []
        reviewCount = reviews.count
        doneCount = reviews.filter(\.isDone).count
        quote = showQuote ? ProjectBusinessQuoteMetrics(project: project, quotes: quotes).amount : nil
        photos = logs.filter { $0.projectId == project.id }.flatMap(\.photoAttachments)
            .filter { selected.contains(.photo($0.id)) }.map { Photo(id: $0.id, fileName: $0.fileName) }
        self.drawings = drawings.filter { $0.projectId == project.id && $0.isCurrentVersion && selected.contains(.drawing($0.id)) }
            .map { Drawing(id: $0.id, title: $0.name, fileName: $0.fileName, type: $0.fileType) }
    }
}

@MainActor
enum ClientSession {
    static var snapshot: (token: String, data: ClientPresentation)?

    static func authorizeExit(_ evaluator: any AppLockAuthEvaluating) async -> Bool {
        await evaluator.evaluateDeviceOwnerAuthentication(localizedReason: AppLocalization.string("client.exit")) == .succeeded
    }
}

struct ClientPresentationSetup: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UserPreferenceKeys.clientSession) private var session = ""
    @State private var selected: Set<ClientPresentation.Selection> = []
    @State private var preview: ClientPresentation?
    @State private var showReview = false
    @State private var dataChanged = false
    @State private var showQuote = false
    @State private var unavailable = false
    let project: Project

    private func selection(_ id: ClientPresentation.Selection) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { enabled in
            if enabled { selected.insert(id) } else { selected.remove(id) }
        })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(project.name).font(.headline)
                    Text(AppLocalization.string("client.about")).font(.callout).foregroundStyle(.secondary)
                    if dataChanged { Text(AppLocalization.string("数据已变化，请重新预览。")).foregroundStyle(Color.appWarning) }
                }
                Section(AppLocalization.string("client.progress")) {
                    ForEach(store.projectStore.progressTasks(for: project.id)) { task in
                        Toggle(task.title, isOn: selection(.task(task.id)))
                    }
                    Toggle(AppLocalization.string("显示整改完成数和总数"), isOn: $showReview)
                    if !AppPrivacyMask.isEnabledForDisplay,
                       let amount = ProjectBusinessQuoteMetrics(project: project, quotes: store.financeStore.quoteItems(for: project.id)).amount {
                        Toggle(AppLocalization.string("client.quote") + " · " + ReportBuilder.money(amount), isOn: $showQuote)
                    }
                }
                Section(AppLocalization.string("client.files")) {
                    ForEach(store.projectStore.dailyLogs(for: project.id).flatMap(\.photoAttachments)) { photo in
                        Toggle(isOn: selection(.photo(photo.id))) {
                            ClientPhoto(file: photo.fileName).frame(height: 100)
                        }
                    }
                    ForEach(store.projectStore.projectDrawings(for: project.id).filter(\.isCurrentVersion)) { drawing in
                        Toggle(drawing.name, isOn: selection(.drawing(drawing.id)))
                    }
                }
            }
            .navigationTitle(AppLocalization.string("client.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(AppLocalization.string("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("预览展示内容"), action: preparePreview)
                        .accessibilityIdentifier("client-preview")
                }
            }
            .navigationDestination(item: $preview) { data in
                List {
                    ClientPresentationContent(data: data)
                    if unavailable { Text(AppLocalization.string("client.unavailable")).foregroundStyle(Color.appWarning) }
                }
                .navigationTitle(AppLocalization.string("预览展示内容"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(AppLocalization.string("client.start")) { startPresentation(data) }
                            .accessibilityIdentifier("client-start")
                    }
                }
            }
        }
    }

    private func preparePreview() {
        guard let current = store.projects.first(where: { $0.id == project.id }) else {
            dataChanged = true
            return
        }
        dataChanged = false
        unavailable = false
        preview = ClientPresentation(
            project: current, tasks: store.projectStore.progressTasks(for: project.id),
            todos: store.projectStore.siteTodos(for: project.id), quotes: store.financeStore.quoteItems(for: project.id),
            logs: store.projectStore.dailyLogs(for: project.id), drawings: store.projectStore.projectDrawings(for: project.id),
            selected: selected, showQuote: showQuote && !AppPrivacyMask.isEnabledForDisplay,
            showReview: showReview, version: store.dataVersion
        )
    }

    private func startPresentation(_ data: ClientPresentation) {
        guard data.version == store.dataVersion, store.canEditBusinessData,
              data.quote == nil || !AppPrivacyMask.isEnabledForDisplay else {
            dataChanged = true
            preview = nil
            return
        }
        guard LocalAuthEvaluator().canEvaluateDeviceOwnerAuthentication() else {
            unavailable = true
            return
        }
        let token = UUID().uuidString
        ClientSession.snapshot = (token, data)
        dismiss()
        session = token
    }
}

extension ClientPresentation: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct ClientPresentationContent: View {
    let data: ClientPresentation

    private var averageProgress: Double? {
        guard !data.progress.isEmpty else { return nil }
        return data.progress.map(\.fraction).reduce(0, +) / Double(data.progress.count)
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: AppSpacing.normal) {
                HStack(alignment: .top, spacing: AppSpacing.normal) {
                    Image(systemName: "building.2.crop.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Color.appPrimaryAction)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(data.project)
                            .font(.title2.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(AppLocalization.string("client.title"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.appPrimaryAction)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.appPrimarySurface, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                if let averageProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(AppLocalization.string("client.overallProgress"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int((averageProgress * 100).rounded()))%")
                                .font(.headline.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(Color.appSuccess)
                        }
                        ProgressView(value: averageProgress, total: 1)
                            .tint(Color.appSuccess)
                    }
                    .padding(AppSpacing.normal)
                    .background(Color.appSubCardBackground, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .stroke(Color.appEngineeringStroke, lineWidth: 1)
                    )
                }
            }
            .padding(.vertical, 4)
        }

        if !data.progress.isEmpty || data.showReview || data.quote != nil {
            Section(AppLocalization.string("client.progress")) {
                ForEach(data.progress) { task in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(task.title)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text("\(Int((task.fraction * 100).rounded()))%")
                                .font(.caption.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(task.fraction >= 1 ? Color.appSuccess : Color.appPrimaryAction)
                        }
                        ProgressView(value: task.fraction, total: 1)
                            .tint(task.fraction >= 1 ? Color.appSuccess : Color.appPrimaryAction)
                    }
                    .padding(.vertical, 2)
                }
                if data.showReview {
                    HStack(spacing: AppSpacing.tight) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(Color.appSuccess)
                        Text(String(format: AppLocalization.string("client.review"), Int64(data.doneCount), Int64(data.reviewCount)))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    .padding(.vertical, 2)
                }
                if let amount = data.quote {
                    LabeledContent(AppLocalization.string("client.quote")) {
                        Text(AppPrivacyMask.displayMoney(amount))
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(Color.appPrimaryAction)
                    }
                }
            }
        }

        if !data.photos.isEmpty {
            Section(AppLocalization.string("现场照片")) {
                ForEach(data.photos) { photo in
                    ClientPhoto(file: photo.fileName)
                        .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                                .stroke(Color.appEngineeringStroke, lineWidth: 1)
                        )
                        .padding(.vertical, 4)
                }
            }
        }

        if !data.drawings.isEmpty {
            Section(AppLocalization.string("client.drawingsSection")) {
                ForEach(data.drawings) { item in
                    ClientDrawing(drawing: item)
                        .padding(.vertical, 4)
                }
            }
        }
    }
}

private struct ClientPhoto: View {
    let file: String
    var body: some View {
        AsyncPhotoThumbnailImageView(fileName: file, maxPointSize: 700) { image in
            image.resizable().scaledToFit()
        } placeholder: { Image(systemName: "photo") }
    }
}

private struct ClientDrawing: View {
    let drawing: ClientPresentation.Drawing
    @State private var page: UIImage?
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading) {
            Label(drawing.title, systemImage: "doc")
            if let page {
                Image(uiImage: page).resizable().scaledToFit()
            } else if loading {
                ProgressView()
            } else {
                Text(AppLocalization.string("仅展示图纸名称，无法预览原图。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: drawing.id) {
            page = nil
            loading = true
            defer { if !Task.isCancelled { loading = false } }
            guard !["dwg", "dxf"].contains(drawing.type.lowercased()) else { return }
            let url = DrawingStorage.fileURL(for: drawing.fileName)
            let isPDF = drawing.type.lowercased() == "pdf"
            let result = await StorageThumbnailCache.preview(
                url: url, size: CGSize(width: 1280, height: 1280), variant: "clientDrawing", isPDF: isPDF
            ) {
                ThumbnailImageDecoder.decode(at: url, maxPixelSize: 1280)?.image
            }
            if !Task.isCancelled { page = result }
        }
    }
}

struct ClientPresentationView: View {
    @Binding var session: String
    @State private var authenticating = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if let snapshot = ClientSession.snapshot, snapshot.token == session {
                    ClientPresentationContent(data: snapshot.data)
                }
                if failed { Text(AppLocalization.string("client.unavailable")).foregroundStyle(Color.appWarning) }
            }
            .navigationTitle(AppLocalization.string("client.title"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        let current = session
                        authenticating = true
                        Task { @MainActor in
                            defer { authenticating = false }
                            guard await ClientSession.authorizeExit(LocalAuthEvaluator()), current == session else {
                                failed = true
                                return
                            }
                            ClientSession.snapshot = nil
                            session = ""
                        }
                    } label: { Label(AppLocalization.string("client.exit"), systemImage: "lock.open") }
                    .disabled(authenticating)
                    .accessibilityIdentifier("client-authenticate-exit")
                }
            }
        }
        .interactiveDismissDisabled()
    }
}
