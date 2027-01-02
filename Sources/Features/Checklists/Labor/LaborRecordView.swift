import SwiftUI

struct LaborRecordView: View {
    enum LaborFormField: Hashable {
        case workers
        case hours
        case unitRate
        case advanceDeduction
    }

    @Environment(DataStore.self) var store
    @AppStorage(UserPreferenceKeys.laborSavedTeams) var savedTeamsRaw = ""
    @AppStorage(UserPreferenceKeys.laborSavedWorkTypes) var savedWorkTypesRaw = ""
    let focusedLaborId: UUID?
    @State var searchText = ""
    @State var showAdd = false
    @State var editingRecord: LaborRecord?
    @State var didOpenFocusedLabor = false
    @State var newDate = Date()
    @State var newWorkers = ""
    @State var newDays = ""
    @State var newWorkloadUnit: LaborWorkloadUnit = .workday
    @State var newUnitRate = ""
    @State var newAdvanceDeduction = ""
    @State var pendingUnitRates: [String: String] = [:]
    @State var newWorkType = ""
    @State var newTeamName = ""
    @State var newIsSettled = false
    @State var newNote = ""
    @State var newProjectId: UUID?
    @State var projectFilter: UUID?
    @State var settlementFilter: Bool? = nil
    @State var unitFilter: LaborUnitFilterChip = .all
    @State var pendingBulkUnit: LaborWorkloadUnit?
    @State var pendingBulkRecordIDs = Set<UUID>()
    @State var showBulkUnitConfirmation = false
    @State var operationNotice: OperationToastNotice?
    @State var undoableDeletion = UndoableDeletionCoordinator()
    @State var exportPayload: ExportPayload?
    @State var showExporter = false
    @State var exportProjectFilter: UUID?
    @State var exportTeamFilter = ""
    @State var exportWorkTypeFilter = ""
    @State var exportStartDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State var exportEndDate = Date()
    @State var showExportConfig = false
    @State var exportAfterDismiss = false
    @State var showAttendanceMatrix = false
    @State var showSettlementFinanceSheet = false
    @State var exportFormat: LaborExportFormat = .signedPDF
    @State var exportSignerName = ""
    @State var exportSignature: LaborSettlementSignature?

    init(focusedLaborId: UUID? = nil, initialProjectId: UUID? = nil) {
        self.focusedLaborId = focusedLaborId
        _projectFilter = State(initialValue: initialProjectId)
    }
}

/// All fields that identify the signed sheet, including edits to existing records.
struct LaborSettlementScope: Equatable {
    let projectID: UUID?
    let team: String
    let trade: String
    let start: CalendarDay
    let end: CalendarDay
    let signerName: String
    let records: [LaborRecord]
    let projectNames: [UUID: String]

    init(projectID: UUID?, team: String, trade: String, start: CalendarDay, end: CalendarDay,
         signerName: String, records: [LaborRecord], projects: [Project]) {
        self.projectID = projectID
        self.team = team
        self.trade = trade
        self.start = start
        self.end = end
        self.signerName = signerName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.records = records.filter { record in
            guard projectID == nil || projectID == record.projectId,
                  team.isEmpty || team == record.teamName, trade.isEmpty || trade == record.workType,
                  let day = record.date.calendarDay() else { return false }
            return day >= start && day <= end
        }
        let ids = Set(self.records.compactMap(\.projectId))
        projectNames = Dictionary(projects.filter { ids.contains($0.id) }.map { ($0.id, $0.name) },
                                  uniquingKeysWith: { first, _ in first })
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.projectID == rhs.projectID && lhs.team == rhs.team && lhs.trade == rhs.trade &&
            lhs.start == rhs.start && lhs.end == rhs.end && lhs.signerName == rhs.signerName &&
            lhs.projectNames == rhs.projectNames && lhs.records.elementsEqual(rhs.records) { a, b in
                a.matchesSettlementSnapshot(b)
            }
    }

    var canExportSettlement: Bool {
        !records.isEmpty && LaborSettlementTotals(records).isValid
    }

    static func amount(_ record: LaborRecord) -> MoneyValue {
        LaborSettlementWorkflowService.lineGross(record)
    }

    static func total(_ records: [LaborRecord]) -> MoneyValue {
        records.reduce(.zero) { $0 + amount($1) }
    }

    static func deductionTotal(_ records: [LaborRecord]) -> MoneyValue {
        records.reduce(.zero) { $0 + ReportBuilder.laborAdvanceDeduction($1) }
    }

    static func netTotal(_ records: [LaborRecord]) -> MoneyValue {
        records.reduce(.zero) { $0 + ReportBuilder.laborNetPayable($1) }
    }

    @MainActor
    static func displayMoney(_ value: MoneyValue) -> String {
        value.isValid ? AppPrivacyMask.displayMoney(value) : AppLocalization.string("待核对")
    }
}

