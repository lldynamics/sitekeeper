import Foundation

@MainActor
enum DashboardSummaryBuilder {
    /// Pure cold-path entry point, also used by performance and compatibility tests.
    static func build(_ input: DashboardSummaryInput, reuse: DashboardSummaryReuse? = nil) -> DashboardSummaryModel {
        let context = input.dayContext
        let source = reuse?.source
        let logs = reuse?.logs == true ? source : nil
        let work = reuse?.work == true ? source : nil
        let warehouse = reuse?.warehouse == true ? source : nil
        let records = reuse?.records == true ? source : nil
        let business = reuse?.business == true ? source?.business : nil
        let projects = source?.activeProjects ?? input.projects.filter { $0.status.isActiveOrPaused }
        let projectIDs = source?.activeProjectIDs ?? Set(projects.map(\.id))
        let names = source?.projectNameByID ?? Dictionary(input.projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let (todayLogs, missingLogs) = logs.map { ($0.todayLogs, $0.projectsWithoutTodayLogCount) }
            ?? todayLogSummary(input, projectIDs: projectIDs)
        let openTodos = work?.openTodos ?? input.siteTodos.filter {
            !$0.isDone && ($0.projectId.map(projectIDs.contains) ?? true)
        }
        let financialRecords = records?.activeFinancialRecords ?? input.financialRecords.filter { projectIDs.contains($0.projectId) }
        let warehouseMovements = warehouse?.warehouseMovements ?? input.warehouseMovements.filter { projectIDs.contains($0.projectId) }
        let stock = warehouse?.warehouseStockLines ?? stockLines(input, projects: projects)
        let overdueTasks = work?.overdueTasks ?? input.progressTasks.filter {
            projectIDs.contains($0.projectId) && $0.clampedCompletion < 1 && context.isOverdue(date: $0.dueDate)
        }
        let overdueTodos = work?.overdueTodos ?? openTodos.filter { context.isOverdue(date: $0.dueDate) }
        let todayTodos = work?.todayTodos ?? openTodos.filter { $0.dueDate.calendarDay(in: context.calendar.timeZone) == context.day }
        let (priorities, counts) = work.map { ($0.prioritiesByProject, $0.todayTodoCountsByProject) }
            ?? todoPriorities(overdueTodos: overdueTodos, todayTodos: todayTodos)
        return DashboardSummaryModel(
            activeProjects: projects,
            activeProjectIDs: projectIDs,
            projectNameByID: names,
            todayLogs: todayLogs,
            openTodos: openTodos,
            todayTodos: todayTodos,
            todayTodoCountsByProject: counts,
            prioritiesByProject: priorities,
            overdueTasks: overdueTasks,
            overdueTodos: overdueTodos,
            overdueItems: work?.overdueItems ?? DashboardOverdueItem.sorted(todos: overdueTodos, tasks: overdueTasks, timeZone: context.calendar.timeZone),
            activeFinancialRecords: financialRecords,
            business: business ?? businessSummary(input, projects: projects, projectNames: names),
            warehouseMovements: warehouseMovements,
            warehouseStockLines: stock,
            warehouseTodayMovementCount: warehouse?.warehouseTodayMovementCount ?? todayMovementCount(warehouseMovements, context: context),
            warehouseNegativeCount: warehouse?.warehouseNegativeCount ?? stock.lazy.filter { $0.quantity.isNegative }.count,
            recentWarehouseMovements: warehouse?.recentWarehouseMovements ?? recentMovements(warehouseMovements),
            projectsWithoutTodayLogCount: missingLogs,
            unattachedReceiptCount: records?.unattachedReceiptCount ?? ProjectFinancialMetrics.missingReceiptRecords(financialRecords, documents: input.documents).count,
            unsettledFinancialCount: records?.unsettledFinancialCount ?? financialRecords.lazy.filter(\.isUnsettledFinancial).count,
            materialPriceSpikeCount: projects.reduce(0) { $0 + (input.materialPriceSpikeCountByProjectID[$1.id] ?? 0) }
        )
    }

    private static func todayLogSummary(_ input: DashboardSummaryInput, projectIDs: Set<UUID>) -> ([DailyLog], Int) {
        let context = input.dayContext
        let today = input.dailyLogs.filter {
            $0.date.calendarDay(in: context.calendar.timeZone) == context.day
                && ($0.projectId.map(projectIDs.contains) ?? true)
        }
        let loggedProjects = Set(today.lazy.compactMap(\.projectId))
        return (today, projectIDs.count - loggedProjects.count)
    }

    private static func todayMovementCount(_ movements: [ProjectWarehouseMovement], context: ProjectDayContext) -> Int {
        movements.lazy.filter { $0.date.calendarDay(in: context.calendar.timeZone) == context.day }.count
    }

    /// Only three movements are shown. Insert after equal dates to retain the store's order.
    static func recentMovements(_ movements: [ProjectWarehouseMovement]) -> [ProjectWarehouseMovement] {
        var latest: [Int] = []
        for index in movements.indices {
            let date = movements[index].createdAt
            if latest.count == 3, let last = latest.last, date <= movements[last].createdAt { continue }
            let position = latest.firstIndex { date > movements[$0].createdAt } ?? latest.count
            latest.insert(index, at: position)
            if latest.count > 3 { latest.removeLast() }
        }
        return latest.map { movements[$0] }
    }

    private static func todoPriorities(overdueTodos: [SiteTodo], todayTodos: [SiteTodo])
        -> ([UUID: DashboardPriorityTodos], [UUID: Int]) {
        var priorities: [UUID: DashboardPriorityTodos] = [:]
        for todo in overdueTodos {
            if let id = todo.projectId { priorities[id, default: DashboardPriorityTodos()].append(todo) }
        }
        var counts: [UUID: Int] = [:]
        for todo in todayTodos {
            guard let id = todo.projectId else { continue }
            counts[id, default: 0] += 1
            priorities[id, default: DashboardPriorityTodos()].append(todo)
        }
        return (priorities, counts)
    }

    private static func stockLines(_ input: DashboardSummaryInput, projects: [Project]) -> [WarehouseStockLine] {
        projects.flatMap {
            WarehouseStockCalculator.stockLines(
                for: $0.id,
                movements: input.warehouseMovementsByProjectID[$0.id] ?? []
            )
        }
    }
}

extension DashboardSummaryBuilder {
    private static func businessSummary(
        _ input: DashboardSummaryInput,
        projects: [Project],
        projectNames: [UUID: String]
    ) -> DashboardBusinessSnapshot {
        var totals = BusinessTotals()
        for project in projects {
            totals.add(project, from: input)
        }
        return totals.snapshot(projectNames: projectNames)
    }

