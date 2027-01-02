import Foundation

enum DrawingAvailabilityFilter: String, CaseIterable, Identifiable {
    case all
    case current
    case missing
    case externalOpenFailed
    case unchecked

    var id: Self { self }

    var title: String {
        switch self {
        case .all:
            return AppLocalization.string("全部图纸")
        case .current:
            return AppLocalization.string("当前版")
        case .missing:
            return AppLocalization.string("原件缺失")
        case .externalOpenFailed:
            return AppLocalization.string("外部失败")
        case .unchecked:
            return AppLocalization.string("未检查")
        }
    }

    var icon: String {
        switch self {
        case .all:
            return "tray.full"
        case .current:
            return "checkmark.seal.fill"
        case .missing:
            return "exclamationmark.triangle.fill"
        case .externalOpenFailed:
            return "arrow.up.forward.app.fill"
        case .unchecked:
            return "questionmark.circle.fill"
        }
    }

    func matches(_ drawing: ProjectDrawing) -> Bool {
        switch self {
        case .all:
            return true
        case .current:
            return drawing.isCurrentVersion
        case .missing:
            return drawing.fileAvailabilityStatus == .missing
        case .externalOpenFailed:
            return !drawing.externalOpenFailureReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .unchecked:
            return drawing.fileAvailabilityStatus == .unknown
        }
    }
}

struct DrawingListViewModel {
    var projects: [Project] { didSet { rebuildDerived() } }
    var drawings: [ProjectDrawing] { didSet { rebuildDerived() } }
    var selectedProjectID: UUID? { didSet { rebuildDerived() } }
    var searchText: String { didSet { rebuildDerived() } }
    var recentDrawingIDs: [UUID] { didSet { rebuildDerived() } }
    var availabilityFilter: DrawingAvailabilityFilter = .all { didSet { rebuildFilterDerived() } }

    private var projectNamesByID: [UUID: String] = [:]
    private(set) var sortedDrawings: [ProjectDrawing] = []
    private var projectScopedDrawings: [ProjectDrawing] = []
    private var searchScopedDrawings: [ProjectDrawing] = []
    private(set) var filteredDrawings: [ProjectDrawing] = []
    private(set) var currentFilteredDrawings: [ProjectDrawing] = []
    private(set) var historicalFilteredDrawings: [ProjectDrawing] = []
    private(set) var recentDrawings: [ProjectDrawing] = []
    private var filterCounts: [DrawingAvailabilityFilter: Int] = [:]

    init(
        projects: [Project],
        drawings: [ProjectDrawing],
        selectedProjectID: UUID?,
        searchText: String,
        recentDrawingIDs: [UUID],
        availabilityFilter: DrawingAvailabilityFilter = .all
    ) {
        self.projects = projects
        self.drawings = drawings
        self.selectedProjectID = selectedProjectID
        self.searchText = searchText
        self.recentDrawingIDs = recentDrawingIDs
        self.availabilityFilter = availabilityFilter
        rebuildDerived()
    }

    var normalizedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func count(for filter: DrawingAvailabilityFilter) -> Int {
        filterCounts[filter] ?? 0
    }

    var scannableDrawings: [ProjectDrawing] {
        projectScopedDrawings
    }

    var filteredResultSummary: String? {
        guard availabilityFilter != .all else { return nil }
        return String(
            format: AppLocalization.string("筛选 %@，%lld 张图纸"),
            availabilityFilter.title,
            Int64(filteredDrawings.count)
        )
    }

    private mutating func rebuildDerived() {
        var names: [UUID: String] = [:]
        names.reserveCapacity(projects.count)
        for project in projects where names[project.id] == nil {
            names[project.id] = project.name
        }
        projectNamesByID = names

        let supported = drawings.filter(Self.isSupportedDrawing(_:))
        if supported.count > 1 {
            let keyed = supported.map { drawing in
                (drawing: drawing, date: Formatters.parseDateOrDateTime(drawing.importedAt) ?? .distantPast)
            }
            sortedDrawings = keyed.sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.drawing.name.localizedStandardCompare(rhs.drawing.name) == .orderedAscending
            }.map(\.drawing)
        } else {
            sortedDrawings = supported
        }

