import SwiftUI

struct ProjectDocumentsView: View {
    @Environment(DataStore.self) var store
    let project: Project
    let documents: [ProjectDocument]
    let requiredCategories: [ProjectDocumentCategory]
    let progressTasks: [ProgressTask]
    let financialRecords: [ProjectFinancialRecord]
    let constructionMethods: [ConstructionMethod]
    let icon: (ProjectDocumentCategory) -> String
    let onOpen: (ProjectDocument) -> Void
    let onLink: (UUID, UUID) -> Void
    let onScanCategory: (ProjectDocumentCategory) -> Void
    @State var inspectedFiles: (key: ProjectFileScanKey, result: ProjectDocumentDeliveryInspection)?
    @State var categoryFilter: DocumentCategoryFilter = .all
    @State private var relationFilter: DocumentRelationFilter = .all
    @State private var useDateRange = false
    @State private var startDate = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var endDate = Date()
    @State private var minAmount = ""
    @State private var maxAmount = ""
    @State var operationNotice: OperationToastNotice?
    @State var showSaveTemplatePrompt = false
    @State private var showFilterSheet = false
    @State var templateName = ""

    private var hasInvalidAmountFilter: Bool {
        !InputValidator.validate(minAmount, kind: .amount, requirement: .optionalNonNegative).isValid ||
            !InputValidator.validate(maxAmount, kind: .amount, requirement: .optionalNonNegative).isValid
    }

    private var filteredDocuments: [ProjectDocument] {
        Self.filtered(
            documents, category: categoryFilter, relation: relationFilter,
            dates: useDateRange ? (startDate, endDate) : nil, minAmount: minAmount, maxAmount: maxAmount
        )
    }

    static func filtered(
        _ documents: [ProjectDocument], category: DocumentCategoryFilter, relation: DocumentRelationFilter,
        dates: (Date, Date)?, minAmount: String, maxAmount: String
    ) -> [ProjectDocument] {
        let calendar = Calendar.current
        let range = dates.map { first, last in
            let start = calendar.startOfDay(for: min(first, last))
            let end = calendar.startOfDay(for: max(first, last))
            return start..<(calendar.date(byAdding: .day, value: 1, to: end) ?? end)
        }
        let minimum = NumericInputSupport.money(minAmount).optionalDecimal
        let maximum = NumericInputSupport.money(maxAmount).optionalDecimal
        return documents.filter { document in
            guard category.matches(document), relation.matches(document) else { return false }
            if let range {
                guard let date = parseDate(document.createdAt), range.contains(date) else { return false }
            }
            let amount = document.amount.optionalDecimal
            if let minimum, amount.map({ $0 >= minimum }) != true { return false }
            if let maximum, amount.map({ $0 <= maximum }) != true { return false }
            return true
        }
    }

    private var suggestedMatches: [DocumentFinancialMatch] {
        filteredDocuments.compactMap { document in
            guard document.linkedFinancialRecordId == nil else { return nil }
            return ProjectFinancialDocumentMatcher.bestMatch(
                for: document,
                in: financialRecords
            )
        }
    }

    var body: some View {
        let key = ProjectFileScanKey(projectID: project.id, version: store.projectStore.fileSearchVersion)
        Group {
            checklistSection
                .task(id: key) { await inspectFiles(key: key) }
            if hasInvalidAmountFilter {
                Text(AppLocalization.string("document_filter_invalid")).foregroundStyle(Color.appRisk)
            }

            if !documents.isEmpty || hasActiveFilters {
                Section {
                    Button {
                        showFilterSheet = true
                    } label: {
                        HStack {
                            Label(
                                AppLocalization.string("筛选"),
                                systemImage: hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
                            )
                            .foregroundStyle(hasActiveFilters ? Color.appPrimaryAction : .primary)
                            Spacer()
                            Text(filterSummary)
                                .font(.caption.weight(hasActiveFilters ? .semibold : .regular))
                                .foregroundStyle(hasActiveFilters ? Color.appPrimaryAction : .secondary)
                                .lineLimit(1)
                        }
                    }
                    if hasActiveFilters {
                        Button(AppLocalization.string("清除筛选")) {
                            AppHaptics.impact(.light)
                            resetFilters()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appRisk)
                    }
                }
            }

            Section(String(format: AppLocalization.string("资料 (%lld)"), Int64(filteredDocuments.count))) {
                if filteredDocuments.isEmpty {
                    AppActionableEmptyState(
                        title: documents.isEmpty ? AppLocalization.string("还没有资料") : AppLocalization.string("没有匹配资料"),
                        systemImage: "doc.viewfinder",
                        message: documents.isEmpty ? AppLocalization.string("扫描票据或导入资料后可关联账目。") : AppLocalization.string("调整筛选条件后再看。")
                    ) {
                        Button {
                            if documents.isEmpty {
                                onScanCategory(primaryDocumentCategoryForEmptyAction)
                            } else {
                                resetFilters()
                            }
                        } label: {
                            Label(
                                documents.isEmpty ? AppLocalization.string("扫描/导入资料") : AppLocalization.string("清除筛选"),
                                systemImage: documents.isEmpty ? "doc.viewfinder" : "line.3.horizontal.decrease.circle"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.appProminent())
                    }
                } else {
                    if !suggestedMatches.isEmpty {
                        ProjectDocumentMatchSuggestionsView(
                            matches: suggestedMatches,
                            onLink: onLink
                        )
                    }
                    ForEach(filteredDocuments) { document in
                        documentRow(document)
                    }
                }
            }
        }
        .sheet(isPresented: $showFilterSheet) {
            AppBusinessFormSheet(
                title: AppLocalization.string("资料筛选"),
                cancelTitle: AppLocalization.string("重置"),
                primaryActionTitle: AppLocalization.string("完成"),
                isPrimaryActionDisabled: hasInvalidAmountFilter,
                onCancel: { resetFilters() },
                onPrimaryAction: { showFilterSheet = false }
            ) {
                if hasInvalidAmountFilter { Text(AppLocalization.string("document_filter_invalid")).foregroundStyle(Color.appRisk) }
                ProjectDocumentsFilterFormSection(
                    categoryFilter: $categoryFilter,
                    relationFilter: $relationFilter,
                    useDateRange: $useDateRange,
                    startDate: $startDate,
                    endDate: $endDate,
                    minAmount: $minAmount,
                    maxAmount: $maxAmount
                )
            }
            .appKeyboardToolbar {
                KeyboardDismissToolbar {
                    AppKeyboard.dismiss()
                }
            }
        }
        .operationToast(notice: $operationNotice)
        .alert(AppLocalization.string("保存资料清单模板"), isPresented: $showSaveTemplatePrompt) {
            TextField(AppLocalization.string("模板名称"), text: $templateName)
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("保存")) {
                saveCurrentChecklistTemplate()
            }
        } message: {
            Text(AppLocalization.string("保存后，新建或编辑工程时可以直接套用。"))
        }
    }
}