    @MainActor
    private struct BusinessTotals {
        var quoteTotal = MoneyValue.zero
        var contractAmount = MoneyValue.zero
        var paidAmount = MoneyValue.zero
        var materialCost = MoneyValue.zero
        var laborCost = MoneyValue.zero
        var receivableTotal = MoneyValue.zero
        var today = DashboardTodayMetrics()
        var todayByProject: [UUID: DashboardTodayMetrics] = [:]
        var records: [ProjectFinancialRecord] = []
        var pendingMaterialCount = 0
        var unpricedQuoteCount = 0
        var selectedQuote: MoneyValue? = .zero
        var hasQuotes = false
        var quoteReviewCount = 0
        var materialEstimate: MoneyValue? = .zero
        var laborEstimate: MoneyValue? = .zero
        var formalExpense: MoneyValue? = .zero
        var formalExpenseCount = 0
        var contractsAreComplete = true
        var paymentsAreComplete = true
        var duePlanAmount: MoneyValue? = .zero
        var futurePlanAmount: MoneyValue? = .zero
        var readyPlanCount = 0
        var plansNeedingReview = 0
        var projectsWithoutPlan = 0

        mutating func add(_ project: Project, from input: DashboardSummaryInput) {
            let quotes = input.quotesByProjectID[project.id] ?? []
            let materials = input.materialsByProjectID[project.id] ?? []
            let labor = input.laborByProjectID[project.id] ?? []
            let financial = input.financialRecordsByProjectID[project.id] ?? []
            records.append(contentsOf: financial)
            let collected = ProjectFinancialMetrics.strictCollectionAmount(financial) ?? MoneyValue(.nan)
            let paid = ProjectFinancialMetrics.effectivePaidAmount(recordedCollectionAmount: collected, manualPaidAmount: project.paidAmount)
            paymentsAreComplete = paymentsAreComplete && paid.isValid
            paidAmount += paid
            contractAmount += project.contractAmount
            quoteTotal += quotes.reduce(MoneyValue.zero) { $0 + ReportBuilder.quoteGrandTotal($1) }
            materialCost += ProjectDetailMetrics.currentMaterialCost(
                project: project,
                materialCostAuto: materials.reduce(MoneyValue.zero) { $0 + ReportBuilder.materialLineTotal($1) },
                hasMaterialDetails: !materials.isEmpty
            )
            laborCost += ProjectDetailMetrics.currentLaborCost(
                project: project,
                laborCostAuto: labor.reduce(MoneyValue.zero) { $0 + ReportBuilder.laborLineTotal($1) },
                hasLaborDetails: !labor.isEmpty
            )
            pendingMaterialCount += materials.filter { $0.quantity.isZero }.count
            unpricedQuoteCount += quotes.filter { !$0.unitPrice.isPositive }.count
            let receivable = ProjectFinancialMetrics.unpaidAmount(contractAmount: project.contractAmount, paidAmount: paid)
            receivableTotal += receivable
            let daily = DashboardSummaryBuilder.todayMetrics(
                project: project, labor: labor, financial: financial, context: input.dayContext,
                unpaid: paid.isValid && receivable.isValid ? receivable : nil
            )
            todayByProject[project.id] = daily
            DashboardSummaryBuilder.accumulate(daily.expense, into: &today.expense)
            today.laborCount += daily.laborCount
            today.laborReviewCount += daily.laborReviewCount

            addCostBasis(project, quotes: quotes, materials: materials, labor: labor, financial: financial)
            addSchedule(project, financial: financial, receivable: receivable, context: input.dayContext)
        }