        if let selectedProjectID {
            projectScopedDrawings = sortedDrawings.filter { $0.projectId == selectedProjectID }
        } else {
            projectScopedDrawings = sortedDrawings
        }

        let trimmed = normalizedSearchText
        if trimmed.isEmpty {
            searchScopedDrawings = projectScopedDrawings
        } else {
            let foldedQuery = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            searchScopedDrawings = projectScopedDrawings.filter { matchesSearch($0, foldedQuery: foldedQuery) }
        }

        filterCounts = Self.computeFilterCounts(for: searchScopedDrawings)
        rebuildFilterDerived()
    }

    private static func computeFilterCounts(for drawings: [ProjectDrawing]) -> [DrawingAvailabilityFilter: Int] {
        var counts: [DrawingAvailabilityFilter: Int] = [:]
        for filter in DrawingAvailabilityFilter.allCases { counts[filter] = 0 }
        counts[.all] = drawings.count
        for drawing in drawings {
            if drawing.isCurrentVersion { counts[.current, default: 0] += 1 }
            if drawing.fileAvailabilityStatus == .missing { counts[.missing, default: 0] += 1 }
            if !drawing.externalOpenFailureReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                counts[.externalOpenFailed, default: 0] += 1
            }
            if drawing.fileAvailabilityStatus == .unknown { counts[.unchecked, default: 0] += 1 }
        }
        return counts
    }

    private mutating func rebuildFilterDerived() {
        if availabilityFilter == .all {
            filteredDrawings = searchScopedDrawings
        } else {
            filteredDrawings = searchScopedDrawings.filter(availabilityFilter.matches(_:))
        }

        var current: [ProjectDrawing] = []
        var historical: [ProjectDrawing] = []
        current.reserveCapacity(filteredDrawings.count)
        for drawing in filteredDrawings {
            if drawing.isCurrentVersion {
                current.append(drawing)
            } else {
                historical.append(drawing)
            }
        }
        currentFilteredDrawings = current
        historicalFilteredDrawings = historical

        if recentDrawingIDs.isEmpty || filteredDrawings.isEmpty {
            recentDrawings = []
        } else {
            let byID = Dictionary(filteredDrawings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            recentDrawings = recentDrawingIDs.compactMap { byID[$0] }
        }
    }

    private func matchesSearch(_ drawing: ProjectDrawing, foldedQuery: String) -> Bool {
        let fields = [
            drawing.name,
            drawing.drawingNumber,
            drawing.discipline,
            drawing.floorArea,
            drawing.fileName,
            drawing.version,
            drawing.issuedAt.storageText,
            drawing.receiver,
            drawing.fileType,
            drawing.fileAvailabilityStatus.displayName,
            drawing.externalOpenFailureReason,
            drawing.issueStatus.displayName,
            drawing.issueNote,
            drawing.note,
            projectName(for: drawing.projectId),
            ProjectDetailDrawingHelper.zipEntryPath(for: drawing) ?? "",
            ProjectDetailDrawingHelper.zipFolderPath(for: drawing) ?? ""
        ]
        return fields.contains { value in
            !value.isEmpty && value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).contains(foldedQuery)
        }
    }

    func projectName(for projectID: UUID) -> String {
        projectNamesByID[projectID] ?? AppLocalization.string("未知项目")
    }

    static func recentDrawingIDs(from rawValue: String) -> [UUID] {
        rawValue
            .split(separator: "\n")
            .compactMap { UUID(uuidString: String($0)) }
    }

    static func rawRecentDrawingIDs(recording drawingID: UUID, in rawValue: String, limit: Int = 12) -> String {
        var ids = recentDrawingIDs(from: rawValue)
        ids.removeAll { $0 == drawingID }
        ids.insert(drawingID, at: 0)
        return ids.prefix(limit).map(\.uuidString).joined(separator: "\n")
    }

    static func isSupportedDrawing(_ drawing: ProjectDrawing) -> Bool {
        ProjectDrawing.allowedFileExtensions.contains(drawing.fileType.lowercased())
    }
}
