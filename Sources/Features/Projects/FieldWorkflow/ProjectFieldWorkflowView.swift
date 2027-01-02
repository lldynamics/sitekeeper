import SwiftUI

/// Project-local entry points keep the existing detail layout and navigation intact.
struct ProjectFieldWorkflowView: View {
    @Environment(DataStore.self) private var store
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    private let projectID: UUID

    init(project: Project) { projectID = project.id }

    var body: some View {
        Group {
            if let project = store.projects.first(where: { $0.id == projectID }) {
                let stats = workflowStats(for: project)
                List {
                    Section(project.name) {
                        NavigationLink { ProjectFieldReportView(project: project) } label: {
                            workflowRow(
                                title: AppLocalization.string("施工日报与周报"),
                                subtitle: stats.logsSubtitle,
                                systemImage: "doc.text.image",
                                tint: .appSuccess
                            )
                        }
                        .accessibilityIdentifier("project.field-report")
                        NavigationLink { ProjectMonthView(projectID: project.id) } label: {
                            workflowRow(
                                title: AppLocalization.string("month.title"),
                                subtitle: stats.monthSubtitle,
                                systemImage: "calendar.badge.clock",
                                tint: .appDoc
                            )
                        }
                        .accessibilityIdentifier("project.ledger-month")
                        NavigationLink { ProjectStatementView(project: project) } label: {
                            workflowRow(
                                title: AppLocalization.string("客户收款对账"),
                                subtitle: stats.statementSubtitle,
                                systemImage: "list.bullet.rectangle",
                                tint: .appFinance
                            )
                        }
                        .accessibilityIdentifier("project.customer-statement")
                        NavigationLink { MaterialFollowUpView(project: project) } label: {
                            workflowRow(
                                title: AppLocalization.string("采购与催货清单"),
                                subtitle: stats.materialsSubtitle,
                                systemImage: "shippingbox",
                                tint: .appInventory
                            )
                        }
                        .accessibilityIdentifier("project.material-follow-up")
                        NavigationLink { ProjectChangeOrdersView(project: project) } label: {
                            workflowRow(
                                title: AppLocalization.string("工程变更与增项"),
                                subtitle: stats.changeOrdersSubtitle,
                                systemImage: "doc.badge.plus",
                                tint: .appWarning
                            )
                        }
                        .accessibilityIdentifier("project.change-orders")
                        NavigationLink { ProjectAcceptanceRecordsView(project: project) } label: {
                            workflowRow(
                                title: AppLocalization.string("acceptance.template.entry"),
                                subtitle: stats.acceptanceSubtitle,
                                systemImage: "checkmark.seal",
                                tint: .appPrimaryAction
                            )
                        }
                        .accessibilityIdentifier("project.acceptance-templates")
                    }
                    Section {
                        Text(AppLocalization.string("导出前先预览项目、日期和内容；由你选择是否分享。增项确认单单独记录，不自动修改合同或账目。"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else {
                ContentUnavailableView(AppLocalization.string("项目不存在"), systemImage: "questionmark.folder")
            }
        }
        .navigationTitle(AppLocalization.string("现场汇报与核对"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func workflowRow(title: String, subtitle: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: AppSpacing.normal) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }

    private struct WorkflowStats {
        let logsSubtitle: String
        let monthSubtitle: String
        let statementSubtitle: String
        let materialsSubtitle: String
        let changeOrdersSubtitle: String
        let acceptanceSubtitle: String
    }

    private func workflowStats(for project: Project) -> WorkflowStats {
        let today = CalendarDay(date: Date())
        let projectLogs = store.dailyLogs.filter { $0.projectId == project.id }
        let todayLogCount = projectLogs.filter { $0.date.calendarDay() == today }.count
        let logsSubtitle = todayLogCount > 0
            ? String(format: AppLocalization.string("project.fieldWorkflow.logsTodayFormat"), Int64(todayLogCount), Int64(projectLogs.count))
            : String(format: AppLocalization.string("project.fieldWorkflow.logsEmptyTodayFormat"), Int64(projectLogs.count))

        let calendar = Calendar.current
        let records = store.projectFinancialRecords.filter { $0.projectId == project.id }
        let thisMonthCount = records.filter { record in
            guard let date = record.date.date(in: calendar.timeZone) else { return false }
            return calendar.isDate(date, equalTo: Date(), toGranularity: .month)
        }.count
        let monthSubtitle = String(format: AppLocalization.string("project.fieldWorkflow.monthRecordsFormat"), Int64(thisMonthCount))

        let unpaid = ProjectFinancialMetrics.unpaidAmount(project: project, records: records)
        let statementSubtitle: String
        if !unpaid.isValid {
            statementSubtitle = AppLocalization.string("business_scope_receipts_review")
        } else if unpaid > 0 {
            let moneyText = AppPrivacyMask.money(ReportBuilder.money(unpaid), masked: privacyMaskAmountsEnabled)
            statementSubtitle = String(format: AppLocalization.string("未收 %@"), moneyText)
        } else {
            statementSubtitle = AppLocalization.string("project.fieldWorkflow.settled")
        }

        let materialCount = store.materialItems.filter { $0.projectId == project.id }.count
        let materialsSubtitle = String(format: AppLocalization.string("project.fieldWorkflow.materialsCountFormat"), Int64(materialCount))

        let changeOrderCount = project.changeOrders.count
        let changeOrdersSubtitle = changeOrderCount > 0
            ? String(format: AppLocalization.string("project.fieldWorkflow.changeOrdersFormat"), Int64(changeOrderCount))
            : AppLocalization.string("project.fieldWorkflow.changeOrdersEmpty")

        let acceptancePhotos = projectLogs.flatMap(\.photos).filter { $0.tag == .hiddenWork || $0.tag == .completionAcceptance }.count
        let photoSummary = String(format: AppLocalization.string("project.fieldWorkflow.acceptancePhotosFormat"), Int64(acceptancePhotos))
        let acceptanceSubtitle = project.acceptanceRecords.isEmpty
            ? photoSummary
            : "\(String(format: AppLocalization.string("acceptance.records.countFormat"), Int64(project.acceptanceRecords.count))) · \(photoSummary)"

        return WorkflowStats(
            logsSubtitle: logsSubtitle,
            monthSubtitle: monthSubtitle,
            statementSubtitle: statementSubtitle,
            materialsSubtitle: materialsSubtitle,
            changeOrdersSubtitle: changeOrdersSubtitle,
            acceptanceSubtitle: acceptanceSubtitle
        )
    }
}

private struct ProjectMonthView: View {
    let projectID: UUID
    @Environment(DataStore.self) private var store
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var masked = false
    @State private var month = Date()
    @State private var preview = ProjectReportPreview()

    var body: some View {
        List {
            if let project = store.projects.first(where: { $0.id == projectID }) {
                let report = ProjectLedgerMonth(projectID: project.id, month: month, records: store.projectFinancialRecords)
                DatePicker(AppLocalization.string("month.date"), selection: $month, displayedComponents: .date)
                let lines = ReportBuilder.monthlyLedgerLines(report, projectName: project.name, masked: masked)
                Text(lines.joined(separator: "\n"))
                    .lineSpacing(8)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                Section {
                    Button {
                        let name = project.name
                        preview.prepare(name: "Monthly-ledger") {
                            ReportBuilder.monthlyLedgerPDF(report, projectName: name)
                        }
                    } label: {
                        Label(AppLocalization.string("month.preview"), systemImage: "doc.text.magnifyingglass")
                    }
                    .disabled(report.totals == nil)
                } footer: {
                    Text(AppLocalization.string("month.warning"))
                }
            } else {
                Text(AppLocalization.string("项目不存在"))
            }
        }
        .navigationTitle(AppLocalization.string("month.title"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(ProjectReportPreviewModifier(preview: preview))
    }
}
