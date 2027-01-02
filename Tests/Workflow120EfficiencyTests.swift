import Foundation
import PDFKit
import Testing
@testable import sitekeeper

struct Workflow120EfficiencyTests {
    // MARK: - 1. Project Blueprint Cloning

    @Test func cloningKeepsHistoricalQuoteVersionsSeparate() {
        let source = Project(name: "Phases", location: "")
        let quotes = ["V1", "V2", "V2"].map { version in
            QuoteItem(name: version, unitPrice: 2, quantity: 1, unit: "m", notes: "", taxRate: .zero,
                      discountRate: .zero, versionName: version, status: .confirmed, projectId: source.id)
        }
        let plan = ProjectBlueprintCloningService.buildPlan(
            sourceProject: source, newProjectID: UUID(), newStartDate: Date(), options: .init(),
            allProgressTasks: [], allQuoteItems: quotes, allMaterialItems: [], allContacts: []
        )
        #expect(plan.quoteItems.map(\.versionName) == ["V1", "V2", "V2"])
        #expect(plan.quoteItems.allSatisfy { $0.status == .draft })
    }

    @Test @MainActor func projectCloneShiftsDatesResetsStatusesAndExcludesFinances() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sitekeeper-clone-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = DataStore(storageDirectory: tempDir)
        await store.awaitInitialLoad()
        let source = try seedCloneSourceProject(in: store)

        let newStart = try #require(CalendarDay(year: 2026, month: 5, day: 1)?.date(in: .current))
        let newProject = Project(name: "二期新工地", location: "杭州")
        let options = ProjectCloneOptions(
            copyProgressTasks: true, copyQuoteItems: true,
            copyMaterialItems: true, copyDocumentRequirements: true, copyContacts: true
        )
        let plan = ProjectBlueprintCloningService.buildPlan(
            sourceProject: source, newProjectID: newProject.id, newStartDate: newStart,
            options: options, allProgressTasks: store.progressTasks, allQuoteItems: store.quoteItems,
            allMaterialItems: store.materialItems, allContacts: store.projectContacts
        )
        try ProjectBlueprintCloningService.apply(plan, newProject: newProject, to: store)

        let clonedTask = try #require(store.progressTasks.first { $0.projectId == newProject.id })
        #expect(clonedTask.completion == 0)
        #expect(clonedTask.startDate.storageText == "2026-05-05")
        #expect(clonedTask.dueDate.storageText == "2026-05-15")

        let clonedQuote = try #require(store.quoteItems.first { $0.projectId == newProject.id })
        #expect(clonedQuote.status == .draft && clonedQuote.versionName == "V1")
        #expect(clonedQuote.customerConfirmedDate.isEmpty && clonedQuote.contractAmount.isEmpty)
        #expect(clonedQuote.sectionName == "水电工程")

        let clonedMat = try #require(store.materialItems.first { $0.projectId == newProject.id })
        #expect(clonedMat.purchaseStatus == .notPurchased && clonedMat.arrivalDate.isEmpty)