        private mutating func addCostBasis(
            _ project: Project, quotes: [QuoteItem], materials: [MaterialItem], labor: [LaborRecord],
            financial: [ProjectFinancialRecord]
        ) {
            let quote = ProjectBusinessQuoteMetrics(project: project, quotes: quotes)
            if !quotes.isEmpty || project.businessQuoteVersion != nil {
                hasQuotes = true
                if quote.amount == nil { quoteReviewCount += 1 }
                DashboardSummaryBuilder.accumulate(quote.amount, into: &selectedQuote)
            }
            let costs = ProjectCostBasisMetrics.summary(project: project, materials: materials, labor: labor, records: financial)
            DashboardSummaryBuilder.accumulate(costs.material.amount, into: &materialEstimate)
            DashboardSummaryBuilder.accumulate(costs.labor.amount, into: &laborEstimate)
            DashboardSummaryBuilder.accumulate(costs.formalExpense, into: &formalExpense)
            formalExpenseCount += costs.formalExpenseCount
            contractsAreComplete = contractsAreComplete && project.contractAmount.isValid && !project.contractAmount.isNegative
        }

        private mutating func addSchedule(
            _ project: Project, financial: [ProjectFinancialRecord], receivable: MoneyValue,
            context: ProjectDayContext
        ) {
            let schedule = ProjectReceivableScheduleSummary(
                project: project, records: financial, today: context.day,
                timeZone: context.calendar.timeZone
            )
            switch schedule.state {
            case .ready:
                readyPlanCount += 1
                DashboardSummaryBuilder.accumulate(schedule.dueUnpaidAmount, into: &duePlanAmount)
                DashboardSummaryBuilder.accumulate(schedule.futureUnpaidAmount, into: &futurePlanAmount)
            case .needsReview:
                plansNeedingReview += 1
            case .noActiveIncomePlan:
                if !project.contractAmount.isValid || !receivable.isValid || receivable.isPositive {
                    projectsWithoutPlan += 1
                }
            }
        }

