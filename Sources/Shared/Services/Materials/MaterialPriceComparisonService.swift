import Foundation

extension MaterialPriceEntry {
    // The library and material sheet both suggest the lowest recorded valid price.
    func isPreferredReference(over other: MaterialPriceEntry) -> Bool {
        guard let price = referencePrice.optionalDecimal, price >= 0 else { return false }
        guard let current = other.referencePrice.optionalDecimal, current >= 0 else { return true }
        return price < current
    }
}

struct MaterialPriceObservation: Identifiable, Equatable, Sendable {
    enum Source: String, Equatable, Sendable {
        case priceLibrary
        case projectPurchase
    }

    let id: String
    let materialKey: String
    let name: String
    let specification: String
    let brand: String
    let unit: String
    let supplierName: String
    let unitPrice: MoneyValue
    let recordedDate: Date?
    let dateLabel: String
    let source: Source
    let projectName: String?

    var supplierLabel: String {
        supplierName.isEmpty ? AppLocalization.string("material.compare.unspecifiedSupplier") : supplierName
    }
}

struct MaterialSupplierQuoteSummary: Identifiable, Equatable, Sendable {
    var id: String { supplierName.lowercased() }
    let supplierName: String
    let latestPrice: MoneyValue
    let minPrice: MoneyValue
    let maxPrice: MoneyValue
    let observationCount: Int
    let latestDateLabel: String
    let savingsVsHighest: MoneyValue?
    let sampleSpecification: String
    let sampleBrand: String
}

struct MaterialPriceComparisonGroup: Identifiable, Equatable, Sendable {
    var id: String { materialKey }
    let materialKey: String
    let name: String
    let unit: String
    let observations: [MaterialPriceObservation]
    let supplierRankings: [MaterialSupplierQuoteSummary]
    let minPrice: MoneyValue
    let maxPrice: MoneyValue
    let averagePrice: MoneyValue
    let spreadPercent: Decimal?

