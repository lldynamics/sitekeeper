import SwiftUI
import PDFKit

/// A self-contained preview. No DataStore, file URL export, preferences, or project selection.
struct OnboardingProject: Identifiable {
    let project: Project
    let report: ProjectFieldReport
    let statement: ProjectCustomerStatement
    let records: [ProjectFinancialRecord]

    func statementWithPayment() -> ProjectCustomerStatement {
        let payment = ProjectFinancialRecord(
            projectId: project.id, date: .day(statement.period.end), direction: .income,
            category: .collection, amount: 10000
        )
        return ProjectCustomerStatement(project: project, period: statement.period, records: records + [payment])
    }
    let missingReceipts: [ProjectFinancialRecord]
    var id: UUID { project.id }

    init(now: Date = Date()) {
        let today = BusinessDateValue.day(CalendarDay(date: now))
        let prior = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
        let yesterday = BusinessDateValue.day(CalendarDay(date: prior))
        let period = ProjectReportPeriod(start: now, end: now)
        let project = Project(
            name: AppLocalization.string("示例 · 青禾办公区改造"), location: "", status: .active,
            contractAmount: NumericInputSupport.money("120000")
        )
        let log = DailyLog(
            date: today, weather: "", content: AppLocalization.string("完成会议室隔墙放线，安装办公区照明线管。"),
            workers: NumericInputSupport.quantity("6"), tomorrowPlan: AppLocalization.string("复核灯位，完成会议室穿线。"),
            projectId: project.id
        )
        let todo = SiteTodo(
            title: AppLocalization.string("复核会议室灯位与图纸是否一致"), dueDate: yesterday, projectId: project.id
        )
        let task = ProgressTask(
            projectId: project.id, title: AppLocalization.string("照明布线"), startDate: yesterday,
            dueDate: today, completion: 0.75, note: ""
        )
        let records = [
            ProjectFinancialRecord(projectId: project.id, date: yesterday, direction: .income, category: .collection,
                                   amount: NumericInputSupport.money("72000")),
            ProjectFinancialRecord(projectId: project.id, date: today, direction: .expense, category: .material,
                                   amount: NumericInputSupport.money("1680"))
        ]
        self.project = project
        self.records = records
        report = ProjectFieldReport(project: project, period: period, logs: [log], todos: [todo], tasks: [task])
        statement = ProjectCustomerStatement(project: project, period: period, records: records)
        missingReceipts = ProjectFinancialMetrics.missingReceiptRecords(records, documents: [])
    }

    func quotePDF() -> Data {
        let lines = [
            QuoteItem(name: AppLocalization.string("电缆"), unitPrice: 14, quantity: 120, unit: "m",
                      notes: "", taxRate: 0, discountRate: 0, projectId: project.id),
            QuoteItem(name: AppLocalization.string("sample.install"), unitPrice: 160, quantity: 6,
                      unit: AppLocalization.string("项"), notes: "", taxRate: 0, discountRate: 0, projectId: project.id)
        ]
        let meta = QuotationDocumentMeta(
            companyName: AppLocalization.string("sample.team"), companyPhone: "—", companyAddress: "—",
            customerName: AppLocalization.string("sample.customer"), projectAddress: "—",
            validUntil: "—", signerName: AppLocalization.string("项目负责人")
        )
        return ReportBuilder.makeQuotationPDF(title: AppLocalization.string("报价单"), items: lines,
                                              projects: [project], meta: meta, includeCredit: false)
    }

    func makePDF() -> Data {
        ReportBuilder.makeFieldReportPDF(report, title: AppLocalization.string("施工日报"))
    }
}

