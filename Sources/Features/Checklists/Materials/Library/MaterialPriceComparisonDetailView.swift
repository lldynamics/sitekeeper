import Charts
import SwiftUI

struct MaterialPriceComparisonDetailView: View {
    @Environment(DataStore.self) private var store
    @Environment(MaterialLibraryStore.self) private var materialLibraryStore
    let group: MaterialPriceComparisonGroup

    @State private var adoptSupplier: MaterialSupplierQuoteSummary?
    @State private var targetProjectID: UUID?
    @State private var adoptQty = "1"
    @State private var operationNotice: OperationToastNotice?

    private struct TrendPoint: Identifiable {
        let id: String
        let order: Int
        let label: String
        let supplier: String
        let price: Double
    }

    private var trendPoints: [TrendPoint] {
        zip(group.observations.indices, group.observations).map { index, obs in
            TrendPoint(
                id: obs.id,
                order: index + 1,
                label: obs.dateLabel.isEmpty ? "#\(index + 1)" : obs.dateLabel,
                supplier: obs.supplierLabel,
                price: NSDecimalNumber(decimal: obs.unitPrice.calculationValue).doubleValue
            )
        }
    }

    var body: some View {
        List {
            summarySection
            if !AppPrivacyMask.isEnabledForDisplay, trendPoints.count >= 2 {
                trendChartSection
            }
            supplierRankingSection
            historySection
        }
        .navigationTitle("\(group.displayName) (\(group.unit))")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adoptSupplier) { supplier in
            adoptMaterialSheet(for: supplier)
        }
        .operationToast(notice: $operationNotice)
    }

    private var summarySection: some View {
        Section(AppLocalization.string("material.compare.summarySection")) {
            LabeledContent(
                AppLocalization.string("material.compare.lowestPrice"),
                value: AppPrivacyMask.displayMoney(group.minPrice)
            )
            .monospacedDigit()
            .foregroundStyle(Color.appSuccess)
            LabeledContent(
                AppLocalization.string("material.compare.averagePrice"),
                value: AppPrivacyMask.displayMoney(group.averagePrice)
            )
            .monospacedDigit()
            LabeledContent(
                AppLocalization.string("material.compare.highestPrice"),
                value: AppPrivacyMask.displayMoney(group.maxPrice)
            )
            .monospacedDigit()
            if let spread = group.spreadPercent, !AppPrivacyMask.isEnabledForDisplay {
                LabeledContent(
                    AppLocalization.string("material.compare.spreadRate"),
                    value: "\(NSDecimalNumber(decimal: spread).stringValue)%"
                )
                .monospacedDigit()
                .foregroundStyle(spread >= 10 ? Color.appWarning : .primary)
            }
        }
    }

    private var trendChartSection: some View {
        Section(AppLocalization.string("material.compare.trendSection")) {
            Chart(trendPoints) { point in
                LineMark(
                    x: .value(AppLocalization.string("material.compare.axisTime"), point.order),
                    y: .value(AppLocalization.string("单价"), point.price)
                )
                .foregroundStyle(by: .value(AppLocalization.string("供应商"), point.supplier))
                PointMark(
                    x: .value(AppLocalization.string("material.compare.axisTime"), point.order),
                    y: .value(AppLocalization.string("单价"), point.price)
                )
                .foregroundStyle(by: .value(AppLocalization.string("供应商"), point.supplier))
            }
            .frame(height: 190)
            .chartXAxis(.hidden)
        }
    }

    private var supplierRankingSection: some View {
        Section(AppLocalization.string("material.compare.rankingSection")) {
            ForEach(group.supplierRankings) { supplier in
                let isLowest = supplier.id == group.lowestSupplier?.id && group.supplierCount > 1
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(supplier.supplierName)
                            .font(.subheadline.weight(.semibold))
                        if isLowest {
                            StatusChip(text: AppLocalization.string("material.compare.lowestTag"), tone: .success, compact: true)
                        }
                        Spacer()
                        Text(AppPrivacyMask.displayMoney(supplier.latestPrice))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(isLowest ? Color.appSuccess : Color.appPrimaryAction)
                    }
                    HStack(spacing: AppSpacing.tight) {
                        Text(String(
                            format: AppLocalization.string("material.compare.quoteCountFormat"),
                            Int64(supplier.observationCount)
                        ))
                        if let savings = supplier.savingsVsHighest {
                            Text(String(
                                format: AppLocalization.string("material.compare.savingsFormat"),
                                AppPrivacyMask.displayMoney(savings)
                            ))
                            .foregroundStyle(Color.appSuccess)
                        }
                        if !supplier.latestDateLabel.isEmpty {
                            Text("· \(supplier.latestDateLabel)")
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                    if let phone = matchingSupplierPhone(for: supplier.supplierName), !phone.isEmpty {
                        let dial = ContactPhone.dialString(phone)
                        if !dial.isEmpty, let telURL = URL(string: "tel:\(dial)") {
                            Link(destination: telURL) {
                                Label(
                                    String(format: AppLocalization.string("material.compare.supplierPhoneFormat"), phone),
                                    systemImage: "phone.fill"
                                )
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(Color.appSuccess)
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(AppLocalization.string("contact.action.call"))
                        } else {
                            Text(String(format: AppLocalization.string("material.compare.supplierPhoneFormat"), phone))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    adoptSupplierButton(supplier, prominent: isLowest)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var historySection: some View {
        Section(AppLocalization.string("material.compare.historySection")) {
            ForEach(group.observations.reversed()) { obs in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(obs.supplierLabel)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(AppPrivacyMask.displayMoney(obs.unitPrice))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    let sourceText = obs.source == .priceLibrary
                        ? AppLocalization.string("材料价格库")
                        : (obs.projectName ?? AppLocalization.string("material.compare.projectSource"))
                    Text([sourceText, obs.dateLabel, obs.brand, obs.specification].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func adoptMaterialSheet(for supplier: MaterialSupplierQuoteSummary) -> some View {
        AppBusinessEditForm(
            title: AppLocalization.string("material.compare.adoptSheetTitle"),
            primaryActionTitle: AppLocalization.string("material.compare.adoptConfirm"),
            isPrimaryActionDisabled: !store.canEditBusinessData || !InputValidator.validate(adoptQty, kind: .quantity, requirement: .requiredPositive).isValid,
            onCancel: { adoptSupplier = nil },
            onPrimaryAction: {
                guard store.canEditBusinessData else { return }
                let qty = NumericInputSupport.quantity(NumericInputSupport.normalizedStorageText(adoptQty, kind: .quantity))
                store.appendMaterialItem(MaterialItem(
                    name: group.name,
                    quantity: qty,
                    unit: group.unit,
                    unitPrice: supplier.latestPrice,
                    specification: supplier.sampleSpecification,
                    brand: supplier.sampleBrand,
                    supplier: supplier.supplierName,
                    purchaseStatus: .notPurchased,
                    arrivalDate: .empty,
                    projectId: targetProjectID
                ))
                store.scheduleSave()
                adoptSupplier = nil
                operationNotice = .info(AppLocalization.string("material.compare.adoptedNotice"))
            }
        ) {
            Form {
                Section(AppLocalization.string("material.compare.adoptInfoSection")) {
                    LabeledContent(AppLocalization.string("材料"), value: "\(group.displayName) (\(group.unit))")
                    LabeledContent(AppLocalization.string("供应商"), value: supplier.supplierName)
                    LabeledContent(AppLocalization.string("单价"), value: AppPrivacyMask.displayMoney(supplier.latestPrice))
                    LabeledContent(AppLocalization.string("数量")) {
                        TextField("1", text: $adoptQty.numericInput(.quantity))
                            .formNumericKeyboard()
                            .multilineTextAlignment(.trailing)
                    }
                    Picker(AppLocalization.string("选择工程"), selection: $targetProjectID) {
                        Text(AppLocalization.string("无归属")).tag(nil as UUID?)
                        ForEach(store.projects) { project in
                            Text(project.name).tag(project.id as UUID?)
                        }
                    }
                }
            }
        }
    }
}

private extension MaterialPriceComparisonDetailView {
    @ViewBuilder
    func adoptSupplierButton(_ supplier: MaterialSupplierQuoteSummary, prominent: Bool) -> some View {
        let label = Label(AppLocalization.string("material.compare.addToProjectButton"), systemImage: "cart.badge.plus")
            .font(.caption.weight(.semibold))
        if prominent {
            Button {
                AppHaptics.impact(.light)
                targetProjectID = store.currentEntryProjectID ?? store.projects.first?.id
                adoptQty = "1"
                adoptSupplier = supplier
            } label: {
                label
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button {
                AppHaptics.impact(.light)
                targetProjectID = store.currentEntryProjectID ?? store.projects.first?.id
                adoptQty = "1"
                adoptSupplier = supplier
            } label: {
                label
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    func matchingSupplierPhone(for name: String) -> String? {
        materialLibraryStore.supplierProfiles
            .first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }?
            .phone
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
