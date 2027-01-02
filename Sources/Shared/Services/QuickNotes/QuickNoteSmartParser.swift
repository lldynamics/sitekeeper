import Foundation

struct QuickNoteParsedFinancial: Equatable, Sendable {
    let direction: ProjectFinancialDirection
    let category: ProjectFinancialCategory
    let amountText: String
    let counterparty: String
    let date: Date
}

struct QuickNoteParsedTodo: Equatable, Sendable {
    let title: String
    let priority: TodoPriority
    let issueType: TodoIssueType
    let dueDate: Date
    let owner: String
}

struct QuickNoteParsedMaterial: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var quantityText: String
    var unit: String
    var unitPriceText: String
    var purchaseStatus: MaterialPurchaseStatus

    init(
        id: UUID = UUID(),
        name: String,
        quantityText: String,
        unit: String,
        unitPriceText: String = "",
        purchaseStatus: MaterialPurchaseStatus = .notPurchased
    ) {
        self.id = id
        self.name = name
        self.quantityText = quantityText
        self.unit = unit
        self.unitPriceText = unitPriceText
        self.purchaseStatus = purchaseStatus
    }
}

struct QuickNoteSmartParseResult: Equatable, Sendable {
    let financial: QuickNoteParsedFinancial?
    let todo: QuickNoteParsedTodo?
    let materials: [QuickNoteParsedMaterial]
    let suggestedProjectID: UUID?

    var hasAnySuggestion: Bool {
        financial != nil || todo != nil || !materials.isEmpty || suggestedProjectID != nil
    }
}

enum QuickNoteSmartParser {
    static func parse(
        _ rawText: String,
        referenceDate: Date = Date(),
        projects: [Project] = [],
        contacts: [ProjectContact] = [],
        suppliers: [SupplierProfile] = []
    ) -> QuickNoteSmartParseResult {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return QuickNoteSmartParseResult(financial: nil, todo: nil, materials: [], suggestedProjectID: nil)
        }

        let clauses = splitClauses(text)
        let projectID = matchProjectID(in: text, projects: projects)
        let financial = extractFinancial(from: text, clauses: clauses, referenceDate: referenceDate, contacts: contacts, suppliers: suppliers)
        let todo = extractTodo(from: clauses, referenceDate: referenceDate, contacts: contacts)
        let materials = extractMaterials(from: clauses, contacts: contacts)

        return QuickNoteSmartParseResult(
            financial: financial,
            todo: todo,
            materials: materials,
            suggestedProjectID: projectID
        )
    }
}

