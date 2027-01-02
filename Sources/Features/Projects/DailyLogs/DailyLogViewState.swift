import SwiftUI
import PhotosUI

struct DailyLogComposerState {
    var date: BusinessDateValue = .today()
    var weather: String = ""
    var content: String = ""
    var workers: String = ""
    var safety: String = ""
    var materials: String = ""
    var tomorrowPlan: String = ""
    var qualityIssue: String = ""
    var rectification: String = ""
    var confirmer: String = ""
    var linkedMethodIDs: Set<UUID> = []
    var selectedPhotos: [PhotosPickerItem] = []
    var photoDrafts: [PhotoDraft] = []
    var appliedSeedSourceIDs: Set<UUID> = []
    var hasDraftContent: Bool {
        date != .today() || !photoDrafts.isEmpty || !linkedMethodIDs.isEmpty || !appliedSeedSourceIDs.isEmpty ||
            [weather, content, workers, safety, materials, tomorrowPlan, qualityIssue, rectification, confirmer]
                .contains { !$0.isEmpty }
    }

    mutating func reuse(_ log: DailyLog, includeOtherFields: Bool = false) {
        guard projectId == log.projectId else { return }
        if workers.isEmpty { workers = log.workers.wireText }
        if confirmer.isEmpty { confirmer = log.confirmer }
        if content.isEmpty { content = log.content }
        guard includeOtherFields else { return }
        reuseAdditionalFields(log)
    }

    private mutating func reuseAdditionalFields(_ log: DailyLog) {
        if safety.isEmpty { safety = log.safety }
        if materials.isEmpty { materials = log.materials }
        if tomorrowPlan.isEmpty { tomorrowPlan = log.tomorrowPlan }
        if qualityIssue.isEmpty { qualityIssue = log.qualityIssue }
        if rectification.isEmpty { rectification = log.rectification }
        if linkedMethodIDs.isEmpty { linkedMethodIDs = Set(log.linkedConstructionMethodIDs) }
    }

    var showLogCamera = false
    var cameraPhotoTag: PhotoTag = .general
    var projectId: UUID?

    init(
        initialProjectId: UUID? = nil,
        initialDate: Date = Date(),
        initialContent: String = "",
        initialPhotoDrafts: [PhotoDraft] = []
    ) {
        date = .day(CalendarDay(date: initialDate))
        content = initialContent
        photoDrafts = initialPhotoDrafts
        appliedSeedSourceIDs = Set(initialPhotoDrafts.compactMap(\.sourcePhotoID))
        projectId = initialProjectId
    }
}

struct DailyLogPhotoImportSession {
    struct Token: Equatable, Sendable {
        let sessionID: UUID
        let importID: UUID
    }

    private(set) var sessionID = UUID()
    private(set) var activeImportID: UUID?
    private(set) var processingCapture = false

    var isImporting: Bool {
        activeImportID != nil
    }

    mutating func beginImport(camera: Bool = false) -> Token {
        processingCapture = camera
        let importID = UUID()
        activeImportID = importID
        return Token(sessionID: sessionID, importID: importID)
    }

    func accepts(_ token: Token) -> Bool {
        token.sessionID == sessionID && token.importID == activeImportID
    }

    mutating func finishImport(_ token: Token) {
        guard accepts(token) else { return }
        activeImportID = nil
        processingCapture = false
    }

    mutating func reset() {
        sessionID = UUID()
        activeImportID = nil
        processingCapture = false
    }
}

struct DailyLogCalendarIndex {
    private let logsByDate: [CalendarDay: [DailyLog]]

    init(logs: [DailyLog]) {
        var grouped: [CalendarDay: [DailyLog]] = [:]
        for log in logs {
            guard let day = log.date.calendarDay() else { continue }
            grouped[day, default: []].append(log)
        }
        logsByDate = grouped
    }

    func logs(on date: Date) -> [DailyLog] {
        logsByDate[CalendarDay(date: date)] ?? []
    }
}

struct DailyLogEditorState: Codable, Equatable {
    var baseRecord: Data?
    var dateText: String?
    var logId: UUID?
    var date = BusinessDateValue.today()
    var weather = ""
    var content = ""
    var workers = ""
    var safety = ""
    var materials = ""
    var tomorrowPlan = ""
    var qualityIssue = ""
    var rectification = ""
    var confirmer = ""
    var linkedMethodIDs: Set<UUID> = []
    var projectId: UUID?
}

@MainActor
@Observable
final class DailyLogEditSession: Identifiable {
    let id: UUID
    private let store: BusinessDraftStore
    private let initial: DailyLogEditorState
    private var status: DraftStatus
    var fields: DailyLogEditorState
    var errorMessage: String?

    private enum DraftStatus {
        case unreadable
        case pending(DailyLogEditorState)
        case ready
    }

    var isReady: Bool {
        if case .ready = status { return true }
        return false
    }

    var hasPendingDraft: Bool {
        if case .pending = status { return true }
        return false
    }

    init(log: DailyLog, store: BusinessDraftStore) {
        id = log.id
        self.store = store
        let original = DailyLogEditorState(
            baseRecord: BusinessDraftStore.fingerprint(log), logId: log.id, date: log.date,
            weather: log.weather, content: log.content, workers: log.workers.wireText, safety: log.safety,
            materials: log.materials, tomorrowPlan: log.tomorrowPlan, qualityIssue: log.qualityIssue,
            rectification: log.rectification, confirmer: log.confirmer,
            linkedMethodIDs: Set(log.linkedConstructionMethodIDs), projectId: log.projectId
        )
        initial = original
        fields = original
        do {
            let draft = try store.load(DailyLogEditorState.self, key: .dailyEdit(log.id))
            if let draft, draft.logId != log.id { throw CocoaError(.fileReadCorruptFile) }
            status = draft.map(DraftStatus.pending) ?? .ready
        } catch {
            status = .unreadable
            errorMessage = error.localizedDescription
        }
    }

    func restoreDraft(from logs: [DailyLog]) {
        guard case .pending(var saved) = status else { return }
        if let text = saved.dateText { saved.date = BusinessDateValue(legacyText: text) }
        saved.baseRecord = logs.first { $0.id == id }.flatMap { BusinessDraftStore.fingerprint($0) }
        fields = saved
        errorMessage = nil
        status = .ready
    }

    func discardDraft() {
        guard hasPendingDraft else { return }
        do {
            try store.discard(key: .dailyEdit(id))
            errorMessage = nil
            status = .ready
        } catch { errorMessage = error.localizedDescription }
    }

    func persist(background: Bool = false) {
        guard isReady else { return }
        if fields == initial {
            do {
                try store.discard(key: .dailyEdit(id))
                errorMessage = nil
            } catch { errorMessage = error.localizedDescription }
            return
        }
        var draft = fields
        draft.dateText = fields.date.storageText
        store.persist(draft, key: .dailyEdit(id), background: background) { [weak self] message in
            self?.errorMessage = message
        }
    }
}

enum DailyLogDateFormatters {
    static let monthTitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("yyyyMM")
        return formatter
    }()

    static let dayTitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("Md")
        return formatter
    }()

    static let accessibilityDayTitle: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("yMMMMEEEEd")
        return formatter
    }()
}
