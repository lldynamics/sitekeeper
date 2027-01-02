import Charts
import SwiftUI

struct MaterialPriceComparisonView: View {
    @Environment(DataStore.self) private var store
    @Environment(MaterialLibraryStore.self) private var materialLibraryStore

    @State private var searchText = ""
    @State private var onlyMultiSupplier = false

    private var allGroups: [MaterialPriceComparisonGroup] {
        MaterialPriceComparisonService.buildGroups(
            priceEntries: materialLibraryStore.materialPriceEntries,
            projectMaterials: store.materialItems,
            projects: store.projects,
            onlyMultiSupplier: onlyMultiSupplier
        )
    }

    private var filteredGroups: [MaterialPriceComparisonGroup] {
        let key = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return allGroups }
        return allGroups.filter { group in
            group.displayName.lowercased().contains(key)
                || group.supplierRankings.contains { $0.supplierName.lowercased().contains(key) }
        }
    }

    var body: some View {
        List {
            Section {
                Picker(AppLocalization.string("material.compare.filter"), selection: $onlyMultiSupplier) {
                    Text(AppLocalization.string("material.compare.filterAll")).tag(false)
                    Text(AppLocalization.string("material.compare.filterMulti")).tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("material-compare-filter")

                LabeledContent(
                    AppLocalization.string("material.compare.totalMaterials"),
                    value: String(format: AppLocalization.string("%lld 项"), Int64(filteredGroups.count))
                )
                .monospacedDigit()
                let multiCount = filteredGroups.filter { $0.supplierCount >= 2 }.count
                LabeledContent(
                    AppLocalization.string("material.compare.multiSupplierCount"),
                    value: String(format: AppLocalization.string("%lld 项"), Int64(multiCount))
                )
                .monospacedDigit()
            }

            if filteredGroups.isEmpty {
                Section {
                    ContentUnavailableView(
                        AppLocalization.string("material.compare.emptyTitle"),
                        systemImage: "chart.line.uptrend.xyaxis",
                        description: Text(AppLocalization.string("material.compare.emptyDesc"))
                    )
                }
            } else {
                Section(AppLocalization.string("material.compare.listSection")) {
                    ForEach(filteredGroups) { group in
                        NavigationLink {
                            MaterialPriceComparisonDetailView(group: group)
                        } label: {
                            comparisonRow(group)
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: AppLocalization.string("material.compare.searchPrompt"))
        .navigationTitle(AppLocalization.string("material.compare.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func comparisonRow(_ group: MaterialPriceComparisonGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(group.displayName) (\(group.unit))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let spread = group.spreadPercent, !AppPrivacyMask.isEnabledForDisplay {
                    let text = String(
                        format: AppLocalization.string("material.compare.spreadBadgeFormat"),
                        NSDecimalNumber(decimal: spread).stringValue
                    )
                    StatusChip(text: text, tone: spread >= 10 ? .warning : .neutral, compact: true)
                }
            }
            HStack(spacing: AppSpacing.tight) {
                Text(String(
                    format: AppLocalization.string("material.compare.rangeFormat"),
                    AppPrivacyMask.displayMoney(group.minPrice),
                    AppPrivacyMask.displayMoney(group.maxPrice)
                ))
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Color.appPrimaryAction)
                Spacer()
                Text(String(
                    format: AppLocalization.string("material.compare.supplierCountFormat"),
                    Int64(group.supplierCount)
                ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            if let lowest = group.lowestSupplier {
                Text(String(
                    format: AppLocalization.string("material.compare.lowestSupplierFormat"),
                    lowest.supplierName,
                    AppPrivacyMask.displayMoney(lowest.latestPrice)
                ))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
