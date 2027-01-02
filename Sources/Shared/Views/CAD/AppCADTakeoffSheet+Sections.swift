import SwiftUI

extension AppCADTakeoffSheet {
    var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    metricPill(
                        title: AppLocalization.string("cad_takeoff_total_length"),
                        value: String(format: "%.2f m", report.totalLengthMeters)
                    )
                    metricPill(
                        title: AppLocalization.string("cad_takeoff_total_area"),
                        value: String(format: "%.2f m²", report.totalAreaSquareMeters)
                    )
                }
                HStack {
                    Text(String(
                        format: AppLocalization.string("cad_takeoff_counts_summary"),
                        Int64(report.layerSummaries.count),
                        Int64(report.totalEntityCount),
                        Int64(report.totalBlockInstances)
                    ))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                Picker("", selection: $selectedMetric) {
                    ForEach(CADTakeoffMetric.allCases, id: \.self) { metric in
                        Text(metric.localizedTitle).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                if report.isZoneFiltered || report.duplicateCount > 0 {
                    HStack(spacing: 8) {
                        if report.isZoneFiltered {
                            Label(AppLocalization.string("已按当前测区筛选"), systemImage: "crop")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.appPrimaryAction)
                        }
                        if report.duplicateCount > 0 {
                            Label(String(format: AppLocalization.string("已去重 %lld 条重复线段"), Int64(report.duplicateCount)), systemImage: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Menu {
                        ForEach(SortMode.allCases, id: \.self) { mode in
                            Button {
                                sortMode = mode
                            } label: {
                                if sortMode == mode {
                                    Label(mode.title, systemImage: "checkmark")
                                } else {
                                    Text(mode.title)
                                }
                            }
                        }
                    } label: {
                        Label(sortMode.title, systemImage: "arrow.up.arrow.down")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button {
                        includeBothMetrics.toggle()
                    } label: {
                        Label(
                            AppLocalization.string("长度+面积"),
                            systemImage: includeBothMetrics ? "checkmark.circle.fill" : "circle"
                        )
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(includeBothMetrics ? Color.appPrimaryAction : .secondary)
                    Spacer()
                    let eligible = eligibleFilteredIDs
                    if !eligible.isEmpty {
                        let allSelected = eligible.isSubset(of: selectedLayerIDs)
                        Button(AppLocalization.string(allSelected ? "取消全选" : "全选")) {
                            if allSelected {
                                selectedLayerIDs.subtract(eligible)
                            } else {
                                selectedLayerIDs.formUnion(eligible)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }

    private func metricPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    var layerListSection: some View {
        if filteredLayers.isEmpty {
            ContentUnavailableView(
                AppLocalization.string("cad_takeoff_empty"),
                systemImage: "tablecells"
            )
        } else {
            Section(AppLocalization.string("cad_takeoff_by_layer")) {
                ForEach(filteredLayers) { row in
                    layerRow(row)
                }
            }
        }
    }

    @ViewBuilder
    var blockSummarySection: some View {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let blocks = trimmed.isEmpty
            ? report.blockSummaries
            : report.blockSummaries.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
        if !blocks.isEmpty {
            Section(AppLocalization.string("图块计数")) {
                ForEach(blocks.prefix(40)) { block in
                    let isSelected = selectedBlockNames.contains(block.name)
                    HStack(spacing: 10) {
                        Button {
                            if isSelected {
                                selectedBlockNames.remove(block.name)
                            } else {
                                selectedBlockNames.insert(block.name)
                            }
                        } label: {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.appPrimaryAction : .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(block.name)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])

                        Button {
                            onHighlightBlock(block.name)
                            dismiss()
                        } label: {
                            HStack {
                                Text(block.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(block.count)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "scope")
                                    .font(.caption2)
                                    .foregroundStyle(Color.appPrimaryAction)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func layerRow(_ row: CADLayerTakeoffSummary) -> some View {
        let isSelected = selectedLayerIDs.contains(row.id)
        let eligible = isEligible(row)
        return HStack(spacing: 10) {
            Button {
                if isSelected {
                    selectedLayerIDs.remove(row.id)
                } else {
                    selectedLayerIDs.insert(row.id)
                }
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.appPrimaryAction : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(!eligible)
            .accessibilityLabel(row.layerName)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Circle()
                .fill(row.displayColor(isDarkBackground: isDarkBackground))
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.layerName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(rowDetailText(row))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                onFadeFocusLayer(row.id)
                dismiss()
            } label: {
                Image(systemName: "scope")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityLabel(AppLocalization.string("cad_inspector_fade_others"))
        }
    }

    private func rowDetailText(_ row: CADLayerTakeoffSummary) -> String {
        var parts: [String] = []
        if row.totalLengthMeters > 0.001 {
            parts.append(String(format: "%.2f m", row.totalLengthMeters))
        }
        if row.totalAreaSquareMeters > 0.001 {
            parts.append(String(format: "%.2f m²", row.totalAreaSquareMeters))
        }
        parts.append(String(format: AppLocalization.string("cad_takeoff_entity_count"), Int64(row.entityCount)))
        if row.blockCount > 0 {
            parts.append(String(format: AppLocalization.string("cad_block_instance_count"), Int64(row.blockCount)))
        }
        return parts.joined(separator: " · ")
    }
}