    var displayName: String {
        [name, observations.first?.specification ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var supplierCount: Int { supplierRankings.count }
    var lowestSupplier: MaterialSupplierQuoteSummary? { supplierRankings.first }
}

enum MaterialPriceComparisonService {
    static func buildGroups(
        priceEntries: [MaterialPriceEntry],
        projectMaterials: [MaterialItem],
        projects: [Project],
        onlyMultiSupplier: Bool = false
    ) -> [MaterialPriceComparisonGroup] {
        let projectNames = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var buckets: [String: [MaterialPriceObservation]] = [:]

        for obs in observations(from: priceEntries) {
            buckets[obs.materialKey, default: []].append(obs)
        }
        for obs in observations(from: projectMaterials, projectNames: projectNames) {
            buckets[obs.materialKey, default: []].append(obs)
        }

        let groups = buckets.compactMap { key, list in buildGroup(key: key, observations: list) }
            .filter { !onlyMultiSupplier || $0.supplierCount >= 2 }

        return groups.sorted { lhs, rhs in
            if (lhs.supplierCount >= 2) != (rhs.supplierCount >= 2) { return lhs.supplierCount >= 2 }
            let leftSpread = lhs.spreadPercent ?? -1
            let rightSpread = rhs.spreadPercent ?? -1
            if leftSpread != rightSpread { return leftSpread > rightSpread }
            if lhs.observations.count != rhs.observations.count { return lhs.observations.count > rhs.observations.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func observations(
        from entries: [MaterialPriceEntry]
    ) -> [MaterialPriceObservation] {
        entries.compactMap { entry in
            guard entry.referencePrice.isValid, entry.referencePrice.isPositive else { return nil }
            let cleanName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { return nil }
            let cleanUnit = normalizedUnit(entry.unit)
            return MaterialPriceObservation(
                id: "lib-\(entry.id.uuidString)",
                materialKey: MaterialIdentity.key(name: cleanName, specification: entry.specification, unit: cleanUnit),
                name: cleanName,
                specification: entry.specification.trimmingCharacters(in: .whitespacesAndNewlines),
                brand: entry.brand.trimmingCharacters(in: .whitespacesAndNewlines),
                unit: cleanUnit,
                supplierName: entry.supplier.trimmingCharacters(in: .whitespacesAndNewlines),
                unitPrice: entry.referencePrice,
                recordedDate: entry.updatedAt.date(),
                dateLabel: entry.updatedAt.isEmpty ? "" : Formatters.displayDateText(entry.updatedAt),
                source: .priceLibrary,
                projectName: nil
            )
        }
    }

    private static func observations(
        from materials: [MaterialItem],
        projectNames: [UUID: String]
    ) -> [MaterialPriceObservation] {
        materials.compactMap { item in
            guard item.unitPrice.isValid, item.unitPrice.isPositive else { return nil }
            let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { return nil }
            let cleanUnit = normalizedUnit(item.unit)
            return MaterialPriceObservation(
                id: "item-\(item.id.uuidString)",
                materialKey: MaterialIdentity.key(name: cleanName, specification: item.specification, unit: cleanUnit),
                name: cleanName,
                specification: item.specification.trimmingCharacters(in: .whitespacesAndNewlines),
                brand: item.brand.trimmingCharacters(in: .whitespacesAndNewlines),
                unit: cleanUnit,
                supplierName: item.supplier.trimmingCharacters(in: .whitespacesAndNewlines),
                unitPrice: item.unitPrice,
                recordedDate: item.arrivalDate.date(),
                dateLabel: item.arrivalDate.isEmpty ? "" : Formatters.displayDateText(item.arrivalDate),
                source: .projectPurchase,
                projectName: item.projectId.flatMap { projectNames[$0] }
            )
        }
    }

    private static func buildGroup(
        key: String,
        observations rawList: [MaterialPriceObservation]
    ) -> MaterialPriceComparisonGroup? {
        guard let first = rawList.first else { return nil }
        let sortedChrono = rawList.sorted { lhs, rhs in
            let d1 = lhs.recordedDate ?? .distantPast
            let d2 = rhs.recordedDate ?? .distantPast
            if d1 != d2 { return d1 < d2 }
            return lhs.id < rhs.id
        }
        guard let minPrice = sortedChrono.map(\.unitPrice).min(),
              let maxPrice = sortedChrono.map(\.unitPrice).max() else {
            return nil
        }

        let sumDecimal = sortedChrono.reduce(Decimal.zero) { $0 + $1.unitPrice.calculationValue }
        var avgDecimal = sumDecimal / Decimal(sortedChrono.count)
        var roundedAvg = Decimal.zero
        NSDecimalRound(&roundedAvg, &avgDecimal, 2, .plain)
        let averagePrice = MoneyValue(roundedAvg)

        let spreadPercent: Decimal? = {
            guard minPrice.isPositive, maxPrice > minPrice else { return nil }
            let diff = maxPrice - minPrice
            guard diff.isValid else { return nil }
            var rawPct = (diff / minPrice) * 100
            var rounded = Decimal.zero
            NSDecimalRound(&rounded, &rawPct, 1, .plain)
            return rounded.isNaN ? nil : rounded
        }()

        let rankings = buildSupplierRankings(from: sortedChrono, overallMax: maxPrice)
        return MaterialPriceComparisonGroup(
            materialKey: key,
            name: first.name,
            unit: first.unit,
            observations: sortedChrono,
            supplierRankings: rankings,
            minPrice: minPrice,
            maxPrice: maxPrice,
            averagePrice: averagePrice,
            spreadPercent: spreadPercent
        )
    }

    private static func buildSupplierRankings(
        from chrono: [MaterialPriceObservation],
        overallMax: MoneyValue
    ) -> [MaterialSupplierQuoteSummary] {
        let bySupplier = Dictionary(grouping: chrono.filter { !$0.supplierName.isEmpty }) {
            MaterialIdentity.normalizedComponent($0.supplierName)
        }
        return bySupplier.values.compactMap { list -> MaterialSupplierQuoteSummary? in
            guard let latest = list.last,
                  let minP = list.map(\.unitPrice).min(),
                  let maxP = list.map(\.unitPrice).max() else {
                return nil
            }
            let savings: MoneyValue? = {
                guard overallMax > latest.unitPrice else { return nil }
                let diff = overallMax - latest.unitPrice
                return diff.isValid && diff.isPositive ? diff : nil
            }()
            return MaterialSupplierQuoteSummary(
                supplierName: latest.supplierName,
                latestPrice: latest.unitPrice,
                minPrice: minP,
                maxPrice: maxP,
                observationCount: list.count,
                latestDateLabel: latest.dateLabel,
                savingsVsHighest: savings,
                sampleSpecification: latest.specification,
                sampleBrand: latest.brand
            )
        }
        .sorted { lhs, rhs in
            if lhs.latestPrice != rhs.latestPrice {
                return lhs.latestPrice < rhs.latestPrice
            }
            return lhs.supplierName.localizedStandardCompare(rhs.supplierName) == .orderedAscending
        }
    }

    private static func normalizedUnit(_ unit: String) -> String {
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppLocalization.string("项") : trimmed
    }
}