        let clonedContact = try #require(store.projectContacts.first { $0.projectId == newProject.id })
        #expect(clonedContact.relatedProjectIds.isEmpty)
        #expect(ProjectBlueprintCloningService.suggestedDurationDays(for: source) == 45)
    }

    @MainActor
    private func seedCloneSourceProject(in store: DataStore) throws -> Project {
        let srcStart = try #require(CalendarDay(year: 2026, month: 3, day: 1))
        let srcEnd = try #require(CalendarDay(year: 2026, month: 4, day: 15))
        let source = Project(
            name: "示范精装工程", location: "上海市浦东新区",
            startDate: .day(srcStart), expectedEndDate: .day(srcEnd),
            requiredDocumentCategories: [.constructionTechnical, .completionAcceptance]
        )
        try store.createProject(source)
        store.appendProgressTask(ProgressTask(
            projectId: source.id, title: "水电开槽布管",
            startDate: .day(try #require(CalendarDay(year: 2026, month: 3, day: 5))),
            dueDate: .day(try #require(CalendarDay(year: 2026, month: 3, day: 15))),
            completion: 0.85, note: "含暗盒"
        ))
        store.appendQuoteItem(QuoteItem(
            name: "强电改造", unitPrice: NumericInputSupport.money("85"),
            quantity: NumericInputSupport.quantity("120"), unit: "米",
            notes: "国标线", taxRate: .zero, discountRate: .zero,
            versionName: "V3", status: .confirmed, customerConfirmedDate: .day(srcStart),
            contractAmount: NumericInputSupport.money("10200"),
            projectId: source.id, sectionName: "水电工程"
        ))
        store.appendMaterialItem(MaterialItem(
            name: "PPR给水管", quantity: NumericInputSupport.quantity("40"), unit: "根",
            unitPrice: NumericInputSupport.money("18"),
            purchaseStatus: .used, arrivalDate: .day(srcStart), projectId: source.id
        ))
        store.appendProjectContact(ProjectContact(
            projectId: source.id, relatedProjectIds: [UUID()], name: "李工长", role: .team
        ))
        return source
    }

    // MARK: - 2. Material Price Comparison

    @Test func materialPriceComparisonRanksSuppliersAndComputesSpread() throws {
        let project = Project(name: "滨江商业", location: "上海")
        let d1 = try #require(CalendarDay(year: 2026, month: 4, day: 1))
        let d2 = try #require(CalendarDay(year: 2026, month: 4, day: 10))
        let entries = [
            MaterialPriceEntry(name: "海螺水泥", unit: "袋", referencePrice: NumericInputSupport.money("25"), supplier: "宏达建材", updatedAt: .day(d1)),
            MaterialPriceEntry(name: "海螺水泥", unit: "袋", referencePrice: NumericInputSupport.money("30"), supplier: "兴盛批发", updatedAt: .day(d2)),
            MaterialPriceEntry(name: "单源胶水", unit: "桶", referencePrice: NumericInputSupport.money("40"), supplier: "兴盛批发", updatedAt: .day(d2))
        ]
        let purchases = [
            MaterialItem(
                name: "海螺水泥", quantity: NumericInputSupport.quantity("100"), unit: "袋",
                unitPrice: NumericInputSupport.money("24"), supplier: "金盾建材",
                arrivalDate: .day(d2), projectId: project.id
            )
        ]

        let allGroups = MaterialPriceComparisonService.buildGroups(
            priceEntries: entries, projectMaterials: purchases, projects: [project]
        )
        #expect(allGroups.count == 2)
        let cement = try #require(allGroups.first { $0.name == "海螺水泥" })
        #expect(cement.supplierCount == 3)
        #expect(cement.minPrice == NumericInputSupport.money("24"))
        #expect(cement.maxPrice == NumericInputSupport.money("30"))
        #expect(cement.spreadPercent == Decimal(25))
        #expect(cement.lowestSupplier?.supplierName == "金盾建材")
        #expect(cement.lowestSupplier?.savingsVsHighest == NumericInputSupport.money("6"))

        let multiOnly = MaterialPriceComparisonService.buildGroups(
            priceEntries: entries, projectMaterials: purchases, projects: [project], onlyMultiSupplier: true
        )
        #expect(multiOnly.map(\.name) == ["海螺水泥"])
    }

    // MARK: - 3. QuickNote Offline Smart Parser

    @Test func quickNoteSmartParserExtractsProjectFinanceTodoAndMaterials() throws {
        let project = Project(name: "锦绣花园精装", location: "上海")
        let contact = ProjectContact(projectId: project.id, name: "老李", role: .team)
        let refDate = try #require(CalendarDay(year: 2026, month: 6, day: 10)?.date(in: .current))

        let note = "锦绣花园精装今天付给老李水电工资3500元，3号楼卫生间渗水明天前整改，进场水泥50袋单价24元"
        let parsed = QuickNoteSmartParser.parse(
            note, referenceDate: refDate, projects: [project], contacts: [contact]
        )
        #expect(parsed.suggestedProjectID == project.id)

        let finance = try #require(parsed.financial)
        #expect(finance.direction == .expense)
        #expect(finance.category == .labor)
        #expect(finance.amountText == "3500")
        #expect(finance.counterparty == "老李")

        let todo = try #require(parsed.todo)
        #expect(todo.priority == .high)
        #expect(todo.issueType == .quality)
        #expect(Formatters.date.string(from: todo.dueDate) == "2026-06-11")

        #expect(parsed.materials.count == 1)
        #expect(parsed.materials[0].name == "水泥")
        #expect(parsed.materials[0].quantityText == "50")
        #expect(parsed.materials[0].unit == "袋")
        #expect(parsed.materials[0].unitPriceText == "24")
        #expect(parsed.materials[0].purchaseStatus == .arrived)

        let incomeParsed = QuickNoteSmartParser.parse("收到甲方进度款2.5万元", referenceDate: refDate)
        let income = try #require(incomeParsed.financial)
        #expect(income.direction == .income)
        #expect(income.category == .collection)
        #expect(income.amountText == "25000")
    }

    // MARK: - 4. Progress Weekly PDF & Milestone Payment Linkage

    @Test func completedTaskNeverSubstitutesAnotherPaymentForAnExplicitLink() {
        let linked = ProjectPaymentInstallment(title: "水电验收款", dueDate: .today(), amount: 100)
        let other = ProjectPaymentInstallment(title: "竣工验收款", dueDate: .today(), amount: 200)
        let plan = ProjectPaymentPlan(title: "水电", direction: .income, counterparty: "业主", installments: [linked])
        let finalPlan = ProjectPaymentPlan(title: "尾款", direction: .income, counterparty: "业主", installments: [other])
        var project = Project(name: "住宅", location: "", paymentPlans: [plan, finalPlan])
        var task = ProgressTask(projectId: project.id, title: "水电验收", startDate: .today(), dueDate: .today(),
                                completion: 1, note: "", linkedPaymentInstallmentID: linked.id)
        let payment = ProjectFinancialRecord(
            projectId: project.id, direction: .income, category: .collection, amount: 100,
            paymentAllocation: ProjectPaymentAllocation(planID: plan.id, installmentID: linked.id)
        )
        func prompt(_ records: [ProjectFinancialRecord]) -> ProgressMilestonePaymentMatch? {
            ProgressMilestonePaymentService.triggeredCollectionPrompt(
                for: task, previousCompletion: 0.8, project: project, records: records
            )
        }

        #expect(prompt([])?.id == linked.id)
        #expect(prompt([payment]) == nil)
        project.paymentPlans[0].isArchived = true
        #expect(prompt([]) == nil)
        project.paymentPlans.removeFirst()
        #expect(prompt([]) == nil)
        task.linkedPaymentInstallmentID = nil
        #expect(prompt([])?.id == other.id)
    }

    @Test func milestonePaymentTriggersOnCompletionAndWeeklyPDFRendersReport() throws {
        let day = try #require(CalendarDay(year: 2026, month: 6, day: 15))
        let inst1 = ProjectPaymentInstallment(
            title: "水电验收款", dueDate: .day(day), amount: NumericInputSupport.money("30000")
        )
        let inst2 = ProjectPaymentInstallment(
            title: "竣工尾款", dueDate: .day(day), amount: NumericInputSupport.money("20000")
        )
        let plan = ProjectPaymentPlan(
            title: "工程总包收款计划", direction: .income, counterparty: "王业主", installments: [inst1, inst2]
        )
        let project = Project(
            name: "翠湖雅苑", location: "苏州工业园区", managerName: "周工", paymentPlans: [plan]
        )

        let explicitTask = ProgressTask(
            projectId: project.id, title: "隐蔽工程完工",
            startDate: .day(day), dueDate: .day(day), completion: 1.0,
            note: "打压试验合格", linkedPaymentInstallmentID: inst1.id
        )
        let explicitMatch = try #require(ProgressMilestonePaymentService.triggeredCollectionPrompt(
            for: explicitTask, previousCompletion: 0.8, project: project, records: []
        ))
        #expect(explicitMatch.installment.id == inst1.id)
        #expect(explicitMatch.remainingAmount == NumericInputSupport.money("30000"))

        // Already completed previously -> should not re-trigger
        #expect(ProgressMilestonePaymentService.triggeredCollectionPrompt(
            for: explicitTask, previousCompletion: 1.0, project: project, records: []
        ) == nil)

        // Keyword fallback when no explicit installment linked
        let keywordTask = ProgressTask(
            projectId: project.id, title: "竣工清理与验收",
            startDate: .day(day), dueDate: .day(day), completion: 1.0, note: ""
        )
        let keywordMatch = try #require(ProgressMilestonePaymentService.triggeredCollectionPrompt(
            for: keywordTask, previousCompletion: 0.9, project: project, records: []
        ))
        #expect(keywordMatch.installment.id == inst2.id)

        // Verify Weekly Progress PDF renders core sections
        let log = DailyLog(
            date: .day(day), weather: "晴", content: "完成二层强弱电穿线及绝缘检测",
            workers: NumericInputSupport.quantity("4"), projectId: project.id
        )
        let todo = SiteTodo(title: "主卧开关箱补装盖板", owner: "老李", dueDate: .day(day), priority: .high, projectId: project.id)
        let pdfData = ReportBuilder.makeProgressWeeklyReportPDF(
            project: project, tasks: [explicitTask, keywordTask], logs: [log], todos: [todo], asOf: day
        )
        let pdfDoc = try #require(PDFDocument(data: pdfData))
        let text = (0..<pdfDoc.pageCount).compactMap { pdfDoc.page(at: $0)?.string }.joined()
        #expect(text.contains("翠湖雅苑"))
        #expect(text.contains("隐蔽工程完工"))
        #expect(text.contains("水电验收款"))
        #expect(text.contains("完成二层强弱电穿线"))
        #expect(text.contains("主卧开关箱补装盖板"))
    }
}
