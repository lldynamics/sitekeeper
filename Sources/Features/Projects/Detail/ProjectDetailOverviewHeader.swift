import SwiftUI

struct ProjectDetailOverviewHeader: View {
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    let snapshot: ProjectDetailSnapshot
    let statusBinding: Binding<ProjectStatus>
    let showsStatus: Bool
    let onOpenRecordsMetric: () -> Void
    let onAddLog: () -> Void
    let onOpenFinanceFilter: (ProjectFinanceJumpFilter) -> Void
    let onOpenMode: (ProjectDetailMode) -> Void
    let onOpenTodoFilter: () -> Void
    let onOpenDeliveryGuide: () -> Void

    var body: some View {
        let project = snapshot.project
        let deliveryHealth = ProjectDeliveryHealth(
            missingReceiptCount: snapshot.missingReceiptCount,
            drawingCount: snapshot.relatedDrawings.count,
            openTodoCount: snapshot.openTodoCount,
            backupState: ProjectDeliveryBackupState.current(),
            missingOriginalCount: snapshot.originals?.missing.count ?? 0,
            drawingWithoutCurrentCount: ReportBuilder.projectPackageDrawingGroupsWithoutCurrentVersion(snapshot.relatedDrawings).count
        )
        let documentArchiveChecklist = snapshot.checklist
        let paidAmountValue = snapshot.paidAmount
        let unpaidAmountValue = ProjectDetailMetrics.unpaidAmount(project: project, paidAmount: paidAmountValue)
        let costBasis = snapshot.costBasis
        let cockpitTracks = makeCockpitTracks(
            project: project,
            paidAmount: paidAmountValue,
            costBasis: costBasis
        )
        let risks = riskSignalCount(unpaidAmount: unpaidAmountValue, checklist: documentArchiveChecklist)
        let pending = pendingSignalCount(checklist: documentArchiveChecklist)
        return ProjectDetailHeaderSection(
            project: project,
            status: statusBinding,
            todayValue: snapshot.hasTodayLog ? AppLocalization.string("已写日志") : AppLocalization.string("未写日志"),
            todayColor: snapshot.hasTodayLog ? .appSuccess : .appWarning,
            riskValue: risks == 0 ? AppLocalization.string("正常")
                : String(format: AppLocalization.string("%lld 项"), Int64(risks)),
            riskColor: risks == 0 ? .appSuccess : .appRisk,
            pendingValue: pending == 0 ? AppLocalization.string("无待处理")
                : String(format: AppLocalization.string("%lld 项"), Int64(pending)),
            pendingColor: pending == 0 ? .appSuccess : .appWarning,
            deliveryValue: snapshot.originals == nil ? AppLocalization.string("正在检查原件…") : deliveryHealth.verdictTitle,
            deliveryColor: snapshot.originals == nil ? .secondary : (deliveryHealth.isDeliverable ? .appSuccess : .appRisk),
            cockpitTracks: cockpitTracks,
            showsStatus: showsStatus,
            onOpenToday: {
                if snapshot.hasTodayLog {
                    onOpenRecordsMetric()
                } else {
                    onAddLog()
                }
            },
            onOpenRisk: {
                openPrimaryRisk(
                    unpaidAmount: unpaidAmountValue,
                    checklist: documentArchiveChecklist
                )
            },
            onOpenPending: onOpenTodoFilter,
            onOpenDelivery: onOpenDeliveryGuide,
            onOpenFinance: { onOpenFinanceFilter(.none) },
            onOpenSchedule: onOpenRecordsMetric
        )
    }