/// Advances are a signed offset. Only posting a financial expense requires a positive net.
struct LaborSettlementTotals {
    private(set) var workdays = QuantityValue.zero
    private(set) var hours = QuantityValue.zero
    private(set) var total = MoneyValue.zero
    private(set) var deduction = MoneyValue.zero
    private(set) var net = MoneyValue.zero
    private(set) var settled = MoneyValue.zero
    private(set) var unsettled = MoneyValue.zero

    var isValid: Bool {
        workdays.isValid && hours.isValid && total.isValid && deduction.isValid &&
            net.isValid && settled.isValid && unsettled.isValid
    }

    init(_ records: [LaborRecord]) {
        for record in records {
            let work = record.hours.isValid ? record.totalWorkload : QuantityValue(.nan)
            switch record.workloadUnit {
            case .hour: hours = hours + work
            case .workday: workdays = workdays + work
            case .legacyUnspecified: break
            }
            let lineNet = ReportBuilder.laborNetPayable(record)
            total += LaborSettlementScope.amount(record)
            deduction += ReportBuilder.laborAdvanceDeduction(record)
            net += lineNet
            if record.isSettled { settled += lineNet } else { unsettled += lineNet }
        }
    }

    static func workloadText(_ quantity: QuantityValue, unit: String) -> String {
        guard let value = quantity.optionalDecimal else { return AppLocalization.string("数量待核对") }
        return value.formatted(.number.precision(.fractionLength(0...4))) + " " + unit
    }
}

struct LaborSettlementSignature {
    let scope: LaborSettlementScope
    let strokes: HandwrittenSignatureData
    let signedAt: String

    init?(scope: LaborSettlementScope, strokes: HandwrittenSignatureData, signedAt: String = Formatters.displayNow()) {
        guard scope.canExportSettlement, !strokes.isEmpty else { return nil }
        self.scope = scope
        self.strokes = strokes
        self.signedAt = signedAt
    }
}

extension LaborRecordView {
    @ViewBuilder
    var exportFilters: some View {
        Section(AppLocalization.string("筛选范围")) {
            Picker(AppLocalization.string("项目"), selection: $exportProjectFilter) {
                Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                ForEach(store.projects) { p in Text(p.name).tag(p.id as UUID?) }
            }
            Picker(AppLocalization.string("班组"), selection: $exportTeamFilter) {
                Text(AppLocalization.string("全部班组")).tag("")
                ForEach(savedTeams, id: \.self) { t in Text(t).tag(t) }
            }
            Picker(AppLocalization.string("工种"), selection: $exportWorkTypeFilter) {
                Text(AppLocalization.string("全部工种")).tag("")
                ForEach(savedWorkTypes, id: \.self) { t in Text(t).tag(t) }
            }
            DatePicker(AppLocalization.string("从"), selection: $exportStartDate, displayedComponents: .date)
            DatePicker(AppLocalization.string("至"), selection: $exportEndDate, displayedComponents: .date)
        }
        Section {
            Picker(AppLocalization.string("格式"), selection: $exportFormat) {
                ForEach(LaborExportFormat.allCases, id: \.self) { f in
                    Text(f.displayName).tag(f)
                }
            }
        }
    }

    func signatureSection(_ scope: LaborSettlementScope) -> some View {
        let totals = LaborSettlementTotals(scope.records)
        return Section(AppLocalization.string("labor_settlement_signature_section")) {
            LabeledContent(AppLocalization.string("人工条数"), value: String(scope.records.count))
            LabeledContent(AppLocalization.string("合计人工费"), value: LaborSettlementScope.displayMoney(totals.total))
            if totals.deduction.isPositive || !totals.deduction.isValid {
                LabeledContent(AppLocalization.string("labor.advance.column"), value: LaborSettlementScope.displayMoney(totals.deduction))
                LabeledContent(AppLocalization.string("labor.netPayable.column"), value: LaborSettlementScope.displayMoney(totals.net))
            }
            LabeledContent(AppLocalization.string("待结算金额"), value: LaborSettlementScope.displayMoney(totals.unsettled))
            if totals.isValid {
                TextField(AppLocalization.string("labor_settlement_signer_placeholder"), text: $exportSignerName)
                HandwrittenSignaturePadView(signature: Binding(
                    get: { exportSignature?.scope == scope ? exportSignature?.strokes ?? .init() : .init() },
                    set: { exportSignature = LaborSettlementSignature(scope: scope, strokes: $0) }
                ))
                Text(AppLocalization.string("修改范围、签字人或明细后需重新签字。留空可导出待签单据。"))
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text(AppLocalization.string("cost_basis_incomplete")).foregroundStyle(Color.appWarning)
            }
        }
    }
}
