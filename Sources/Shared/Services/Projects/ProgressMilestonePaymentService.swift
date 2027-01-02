import Foundation

struct ProgressMilestonePaymentMatch: Identifiable, Equatable, Sendable {
    var id: UUID { installment.id }
    let projectID: UUID
    let planID: UUID
    let planTitle: String
    let direction: ProjectFinancialDirection
    let counterparty: String
    let installment: ProjectPaymentInstallment
    let remainingAmount: MoneyValue
}

enum ProgressMilestonePaymentService {
    private static let specificStageKeywords = [
        "开工", "预付", "定金", "拆除", "水电", "隐蔽",
        "泥瓦", "瓦工", "防水", "木工", "木作", "油漆",
        "中期", "主体", "封顶", "竣工", "尾款", "质保"
    ]
    private static let genericKeywords = ["验收"]

    static func availableInstallments(
        project: Project,
        records: [ProjectFinancialRecord]
    ) -> [ProgressMilestonePaymentMatch] {
        let summaries = ProjectPaymentMetrics.summaries(project: project, records: records)
        var results: [ProgressMilestonePaymentMatch] = []
        for summary in summaries where !summary.plan.isArchived {
            for item in summary.installments where item.isValid && item.remaining.isPositive {
                results.append(ProgressMilestonePaymentMatch(
                    projectID: project.id,
                    planID: summary.plan.id,
                    planTitle: summary.plan.title,
                    direction: summary.plan.direction,
                    counterparty: summary.plan.counterparty,
                    installment: item.installment,
                    remainingAmount: item.remaining
                ))
            }
        }
        return results
    }

    static func installmentTitle(
        for installmentID: UUID?,
        in project: Project?
    ) -> String? {
        guard let installmentID, let project else { return nil }
        for plan in project.paymentPlans where !plan.isArchived {
            if let found = plan.installments.first(where: { $0.id == installmentID }) {
                return found.title
            }
        }
        return nil
    }

    static func triggeredCollectionPrompt(
        for task: ProgressTask,
        previousCompletion: Double,
        project: Project,
        records: [ProjectFinancialRecord]
    ) -> ProgressMilestonePaymentMatch? {
        guard previousCompletion < 1, task.clampedCompletion >= 1 else { return nil }
        let unpaid = availableInstallments(project: project, records: records)
        guard !unpaid.isEmpty else { return nil }

        if let explicitID = task.linkedPaymentInstallmentID {
            // A settled, archived or removed link must not redirect the prompt to another installment.
            return unpaid.first { $0.installment.id == explicitID }
        }

        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let receivableUnpaid = unpaid.filter { $0.direction == .income }
        var bestMatch: (match: ProgressMilestonePaymentMatch, score: Int)?
        for candidate in receivableUnpaid {
            let score = matchScore(taskTitle: title, installmentTitle: candidate.installment.title)
            guard score > 0 else { continue }
            if bestMatch == nil || score > bestMatch!.score {
                bestMatch = (candidate, score)
            }
        }
        return bestMatch?.match
    }

    private static func matchScore(taskTitle: String, installmentTitle: String) -> Int {
        let lowerTask = taskTitle.lowercased()
        let lowerInst = installmentTitle.lowercased()
        var score = 0
        if min(lowerTask.count, lowerInst.count) >= 2,
           lowerTask.contains(lowerInst) || lowerInst.contains(lowerTask) {
            score += 10
        }
        for keyword in specificStageKeywords where lowerTask.contains(keyword) && lowerInst.contains(keyword) {
            score += 4
        }
        for keyword in genericKeywords where lowerTask.contains(keyword) && lowerInst.contains(keyword) {
            score += 1
        }
        return score
    }
}