extension ProjectDocumentsView {
    private func documentRow(_ document: ProjectDocument) -> some View {
        Button {
            onOpen(document)
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.normal) {
                Image(systemName: icon(document.category))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appDoc)
                    .frame(width: 34, height: 34)
                    .background(Color.appDocSurfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(document.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    documentMetaLine(document)
                    Text(Formatters.displayDateText(document.createdAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    let registerLine = documentRegisterSummary(for: document)
                    if !registerLine.isEmpty {
                        Text(registerLine).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    let linkedTitles = linkedMethodTitles(for: document)
                    if !linkedTitles.isEmpty {
                        Text(String(format: AppLocalization.string("工艺: %@"), linkedTitles.joined(separator: AppLocalization.string("、"))))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).padding(.top, 4)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func documentMetaLine(_ document: ProjectDocument) -> some View {
        HStack(spacing: 6) {
            Text(document.category.displayName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.appDoc)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.appDocSurfaceSubtle, in: Capsule())
            Text(String(format: AppLocalization.string("%lld 页"), Int64(document.pageCount)))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if document.amount.isPositive {
                Text(AppPrivacyMask.displayMoney(document.amount))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.appPrimaryAction)
            }
            if document.linkedFinancialRecordId != nil {
                Label(AppLocalization.string("已关联账目"), systemImage: "link")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.appSuccess)
            }
        }
    }

    private var hasActiveFilters: Bool {
        categoryFilter != .all || relationFilter != .all || useDateRange || !minAmount.isEmpty || !maxAmount.isEmpty
    }

    private var filterSummary: String {
        guard hasActiveFilters else { return AppLocalization.string("全部资料") }
        var parts: [String] = []
        if categoryFilter != .all { parts.append(categoryFilter.displayName) }
        if relationFilter != .all { parts.append(relationFilter.displayName) }
        if useDateRange { parts.append(AppLocalization.string("日期")) }
        if !minAmount.isEmpty || !maxAmount.isEmpty { parts.append(AppLocalization.string("金额")) }
        return parts.joined(separator: " · ")
    }

    private func resetFilters() {
        categoryFilter = .all
        relationFilter = .all
        useDateRange = false
        minAmount = ""
        maxAmount = ""
    }

    private static func parseDate(_ text: BusinessDateValue) -> Date? {
        if let dt = Formatters.parseDateOrDateTime(text) {
            return dt
        }
        return Formatters.date.date(from: text)
    }

    private func linkedMethodTitles(for document: ProjectDocument) -> [String] {
        guard !document.linkedConstructionMethodIDs.isEmpty else { return [] }
        let lookup = Dictionary(uniqueKeysWithValues: constructionMethods.map { method in
            (method.id, methodTitle(method))
        })
        return document.linkedConstructionMethodIDs.compactMap { lookup[$0] }
    }

    private func documentRegisterSummary(for document: ProjectDocument) -> String {
        [
            document.versionDisplayText,
            document.submissionStatus.displayName,
            document.formedAt.isEmpty ? nil : String(format: AppLocalization.string("形成 %@"), document.formedAt.storageText),
            document.responsiblePerson.isEmpty ? nil : String(format: AppLocalization.string("责任人 %@"), document.responsiblePerson),
            document.workSection.isEmpty ? nil : document.workSection
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    private func methodTitle(_ method: ConstructionMethod) -> String {
        let title = method.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trade = method.trade.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.isEmpty ? AppLocalization.string("未命名工艺") : title
        return trade.isEmpty ? displayTitle : "\(trade) · \(displayTitle)"
    }
}
