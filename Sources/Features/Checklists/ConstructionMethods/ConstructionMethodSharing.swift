import SwiftUI

let constructionMethodDeleteUndoHint = AppLocalization.string("删除后可在提示中撤销，附件会延迟清理。")

func constructionMethodShareText(_ method: ConstructionMethod) -> String {
    let title = method.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalization.string("未命名工艺") : method.title
    let trade = method.trade.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalization.string("未分类") : method.trade
    let steps = method.procedureSteps.isEmpty ? AppLocalization.string("暂无") : method.procedureSteps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    let quality = method.qualityChecklist.isEmpty ? AppLocalization.string("暂无") : method.qualityChecklist.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    let safety = method.safetyChecklist.isEmpty ? AppLocalization.string("暂无") : method.safetyChecklist.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    let tutorial = method.tutorialBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalization.string("暂无") : method.tutorialBody.trimmingCharacters(in: .whitespacesAndNewlines)
    return """
    \(title)
    \(String(format: AppLocalization.string("专业：%@"), trade))
    \(String(format: AppLocalization.string("版本：%@"), method.versionName.isEmpty ? "V1" : method.versionName))
    \(String(format: AppLocalization.string("状态：%@"), method.publishStatus.displayName))
    \(String(format: AppLocalization.string("更新：%@"), Formatters.displayDateText(method.updatedAt)))

    \(AppLocalization.string("施工步骤："))
    \(steps)

    \(AppLocalization.string("质量检查项："))
    \(quality)

    \(AppLocalization.string("安全注意项："))
    \(safety)

    \(AppLocalization.string("完整教程："))
    \(tutorial)
    """
}
