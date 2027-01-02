import SwiftUI

struct CADRequirement: Identifiable {
    let id: String
    let title: String
    let amount: QuantityValue
    let unit: String

    static func block(_ group: CADBlockSummaryGroup) -> Self {
        Self(id: "block/" + group.id, title: group.name, amount: QuantityValue(Decimal(group.count)),
             unit: AppLocalization.string("cad_block_default_unit"))
    }

    func compatible(_ material: MaterialPriceEntry) -> Bool {
        let u = material.unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch unit {
        case "m": return ["m", "米", "延米"].contains(u)
        case "m²": return ["m²", "m2", "㎡", "平米", "平方米"].contains(u)
        default: return ["个", "只", "台", "套", "件", "樘", "盏", "pcs", "pc", "unit", "ea", "piece", "set"].contains(u)
        }
    }
}

struct CADCostLine: Identifiable {
    let id: String
    let item: MaterialPriceEntry
    let price: MoneyValue
    let demand: QuantityValue
    let available: QuantityValue
    let source: String
    var purchase: QuantityValue { max(.zero, demand - max(.zero, available)) }
    var total: MoneyValue { price * demand.calculationValue }

    static func plan(_ rows: [(CADRequirement, MaterialPriceEntry)], stock: [WarehouseStockLine],
                     history: [MaterialItem]) -> [Self] {
        var remaining = Dictionary(stock.map { ($0.id, max(QuantityValue.zero, $0.quantity)) }, uniquingKeysWith: +)
        return rows.compactMap { row, item in
            guard row.compatible(item), row.amount > .zero else { return nil }
            let key = MaterialIdentity.key(name: item.name, specification: item.specification, unit: item.unit)
            let quantity = remaining[key] ?? .zero
            remaining[key] = max(.zero, quantity - row.amount)
            let last = history.filter {
                $0.unitPrice > .zero && MaterialIdentity.key(name: $0.name, specification: $0.specification, unit: $0.unit) == key
            }.max { $0.arrivalDate.storageText < $1.arrivalDate.storageText }
            let price = item.referencePrice > .zero ? item.referencePrice : last?.unitPrice ?? .empty
            return Self(id: row.id, item: item, price: price, demand: row.amount, available: quantity, source: row.title)
        }
    }

    func quote(projectID: UUID, version: String, note: String) -> QuoteItem {
        QuoteItem(name: [item.name, item.specification].filter { !$0.isEmpty }.joined(separator: " "),
                  unitPrice: price, quantity: demand, unit: item.unit, notes: note + " · " + source,
                  taxRate: .zero, discountRate: .zero, versionName: version, projectId: projectID)
    }
}

struct CADProcurementLink: View {
    let drawingID: UUID
    let layout: String
    let inputs: [CADRequirement]
    @State private var show = false
    var body: some View {
        Button(AppLocalization.string("cad_procurement")) { show = true }
            .disabled(inputs.isEmpty)
            .sheet(isPresented: $show) {
                CADProcurementSheet(drawingID: drawingID, layout: layout, inputs: inputs)
            }
    }
}