struct OnboardingProjectView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let sample: OnboardingProject
    let clear: () -> Void
    let createProject: () -> Void
    @State private var addedPayment = false

    private var currentStatement: ProjectCustomerStatement {
        addedPayment ? sample.statementWithPayment() : sample.statement
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                projectList
                if !typeSize.isAccessibilitySize {
                    createButton
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                }
            }
            .onAppear { AppCADShaderLibrary.prewarmAsync() }
            .navigationTitle(AppLocalization.string("示例工程"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("清除示例"), action: clear)
                        .accessibilityIdentifier("onboarding-sample-clear")
                }
            }
        }
    }

    private var projectList: some View {
        List {
            Section {
                Text(sample.project.name).font(.title3.bold())
                ForEach(sample.report.currentProgress) { task in
                    ProgressView(value: task.clampedCompletion) {
                        Text(task.title)
                    } currentValueLabel: {
                        Text(task.clampedCompletion, format: .percent)
                    }
                }
            } footer: {
                Text(AppLocalization.string("仅供体验，退出即清除。不会写入项目、统计或备份。"))
            }
            Section(AppLocalization.string("经营看板")) {
                let statement = currentStatement
                amount(AppLocalization.string("合同金额"), sample.statement.contractAmount)
                amount(AppLocalization.string("累计已收"), statement.currentCumulativePaid)
                amount(AppLocalization.string("合同未收"), statement.currentOutstanding)
                Button {
                    addedPayment.toggle()
                } label: {
                    Label(addedPayment ? AppLocalization.string("sample.undo") : AppLocalization.string("sample.collect"),
                          systemImage: addedPayment ? "arrow.uturn.backward" : "plus.circle")
                }
                .accessibilityIdentifier("sample-payment")
                NavigationLink {
                    SampleReportPreview(data: ReportBuilder.makeCustomerStatementPDF(statement))
                        .navigationTitle(AppLocalization.string("客户精简对账单"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(AppLocalization.string("预览客户对账 PDF"), systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("sample-statement")
            }
            Section {
                NavigationLink {
                    SampleReportPreview(data: sample.makePDF())
                        .navigationTitle(AppLocalization.string("施工日报"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(AppLocalization.string("预览施工日报 PDF"), systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("sample-report")
                NavigationLink {
                    OnboardingPlanView()
                        .navigationTitle(AppLocalization.string("照明平面图"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(AppLocalization.string("查看 CAD 照明平面图"), systemImage: "square.3.layers.3d")
                }
                .accessibilityIdentifier("sample-drawing")
                NavigationLink {
                    SampleReportPreview(data: sample.quotePDF())
                        .navigationTitle(AppLocalization.string("报价单"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(AppLocalization.string("sample.quote"), systemImage: "doc.text")
                }
                .accessibilityIdentifier("sample-quote")
            }
            Section(AppLocalization.string("现场预警")) {
                ForEach(sample.report.currentOpenTodos.filter(\.isOverdue)) { todo in
                    DisclosureGroup {
                        Text(todo.title)
                    } label: {
                        Label(AppLocalization.string("逾期待办"), systemImage: "clock.badge.exclamationmark")
                            .foregroundStyle(.appRisk)
                    }
                    .accessibilityIdentifier("sample-overdue")
                }
                ForEach(sample.missingReceipts) { record in
                    DisclosureGroup {
                        amount(AppLocalization.string("材料支出"), record.amount)
                        Text(AppLocalization.string("记账时扫描一次，即可同时识别并归档票据。"))
                            .font(.callout)
                    } label: {
                        Label(AppLocalization.string("缺少票据"), systemImage: "doc.badge.ellipsis")
                            .foregroundStyle(.appRisk)
                    }
                    .accessibilityIdentifier("sample-receipt")
                }
            }
            if typeSize.isAccessibilitySize {
                Section { createButton }
            }
        }
        .accessibilityIdentifier("sample-project-list")
    }

    private var createButton: some View {
        Button(action: createProject) {
            Label(AppLocalization.string("创建我的第一个工程"), systemImage: "plus.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .controlSize(.large)
        .accessibilityIdentifier("sample-create-project")
    }

    private func amount(_ title: String, _ value: MoneyValue) -> some View {
        LabeledContent(title) {
            if value.isValid && !value.isEmpty {
                let mode = ExportCurrencyDisplayMode.preferred
                if mode == .numberOnly {
                    Text(value.decimal, format: .number.precision(.fractionLength(2)).grouping(.automatic))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.primary)
                } else {
                    Text(value.decimal, format: .currency(code: mode.currencyCode).precision(.fractionLength(2)).grouping(.automatic))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.primary)
                }
            } else {
                Text(ReportBuilder.fieldReportMoney(value))
            }
        }
    }
}

private struct SampleReportPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