        mutating func snapshot(projectNames: [UUID: String]) -> DashboardBusinessSnapshot {
            let profit: MoneyValue?
            if contractsAreComplete, contractAmount.isValid,
               let materialEstimate, let laborEstimate {
                let value = contractAmount - materialEstimate - laborEstimate
                profit = value.isValid ? value : nil
            } else {
                profit = nil
            }
            today.contractUnpaid = contractsAreComplete && paymentsAreComplete && receivableTotal.isValid ? receivableTotal : nil
            let summary = ProjectBusinessSummary(
                quoteTotal: quoteTotal,
                contractAmount: contractAmount,
                paidAmount: paidAmount,
                receivableAmount: receivableTotal,
                recentCollection: ProjectFinancialMetrics.latestCollection(records: records) { projectNames[$0] },
                materialCost: materialCost,
                laborCostAmount: laborCost,
                pendingMaterialCount: pendingMaterialCount,
                unpricedQuoteCount: unpricedQuoteCount,
                scope: ProjectBusinessScope(
                    contractAmount: contractsAreComplete && contractAmount.isValid ? contractAmount : nil,
                    contractUnpaid: today.contractUnpaid,
                    selectedQuoteAmount: hasQuotes && quoteReviewCount == 0 ? selectedQuote : nil,
                    hasQuotes: hasQuotes,
                    quoteProjectsNeedingReview: quoteReviewCount,
                    materialEstimate: materialEstimate,
                    laborEstimate: laborEstimate,
                    formalExpense: formalExpense,
                    formalExpenseCount: formalExpenseCount,
                    estimatedProfit: profit,
                    duePlanAmount: plansNeedingReview == 0 ? duePlanAmount : nil,
                    futurePlanAmount: plansNeedingReview == 0 ? futurePlanAmount : nil,
                    readyPlanCount: readyPlanCount,
                    plansNeedingReview: plansNeedingReview,
                    projectsWithoutPlan: projectsWithoutPlan
                )
            )
            return DashboardBusinessSnapshot(summary: summary, today: today, todayByProject: todayByProject)
        }
    }

    private static func todayMetrics(
        project: Project, labor: [LaborRecord], financial: [ProjectFinancialRecord],
        context: ProjectDayContext, unpaid: MoneyValue?
    ) -> DashboardTodayMetrics {
        let zone = context.calendar.timeZone
        let entries = labor.filter { $0.date.calendarDay(in: zone) == context.day }
        let expenses = financial.filter {
            $0.countsInBusinessMetrics && $0.isExpenseDirection && $0.date.calendarDay(in: zone) == context.day
        }
        // Reuse the detail page's completeness rules. A labor estimate is never a payment.
        let costs = ProjectCostBasisMetrics.summary(project: project, materials: [], labor: entries, records: expenses)
        return DashboardTodayMetrics(
            contractUnpaid: project.contractAmount.isValid && !project.contractAmount.isNegative ? unpaid : nil,
            expense: costs.formalExpense,
            laborCount: entries.count,
            laborReviewCount: entries.isEmpty ? 0 : costs.labor.incompleteCount
        )
    }

    private static func accumulate(_ value: MoneyValue?, into total: inout MoneyValue?) {
        guard let current = total, let value else {
            total = nil
            return
        }
        let next = current + value
        total = next.isValid ? next : nil
    }
}