private struct CADProcurementSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    let layout: String
    let inputs: [CADRequirement]
    @State private var links = [String: UUID]()
    @State private var didPurchase = false
    @State private var didQuote = false
    @State private var message = ""

    private var drawing: ProjectDrawing? { store.projectDrawings.first { $0.id == drawingID } }
    private var materials: [MaterialPriceEntry] {
        store.materialPriceEntries.sorted { $0.updatedAt.storageText > $1.updatedAt.storageText }
    }

    private func mapped(_ p: UUID) -> [CADCostLine] {
        let table = Dictionary(materials.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows: [(CADRequirement, MaterialPriceEntry)] = inputs.compactMap { row in
            guard let id = links[row.id], let item = table[id] else { return nil }
            return (row, item)
        }
        return CADCostLine.plan(rows, stock: WarehouseStockCalculator.stockLines(for: p, movements: store.projectWarehouseMovements),
                                history: store.materialItems.filter { $0.projectId == p })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let d = drawing, let project = store.projects.first(where: { $0.id == d.projectId }) {
                    let costs = mapped(project.id)
                    let source = [d.name, d.version, layout].joined(separator: " · ")
                    Section(source) {
                        Text(AppLocalization.string("cad_price_hint")).font(.caption)
                        ForEach(inputs) { row in
                            Picker("\(row.title) × \(row.amount)", selection: Binding<UUID?>(
                                get: { links[row.id] }, set: { links[row.id] = $0 })) {
                                Text("—").tag(nil as UUID?)
                                ForEach(materials.filter { row.compatible($0) }) { m in
                                    Text([m.name, m.specification, m.unit, m.supplier, AppPrivacyMask.displayMoney(m.referencePrice)]
                                        .joined(separator: " ")).tag(Optional(m.id))
                                }
                            }
                        }
                    }
                    Section(project.name) {
                        ForEach(costs) { line in
                            VStack(alignment: .leading) {
                                Text("\(line.item.name) · \(line.item.specification) · \(line.item.unit)")
                                Text(String(format: AppLocalization.string("cad_need_stock"),
                                    line.demand.wireText, line.available.wireText, line.purchase.wireText))
                                Text("\(AppPrivacyMask.displayMoney(line.price)) × \(line.demand) = \(AppPrivacyMask.displayMoney(line.total))")
                            }.font(.callout.monospacedDigit())
                        }
                        let total = costs.reduce(MoneyValue.zero) { $0 + $1.total }
                        Text(AppPrivacyMask.displayMoney(total)).font(.headline)
                        if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                        Button(AppLocalization.string("cad_buy_draft")) {
                            saveLinks()
                            let items = costs.filter { $0.purchase > .zero }.map {
                                MaterialSheetDraftItem(name: $0.item.name, specification: $0.item.specification,
                                    unit: $0.item.unit, quantity: $0.purchase, unitPrice: $0.price, supplier: $0.item.supplier,
                                    note: source + " · " + $0.source)
                            }
                            store.insertMaterialSheetDraftAtTop(MaterialSheetDraft(title: source, projectId: project.id,
                                    exportProjectName: project.name, items: items))
                            store.scheduleSave()
                            didPurchase = true
                            message = AppLocalization.string("cad_buy_ready")
                        }.disabled(didPurchase || !costs.contains(where: { $0.purchase > .zero }))
                        Button(AppLocalization.string("cad_quote_draft")) {
                            saveLinks()
                            let version = "CAD-" + UUID().uuidString.prefix(8)
                            store.mergeQuoteItemsByID(costs.map { $0.quote(projectID: project.id, version: String(version), note: source) })
                            store.scheduleSave()
                            didQuote = true
                            message = AppLocalization.string("cad_quote_ready") + " " + version
                        }.disabled(didQuote || total.optionalDecimal == nil || costs.contains { $0.price <= .zero })
                    }.disabled(costs.count != inputs.count || costs.isEmpty || !store.canEditBusinessData)
                }
            }
            .navigationTitle(AppLocalization.string("cad_procurement"))
            .toolbar { Button(AppLocalization.string("关闭")) { dismiss() } }
            .onAppear {
                links = drawing?.cadWorkspace?.materialLinks ?? [:]
                for r in inputs where links[r.id] == nil {
                    if r.id.hasPrefix("block/"), let previous = links["block/" + r.title] {
                        links[r.id] = previous
                        continue
                    }
                    let matches = materials.filter { r.compatible($0) && $0.name.caseInsensitiveCompare(r.title) == .orderedSame }
                    if matches.count == 1 { links[r.id] = matches[0].id }
                }
            }
        }
    }

    private func saveLinks() {
        store.mutateProjectDrawing(id: drawingID) { drawing in
            var workspace = drawing.cadWorkspace ?? CADWorkspace()
            var current = workspace.materialLinks ?? [:]
            for r in inputs { current[r.id] = links[r.id] }
            workspace.materialLinks = current
            drawing.cadWorkspace = workspace
        }
    }
}