    private func makeCockpitTracks(
        project: Project,
        paidAmount: MoneyValue,
        costBasis: ProjectCostBasisSummary
    ) -> [ProjectDetailCockpitTrack] {
        var tracks: [ProjectDetailCockpitTrack] = []

        if let schedule = scheduleTrack(project: project) {
            tracks.append(schedule)
        }

        guard project.contractAmount.isValid, project.contractAmount > 0 else { return tracks }

        if paidAmount.isValid, !paidAmount.isNegative {
            tracks.append(collectionTrack(project: project, paidAmount: paidAmount))
        }

        if let material = costBasis.material.amount, let labor = costBasis.labor.amount {
            let totalCost = material + labor
            if totalCost.isValid, !totalCost.isNegative {
                let ratioDecimal = totalCost / project.contractAmount
                let rawRatio = NSDecimalNumber(decimal: ratioDecimal).doubleValue
                let clamped = rawRatio.isFinite ? min(max(rawRatio, 0), 1) : 0
                let tint: Color = rawRatio > 1 ? .appRisk : (rawRatio >= 0.85 ? .appWarning : .appDoc)
                let percentText = privacyMaskAmountsEnabled
                    ? AppPrivacyMask.placeholder
                    : ratioDecimal.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "en_US_POSIX")))
                let costDisplay = AppPrivacyMask.money(
                    ProjectRowContent.formattedCompactUnpaidAmount(totalCost),
                    masked: privacyMaskAmountsEnabled
                )
                tracks.append(ProjectDetailCockpitTrack(
                    id: "cost",
                    title: AppLocalization.string("project.cockpit.costRatio"),
                    percentText: percentText,
                    summaryText: costDisplay,
                    progress: privacyMaskAmountsEnabled ? 0 : clamped,
                    tint: tint
                ))
            }
        }

        return tracks
    }

    private func scheduleTrack(project: Project) -> ProjectDetailCockpitTrack? {
        let calendar = Calendar.current
        guard let start = project.startDate.date(in: calendar.timeZone),
              let end = project.expectedEndDate.date(in: calendar.timeZone) else { return nil }
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        guard endDay >= startDay else { return nil }
        let today = calendar.startOfDay(for: Date())
        let totalDays = max(1, calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 1)
        let elapsedDays = max(0, calendar.dateComponents([.day], from: startDay, to: today).day ?? 0)
        let remainingDays = calendar.dateComponents([.day], from: today, to: endDay).day ?? 0
        let rawRatio = Double(elapsedDays) / Double(totalDays)
        let clamped = min(max(rawRatio, 0), 1)
        let percentInt = Int((clamped * 100).rounded())

        let summary: String
        let tint: Color
        if project.status == .completed || project.status == .settled || project.status == .archived {
            summary = project.status.displayName
            tint = .appSuccess
        } else if remainingDays < 0 {
            summary = String(format: AppLocalization.string("project.cockpit.scheduleOverdue"), Int64(-remainingDays))
            tint = .appRisk
        } else if remainingDays == 0 {
            summary = AppLocalization.string("project.cockpit.scheduleDueToday")
            tint = .appWarning
        } else {
            summary = String(format: AppLocalization.string("project.cockpit.scheduleRemaining"), Int64(remainingDays))
            tint = clamped >= 0.85 ? .appWarning : .appPrimaryAction
        }

        return ProjectDetailCockpitTrack(
            id: "schedule",
            title: AppLocalization.string("project.cockpit.scheduleProgress"),
            percentText: "\(percentInt)%",
            summaryText: summary,
            progress: clamped,
            tint: tint
        )
    }

    private func collectionTrack(project: Project, paidAmount: MoneyValue) -> ProjectDetailCockpitTrack {
        let ratioDecimal = paidAmount / project.contractAmount
        let rawRatio = NSDecimalNumber(decimal: ratioDecimal).doubleValue
        let clamped = rawRatio.isFinite ? min(max(rawRatio, 0), 1) : 0
        let percentText = privacyMaskAmountsEnabled
            ? AppPrivacyMask.placeholder
            : ratioDecimal.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "en_US_POSIX")))
        let paidDisplay = AppPrivacyMask.money(
            ProjectRowContent.formattedCompactUnpaidAmount(paidAmount),
            masked: privacyMaskAmountsEnabled
        )
        let contractDisplay = AppPrivacyMask.money(
            ProjectRowContent.formattedCompactUnpaidAmount(project.contractAmount),
            masked: privacyMaskAmountsEnabled
        )
        return ProjectDetailCockpitTrack(
            id: "collection",
            title: AppLocalization.string("project.cockpit.collectionProgress"),
            percentText: percentText,
            summaryText: "\(paidDisplay) / \(contractDisplay)",
            progress: privacyMaskAmountsEnabled ? 0 : clamped,
            tint: .appSuccess
        )
    }

    private func riskSignalCount(unpaidAmount: MoneyValue, checklist: DocumentArchiveChecklistSnapshot) -> Int {
        // Keep red risk badges strictly for overdue/blocking items; normal unpaid balances
        // or not-yet-written today's logs belong in pending/routine reminders.
        snapshot.overdueProgressCount
            + snapshot.overdueTodoCount
            + snapshot.missingReceiptCount
            + snapshot.unpricedQuoteCount
            + checklist.missingCount
            + checklist.returnedDocumentCount
            + checklist.legacyDocumentCount
            + (!unpaidAmount.isValid ? 1 : 0)
    }

    private func pendingSignalCount(checklist: DocumentArchiveChecklistSnapshot) -> Int {
        snapshot.openTodoCount
            + checklist.actionCount
            + checklist.returnedDocumentCount
            + checklist.legacyDocumentCount
            + (snapshot.hasTodayLog ? 0 : 1)
    }

    private func openPrimaryRisk(unpaidAmount: MoneyValue, checklist: DocumentArchiveChecklistSnapshot) {
        if snapshot.missingReceiptCount > 0 {
            onOpenFinanceFilter(.missingReceipt)
            return
        }
        if !unpaidAmount.isValid {
            onOpenFinanceFilter(.none)
            return
        }
        if snapshot.unpricedQuoteCount > 0 {
            onOpenMode(.finance)
            return
        }
        if checklist.missingCount > 0 || checklist.returnedDocumentCount > 0 || checklist.legacyDocumentCount > 0 {
            onOpenMode(.assets)
            return
        }
        if snapshot.overdueTodoCount > 0 {
            onOpenTodoFilter()
            return
        }
        if snapshot.overdueProgressCount > 0 { onOpenMode(.records) }
    }
}
