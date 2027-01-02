import SwiftUI

enum ToolboxDestination: Hashable {
    case watermark
    case materialCenter
    case files
    case calculators
    case calculator(CalculatorDestination)
    case quotation
    case labor
    case contacts
    case methods
    case drawingLibrary
}

struct QuickToolEntry: Identifiable {
    let id: String
    let icon: String
    let title: String
    let desc: String
    let color: Color
    let destination: ToolboxDestination

    init(id: String, icon: String, title: String, desc: String, color: Color, destination: ToolboxDestination) {
        self.id = id
        self.icon = icon
        self.title = title
        self.desc = desc
        self.color = color
        self.destination = destination
    }
}

enum ToolboxCatalog {
    static let defaultQuickToolIDs: [String] = [
        "watermark", "material-center", "files", "calculators"
    ]

    static var practicalTools: [QuickToolEntry] {
        [
            QuickToolEntry(id: "watermark", icon: "camera.aperture", title: AppLocalization.string("toolbox.catalog.watermark.title"), desc: AppLocalization.string("toolbox.catalog.watermark.desc"), color: .appDoc, destination: .watermark),
            QuickToolEntry(id: "material-center", icon: "shippingbox.fill", title: AppLocalization.string("toolbox.catalog.materialCenter.title"), desc: AppLocalization.string("toolbox.catalog.materialCenter.desc"), color: .appPrimaryAction, destination: .materialCenter),
            QuickToolEntry(id: "files", icon: "folder.fill", title: AppLocalization.string("toolbox.catalog.files.title"), desc: AppLocalization.string("toolbox.catalog.files.desc"), color: .appDoc, destination: .files),
            QuickToolEntry(id: "calculators", icon: "bolt.square.fill", title: AppLocalization.string("toolbox.catalog.calculators.title"), desc: AppLocalization.string("toolbox.catalog.calculators.desc"), color: .appPrimaryAction, destination: .calculators),
            QuickToolEntry(id: "quotation", icon: "doc.text.fill", title: AppLocalization.string("toolbox.catalog.quotation.title"), desc: AppLocalization.string("toolbox.catalog.quotation.desc"), color: .appQuotation, destination: .quotation),
            QuickToolEntry(id: "labor", icon: "person.2.fill", title: AppLocalization.string("toolbox.catalog.labor.title"), desc: AppLocalization.string("toolbox.catalog.labor.desc"), color: .appSuccess, destination: .labor),
            QuickToolEntry(id: "contacts", icon: "person.crop.rectangle.stack.fill", title: AppLocalization.string("toolbox.catalog.contacts.title"), desc: AppLocalization.string("toolbox.catalog.contacts.desc"), color: .appPeople, destination: .contacts),
            QuickToolEntry(id: "drawing-library", icon: "folder.badge.gearshape", title: AppLocalization.string("图纸台账"), desc: AppLocalization.string("toolbox.catalog.drawingLibrary.desc"), color: .appDoc, destination: .drawingLibrary),
            QuickToolEntry(id: "methods", icon: "hammer.fill", title: AppLocalization.string("toolbox.catalog.methods.title"), desc: AppLocalization.string("toolbox.catalog.methods.desc"), color: .appSuccess, destination: .methods)
        ]
    }
}

/// Keep the Chinese search names stable across display languages. Romanize the
/// small static catalogue once, including initials for one-handed entry.
enum ToolSearch {
    private static let calculatorTerms: [CalculatorDestination: [String]] = Dictionary(
        uniqueKeysWithValues: CalculatorDestination.allCases.map { tool in
            (tool, index([tool.title, tool.desc, tool.section] + (calculatorSynonyms[tool] ?? [])))
        }
    )

    private static let entryTerms: [String: [String]] = [
        "watermark": ["水印相机", "现场拍照"], "files": ["项目资料", "扫描", "文档"],
        "material-center": ["材料中心", "材料库", "仓库", "物料"],
        "calculators": ["计算工具", "快速计算", "计算器"], "quotation": ["预结算", "报价"],
        "labor": ["人工记录", "考勤", "点工", "工天", "工资"], "contacts": ["联系人", "通讯录"],
        "drawing-library": ["图纸台账", "CAD", "DWG", "DXF"], "methods": ["施工工艺库", "做法"]
    ].mapValues(index)

    private static let calculatorSynonyms: [CalculatorDestination: [String]] = [
        .current: ["电流", "功率因数", "安培"],
        .voltageDrop: ["压降", "电压降", "电压损失", "yajiang"],
        .conduitFill: ["穿管", "线管填充", "穿线率"],
        .trayFill: ["线槽", "线槽填充", "槽盒", "桥架"],
        .breakerSelect: ["空开", "漏保", "断路器", "空气开关"],
        .concrete: ["混凝土", "砼", "水泥", "方量"],
        .rebar: ["钢筋", "钢材", "钢筋重量", "理论重量", "gang jin zhong liang"],
        .tile: ["地砖", "瓷砖", "墙砖", "铺砖", "di zhuan", "di zhuan pai liao"],
        .wallArea: ["墙面", "抹灰", "净面积"],
        .unitConverter: ["单位", "换算", "转换"],
        .materialUsage: ["涂料", "用量", "损耗"],
        .slopeHeight: ["坡度", "高差", "放坡"],
        .earthwork: ["土方", "基坑", "开挖", "放坡", "挖方", "方量", "土方开挖", "tufang"],
        .steelSection: ["型钢", "钢结构", "H型钢", "工字钢", "槽钢", "角钢", "方管", "钢管", "理论重量", "xinggang"],
        .measurementCheck: ["实测", "偏差", "验收"],
        .linearCutting: ["切割", "下料", "余料"],
        .circuitPhaseRecord: ["回路", "分相", "三相", "负荷"]
    ]

    static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func index(_ names: [String]) -> [String] {
        names.flatMap { name -> [String] in
            let latin = name.applyingTransform(.mandarinToLatin, reverse: false) ?? name
            let initials = String(latin.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first))
            // Preserve the diaeresis before tone folding turns both ü and u into u.
            let alternate = latin.lowercased().decomposedStringWithCanonicalMapping
                .replacingOccurrences(of: "u\u{308}", with: "v", options: .literal)
            var terms = [normalized(name), normalized(latin), normalized(initials)]
            let keyboard = normalized(alternate)
            if keyboard != terms[1] { terms.append(keyboard) }
            return terms
        }
    }

    static func calculators(_ query: String, section: String? = nil) -> [QuickToolItem] {
        let needle = normalized(query)
        return CalculatorDestination.allCases.compactMap { tool in
            guard section == nil || section == tool.section else { return nil }
            let item = QuickToolItem(tool)
            return needle.isEmpty || calculatorTerms[tool]?.contains(where: { $0.contains(needle) }) == true
                || item.searchableFields.contains(where: { normalized($0).contains(needle) }) ? item : nil
        }
    }

    static func matches(_ entry: QuickToolEntry, query: String) -> Bool {
        let needle = normalized(query)
        return needle.isEmpty || entryTerms[entry.id]?.contains(where: { $0.contains(needle) }) == true
            || [entry.title, entry.desc].contains { normalized($0).contains(needle) }
    }

    static func recent(_ raw: String, adding title: String) -> String {
        var names = raw.split(separator: "\n").map(String.init).filter { $0 != title }
        names.insert(title, at: 0)
        return names.prefix(8).joined(separator: "\n")
    }
}