private extension QuickNoteSmartParser {
    static func splitClauses(_ text: String) -> [String] {
        // A comma between digits belongs to the numeric token, including malformed
        // grouping, which must be rejected as a whole rather than parsed in pieces.
        let range = NSRange(text.startIndex..., in: text)
        let segmented = clauseComma?.stringByReplacingMatches(in: text, range: range, withTemplate: "，") ?? text
        let separators = CharacterSet(charactersIn: "\n\r。；;，！!")
        return segmented.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func matchProjectID(in text: String, projects: [Project]) -> UUID? {
        let lower = text.lowercased()
        let ordered = projects.sorted { $0.name.count > $1.name.count }
        for project in ordered {
            let trimmed = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { continue }
            if lower.contains(trimmed.lowercased()) {
                return project.id
            }
        }
        return nil
    }

    static func extractFinancial(
        from fullText: String,
        clauses: [String],
        referenceDate: Date,
        contacts: [ProjectContact],
        suppliers: [SupplierProfile]
    ) -> QuickNoteParsedFinancial? {
        let financeClause = clauses.first(where: { extractAmountText(in: $0) != nil }) ?? fullText
        guard let amountText = extractAmountText(in: financeClause) else { return nil }

        let direction = detectFinancialDirection(in: financeClause)
        let category = detectFinancialCategory(in: financeClause, direction: direction)
        let party = extractCounterparty(in: financeClause, contacts: contacts, suppliers: suppliers)
        let date = extractDate(in: financeClause, referenceDate: referenceDate, defaultOffsetDays: 0)

        return QuickNoteParsedFinancial(
            direction: direction,
            category: category,
            amountText: amountText,
            counterparty: party,
            date: date
        )
    }

    private static let counterpartyPattern = try? NSRegularExpression(pattern: #"(?:付给|转给|向|给|收到|来自)\s*([\p{Han}A-Za-z0-9]{2,12})"#)
    private static let ownerPattern = try? NSRegularExpression(pattern: #"(?:让|叫|由|安排|通知)\s*([\p{Han}A-Za-z]{2,8})"#)
    private static let materialPattern = try? NSRegularExpression(pattern: #"(?:进场|到货|采购|买|领用|补货|下单)?\s*([\p{Han}A-Za-z0-9\-]{1,14}?)\s*([0-9]+(?:\.[0-9]+)?)\s*(袋|包|吨|根|条|卷|盘|箱|桶|张|块(?!钱)|片|平米|平|㎡|方|立方|米|个|套|组|把|盒|瓶|公斤|kg)"#, options: [.caseInsensitive])
    private static let pricePattern = try? NSRegularExpression(pattern: #"(?:单价|每[^\s0-9]{1,2})\s*"# + amountToken + #"\s*(?:元|块)?"#)
    private static let isoPattern = try? NSRegularExpression(pattern: #"(20\d{2})[-/\.](\d{1,2})[-/\.](\d{1,2})"#)
    private static let cnPattern = try? NSRegularExpression(pattern: #"(\d{1,2})月(\d{1,2})[日号]"#)
    private static let clauseComma = try? NSRegularExpression(pattern: #"(?<![0-9]),|,(?![0-9])"#)
    private static let amountToken = #"((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,4})?)(?![0-9.,])"#
    private static let amountPatterns = [
        #"(?:¥|￥|RMB|CNY|\$)\s*"# + amountToken + #"\s*(万)?"#,
        #"(?<![0-9.,+-])"# + amountToken + #"\s*(万元|万块|万|元|块钱|块|rmb|cny)"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func extractAmountText(in text: String) -> String? {
        for regex in amountPatterns {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  let numRange = Range(match.range(at: 1), in: text) else { continue }
            let rawNum = text[numRange].replacingOccurrences(of: ",", with: "")
            guard rawNum.filter(\.isNumber).count <= 38,
                  var base = Decimal(string: rawNum, locale: Locale(identifier: "en_US_POSIX")),
                  base > .zero else { continue }
            var finalValue = base
            if let unit = Range(match.range(at: 2), in: text), text[unit].contains("万") {
                guard NSDecimalMultiplyByPowerOf10(&finalValue, &base, 4, .plain) == .noError else { continue }
            }
            return NSDecimalNumber(decimal: finalValue).stringValue
        }
        return nil
    }

    static func detectFinancialDirection(in text: String) -> ProjectFinancialDirection {
        let incomeKeywords = ["收到", "收款", "到账", "回款", "业主转", "甲方转", "预付款到", "进度款到", "打来", "收入"]
        let expenseKeywords = ["付款", "付给", "支付", "转给", "转账", "报销", "采购", "买了", "花了", "支出", "预支", "结账", "工资"]
        let hasIncome = incomeKeywords.contains { text.contains($0) }
        let hasExpense = expenseKeywords.contains { text.contains($0) }
        if hasIncome && !hasExpense { return .income }
        return .expense
    }

    static func detectFinancialCategory(
        in text: String,
        direction: ProjectFinancialDirection
    ) -> ProjectFinancialCategory {
        if direction == .income {
            if text.contains("退") { return .refund }
            if text.contains("请款") { return .paymentRequest }
            if text.contains("收据") { return .receipt }
            return .collection
        }
        if ["人工", "工资", "工钱", "班组", "点工", "师傅", "泥瓦工", "水电工", "木工"].contains(where: { text.contains($0) }) {
            return .labor
        }
        if ["报销", "油费", "打车", "餐费", "招待", "停车", "过路"].contains(where: { text.contains($0) }) {
            return .reimbursement
        }
        if text.contains("发票") { return .invoice }
        if text.contains("收据") { return .receipt }
        if text.contains("退") { return .refund }
        return .material
    }

    static func extractCounterparty(
        in text: String,
        contacts: [ProjectContact],
        suppliers: [SupplierProfile]
    ) -> String {
        for supplier in suppliers.sorted(by: { $0.name.count > $1.name.count }) {
            let name = supplier.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 2, text.contains(name) { return name }
        }
        for contact in contacts.sorted(by: { $0.name.count > $1.name.count }) {
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 2, text.contains(name) { return name }
        }
        if let regex = counterpartyPattern,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
           let range = Range(match.range(at: 1), in: text) {
            let candidate = String(text[range])
            let trimmed = candidate
                .replacingOccurrences(of: "转了", with: "")
                .replacingOccurrences(of: "付了", with: "")
                .replacingOccurrences(of: "打了", with: "")
                .replacingOccurrences(of: "结了", with: "")
            if trimmed.count >= 2 { return trimmed }
        }
        return ""
    }

    static func extractTodo(
        from clauses: [String],
        referenceDate: Date,
        contacts: [ProjectContact]
    ) -> QuickNoteParsedTodo? {
        let actionKeywords = [
            "整改", "处理", "修复", "返工", "补做", "排查", "验收", "复查",
            "漏水", "渗水", "空鼓", "开裂", "脱落", "隐患", "安全", "停工",
            "待办", "记得", "需要", "明天", "后天", "前完成", "尽快", "催"
        ]
        guard let matchedClause = clauses.first(where: { clause in
            actionKeywords.contains { clause.contains($0) }
        }) else {
            return nil
        }

        let highKeywords = ["紧急", "立刻", "马上", "安全", "隐患", "漏水", "渗水", "停工", "触电", "高空", "坍塌", "必须"]
        let lowKeywords = ["有空", "稍后", "不急", "顺便"]
        let priority: TodoPriority = if highKeywords.contains(where: { matchedClause.contains($0) }) {
            .high
        } else if lowKeywords.contains(where: { matchedClause.contains($0) }) {
            .low
        } else {
            .medium
        }

        let issueType = detectTodoIssueType(in: matchedClause)
        let dueDate = extractDate(in: matchedClause, referenceDate: referenceDate, defaultOffsetDays: 1)
        let owner = extractOwner(in: matchedClause, contacts: contacts)

        return QuickNoteParsedTodo(
            title: String(matchedClause.prefix(48)),
            priority: priority,
            issueType: issueType,
            dueDate: dueDate,
            owner: owner
        )
    }

    static func detectTodoIssueType(in text: String) -> TodoIssueType {
        if ["安全", "隐患", "触电", "防护", "灭火", "临边", "脚手架", "安全帽"].contains(where: { text.contains($0) }) {
            return .safety
        }
        if ["漏水", "渗水", "空鼓", "开裂", "脱落", "平整", "质量", "整改", "返工", "验收"].contains(where: { text.contains($0) }) {
            return .quality
        }
        if ["材料", "缺货", "补货", "到货", "进场", "送货"].contains(where: { text.contains($0) }) {
            return .material
        }
        if ["工期", "延期", "进度", "赶工", "节点"].contains(where: { text.contains($0) }) {
            return .schedule
        }
        return .general
    }

    static func extractOwner(in text: String, contacts: [ProjectContact]) -> String {
        for contact in contacts.sorted(by: { $0.name.count > $1.name.count }) {
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 2, text.contains(name) { return name }
        }
        if let regex = ownerPattern,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range])
        }
        return ""
    }

    static func extractMaterials(from clauses: [String], contacts: [ProjectContact]) -> [QuickNoteParsedMaterial] {
        // Matches: "进场水泥 50 袋", "采购PPR水管30根单价18元", "买电线10卷"
        guard let regex = materialPattern else {
            return []
        }

        let people = Set(contacts.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
        var results: [QuickNoteParsedMaterial] = []
        for clause in clauses {
            let status: MaterialPurchaseStatus = if ["进场", "到货", "已到", "送到"].contains(where: { clause.contains($0) }) {
                .arrived
            } else if ["采购", "已买", "买了", "下单"].contains(where: { clause.contains($0) }) {
                .purchased
            } else {
                .notPurchased
            }
            let unitPrice = extractUnitPrice(in: clause) ?? ""
            let range = NSRange(clause.startIndex..<clause.endIndex, in: clause)
            for match in regex.matches(in: clause, range: range) {
                guard let nameRange = Range(match.range(at: 1), in: clause),
                      let qtyRange = Range(match.range(at: 2), in: clause),
                      let unitRange = Range(match.range(at: 3), in: clause) else { continue }
                let rawName = cleanMaterialName(String(clause[nameRange]))
                guard isMaterial(rawName, unit: String(clause[unitRange]), status: status, people: people) else { continue }
                results.append(QuickNoteParsedMaterial(
                    name: rawName,
                    quantityText: String(clause[qtyRange]),
                    unit: String(clause[unitRange]),
                    unitPriceText: unitPrice,
                    purchaseStatus: status
                ))
            }
        }
        return results
    }

    private static func isMaterial(_ name: String, unit: String, status: MaterialPurchaseStatus, people: Set<String>) -> Bool {
        guard name.contains(where: \.isLetter), !people.contains(name) else { return false }
        let paymentWords = ["付给", "转给", "付款", "收到", "工资", "报销", "支付", "单价", "结账", "给"]
        guard !paymentWords.contains(where: { name.contains($0) }) else { return false }
        if unit == "块", status == .notPurchased {
            return ["砖", "板", "石", "瓦", "玻璃", "地毯"].contains { name.contains($0) }
        }
        return true
    }

    static func cleanMaterialName(_ raw: String) -> String {
        let prefixes = ["今天", "昨日", "昨天", "明天", "现场", "工地", "新增", "需要", "还差", "一批", "一下"]
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in prefixes where result.hasPrefix(prefix) {
            result = String(result.dropFirst(prefix.count))
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractUnitPrice(in text: String) -> String? {
        guard let regex = pricePattern,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return text[range].replacingOccurrences(of: ",", with: "")
    }

    static func extractDate(in text: String, referenceDate: Date, defaultOffsetDays: Int) -> Date {
        let calendar = Calendar.current
        let baseDay = calendar.startOfDay(for: referenceDate)
        if text.contains("前天") {
            return calendar.date(byAdding: .day, value: -2, to: baseDay) ?? baseDay
        }
        if text.contains("昨天") || text.contains("昨日") {
            return calendar.date(byAdding: .day, value: -1, to: baseDay) ?? baseDay
        }
        if text.contains("今天") || text.contains("今日") {
            return baseDay
        }
        if text.contains("明天") || text.contains("明日") {
            return calendar.date(byAdding: .day, value: 1, to: baseDay) ?? baseDay
        }
        if text.contains("后天") {
            return calendar.date(byAdding: .day, value: 2, to: baseDay) ?? baseDay
        }
        if let parsed = matchExplicitDate(in: text, referenceDate: baseDay, calendar: calendar) {
            return parsed
        }
        return calendar.date(byAdding: .day, value: defaultOffsetDays, to: baseDay) ?? baseDay
    }

    private static func checkedDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        let fields = DateComponents(year: year, month: month, day: day)
        guard fields.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: fields)
    }

    static func matchExplicitDate(in text: String, referenceDate: Date, calendar: Calendar) -> Date? {
        if let regex = isoPattern,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
           let yRange = Range(match.range(at: 1), in: text),
           let mRange = Range(match.range(at: 2), in: text),
           let dRange = Range(match.range(at: 3), in: text),
           let year = Int(text[yRange]), let month = Int(text[mRange]), let day = Int(text[dRange]) {
            return checkedDate(year: year, month: month, day: day, calendar: calendar)
        }
        if let regex = cnPattern,
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
           let mRange = Range(match.range(at: 1), in: text),
           let dRange = Range(match.range(at: 2), in: text),
           let month = Int(text[mRange]), let day = Int(text[dRange]) {
            let year = calendar.component(.year, from: referenceDate)
            return checkedDate(year: year, month: month, day: day, calendar: calendar)
        }
        return nil
    }
}
