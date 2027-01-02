import SwiftUI
import Foundation

private struct ExportSidebarPanelModifier: ViewModifier {
    func body(content: Content) -> some View {
        AppPanel(
            tone: .grouped,
            cornerRadius: 12,
            padding: 12,
            stroke: Color.appStrokeSecondary.opacity(0.45)
        ) {
            content
        }
    }
}

extension ExportView {
    var previewResult: FilteredExportResult? {
        cachedPreview?.filter == snapshotFilter ? cachedPreview : nil
    }

    var selectedProjectName: String {
        guard let filterProjectId,
              let project = store.projects.first(where: { $0.id == filterProjectId }) else {
            return AppLocalization.string("全部项目")
        }
        return project.name
    }

    var exportRangeSummary: String {
        if enableDateFilter {
            let start = formatDataSafetyDate(min(filterStart, filterEnd))
            let end = formatDataSafetyDate(max(filterStart, filterEnd))
            return "\(selectedProjectName) · \(start) - \(end)"
        }
        return selectedProjectName
    }

    var enabledExportModuleCount: Int {
        options.selectedModuleCount
    }

    var exportStatusItems: [DataSafetyStatusItem] {
        var items: [DataSafetyStatusItem] = [
            DataSafetyStatusItem(
                title: AppLocalization.string("当前范围"),
                value: exportRangeSummary,
                tone: .primary
            ),
            DataSafetyStatusItem(
                title: AppLocalization.string("导出内容"),
                value: String(format: AppLocalization.string("%lld 个模块"), Int64(enabledExportModuleCount)),
                tone: enabledExportModuleCount == 0 ? .warning : .doc
            ),
            DataSafetyStatusItem(
                title: AppLocalization.string("输出文件"),
                value: previewFilename,
                tone: .neutral
            ),
        ]

        if enableDateFilter, let previewResult {
            items.append(
                DataSafetyStatusItem(
                    title: AppLocalization.string("日期格式异常"),
                    value: String(format: AppLocalization.string("%lld 条"), Int64(previewResult.invalidDateCount)),
                    tone: previewResult.invalidDateCount == 0 ? .success : .warning
                )
            )
        }

        return items
    }

    var usesWideLayout: Bool {
        horizontalSizeClass == .regular
    }

    var exportSurface: some View {
        Group {
            if usesWideLayout {
                HStack(alignment: .top, spacing: 14) {
                    exportSidebar
                        .frame(minWidth: 280, maxWidth: 340)
                    exportDetail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Form {
                    DataManagementMobileScrollProbeRow(onOffsetChange: onMobileScrollOffsetChange)
                    exportFormatSection
                    exportContentSection
                    exportScopeSection
                    exportPreviewSection
                    exportButtonSection
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: bottomContentInset)
                }
            }
        }
        .task(id: snapshotFilter) {
            await refreshPreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: OperationAuditLog.didChange).receive(on: RunLoop.main)) { _ in
            if effectiveIncludeOperationAuditLogs { auditRevision = UUID() }
        }
        .onDisappear {
            exportBuildTask?.cancel()
            exportBuildTask = nil
        }
        .fileExporter(
            isPresented: $showExporter,
            document: ExportDocument(data: payload?.data ?? Data()),
            contentType: payload?.contentType ?? .data,
            defaultFilename: payload?.defaultFilename ?? "\(AppBrand.exportFilePrefix)_\(AppLocalization.string("导出"))"
        ) { result in
            let outcome = ExportCompletionHandler.evaluate(result, source: "ExportView")
            switch outcome {
            case .succeeded:
                AppHaptics.success()
                AppReviewPrompter.shared.recordCompletedMilestone(.documentExport)
            case .cancelled:
                break
            case .invalidFile:
                presentExportError(AppLocalization.string("导出文件为空或写入不完整，请重试。"))
            case .failed(let message):
                presentExportError("\(AppLocalization.string("导出失败"))：\(message)")
            }
        }
    }

    var body: some View {
        Group {
            if showsNavigationTitle {
                exportSurface
                    .navigationTitle(AppLocalization.string("数据安全中心"))
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                exportSurface
            }
        }
        .alert(AppLocalization.string("导出失败"), isPresented: $showExportErrorAlert) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(exportErrorMessage)
        }
    }

    var exportSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(AppLocalization.string("导出交付"), systemImage: "square.and.arrow.up")
                        .font(.headline)
                    Text(AppLocalization.string("从安全中心筛选交付范围、格式和字段，再生成导出文件。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(ExportSidebarPanelModifier())

                exportFormatSection
                exportContentSection
            }
            .padding(.vertical, 2)
            .background(alignment: .top) {
                if onMobileScrollOffsetChange != nil {
                    DataManagementMobileScrollProbeRow(onOffsetChange: onMobileScrollOffsetChange)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: bottomContentInset)
        }
    }

    var exportDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DataSafetyStatusStrip(items: exportStatusItems)
                exportScopeSection
                exportPreviewSection
                exportButtonSection
            }
            .padding(4)
            .background(alignment: .top) {
                if onMobileScrollOffsetChange != nil {
                    DataManagementMobileScrollProbeRow(onOffsetChange: onMobileScrollOffsetChange)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: bottomContentInset)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    func iPadPanel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ExportSidebarPanelModifier())
    }

    var exportFormatSection: some View {
        Group {
            if usesWideLayout {
                iPadPanel(AppLocalization.string("1. 选择格式")) {
                    exportFormatContent
                }
            } else {
                Section(AppLocalization.string("导出格式")) {
                    exportFormatContent
                }
            }
        }
    }

    var exportContentSection: some View {
        Group {
            if usesWideLayout {
                iPadPanel(AppLocalization.string("2. 选择内容")) {
                    exportContentRows
                }
            } else {
                Section(AppLocalization.string("导出内容")) {
                    exportContentRows
                }
            }
        }
    }

    var exportScopeSection: some View {
        Group {
            if usesWideLayout {
                iPadPanel(AppLocalization.string("3. 选择范围")) {
                    exportScopeRows
                }
            } else {
                Section(AppLocalization.string("导出范围")) {
                    exportScopeRows
                }
            }
        }
    }

    var exportPreviewSection: some View {
        Group {
            if usesWideLayout {
                iPadPanel(AppLocalization.string("4. 预览输出")) {
                    exportPreviewRows
                }
            } else {
                Section(AppLocalization.string("格式预览")) {
                    exportPreviewRows
                }
            }
        }
    }

    var exportButtonSection: some View {
        Group {
            if usesWideLayout {
                iPadPanel(AppLocalization.string("5. 生成交付文件")) {
                    exportButtonRow
                }
            } else {
                Section {
                    exportButtonRow
                }
            }
        }
    }

    @ViewBuilder
    var exportFormatContent: some View {
        Picker(AppLocalization.string("格式"), selection: $exportFormat) {
            ForEach(ExportFormat.allCases, id: \.self) { f in
                Text(f.displayName).tag(f)
            }
        }
        .pickerStyle(.segmented)

        Picker(AppLocalization.string("金额显示"), selection: $currencyDisplayModeRaw) {
            ForEach(ExportCurrencyDisplayMode.allCases) { mode in
                Text(mode.displayName).tag(mode.rawValue)
            }
        }

        Text(
            String(
                format: AppLocalization.string("预览：%@。CSV 会同时保留 amount_raw 数字列，amount_display 按这里显示。"),
                currencyDisplayMode.format(decimal: 1234.5)
            )
        )
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    var exportContentRows: some View {
        Group {
            HStack(spacing: 10) {
                Button(AppLocalization.string("全选")) { setAllExportModules(enabled: true) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(AppLocalization.string("清空")) { setAllExportModules(enabled: false) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
                Text(String(format: AppLocalization.string("%lld 个模块"), Int64(enabledExportModuleCount)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if exportFormat == .xlsx {
                Toggle(AppLocalization.string("项目概况（含客户、地址和合同金额）"), isOn: $includeProjectOverview)
                    .accessibilityIdentifier("export-project-overview")
            }
            Toggle(AppLocalization.string("材料清单"), isOn: $includeMaterials)
            Toggle(AppLocalization.string("报价明细"), isOn: $includeQuotes)
            Toggle(AppLocalization.string("人工记录"), isOn: $includeLabor)
            Toggle(AppLocalization.string("施工日志"), isOn: $includeDailyLogs)
            Toggle(AppLocalization.string("施工进度"), isOn: $includeProgress)
            Toggle(AppLocalization.string("现场待办"), isOn: $includeTodos)
            Toggle(AppLocalization.string("项目财务流水"), isOn: $includeProjectFinance)
            Toggle(AppLocalization.string("项目票据资料"), isOn: $includeProjectDocuments)
            Toggle(AppLocalization.string("项目联系人"), isOn: $includeProjectContacts)
            Toggle(AppLocalization.string("图纸索引"), isOn: $includeProjectDrawings)
            Toggle(AppLocalization.string("仓库流水"), isOn: $includeWarehouseMovements)
            Toggle(AppLocalization.string("随手记"), isOn: $includeQuickNotes)
            Toggle(AppLocalization.string("操作审计日志"), isOn: Binding(
                get: { effectiveIncludeOperationAuditLogs },
                set: { includeOperationAuditLogs = $0 }
            ))
            .disabled(filterProjectId != nil)
            if filterProjectId != nil {
                Text(AppLocalization.string("操作审计日志不区分项目，仅支持在“全部项目”范围导出。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if effectiveIncludeOperationAuditLogs {
                Text(AppLocalization.string("审计日志仅随本次数据导出写入文件，不会进入默认备份。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var exportScopeRows: some View {
        Group {
            Picker(AppLocalization.string("项目"), selection: $filterProjectId) {
                Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                ForEach(store.projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
            Toggle(AppLocalization.string("启用日期范围"), isOn: $enableDateFilter)
            if enableDateFilter {
                DatePicker(AppLocalization.string("开始"), selection: $filterStart, in: ...filterEnd, displayedComponents: .date)
                DatePicker(AppLocalization.string("结束"), selection: $filterEnd, in: filterStart..., displayedComponents: .date)
            }
        }
    }

    var exportButtonRow: some View {
        Button {
            buildExport()
        } label: {
            if exportBuildTask != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(AppLocalization.string("export.status.generating"))
                }
                .frame(maxWidth: .infinity)
            } else {
                Label(AppLocalization.string("导出文件"), systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.appProminent())
        .disabled(!hasSelectedContent || exportBuildTask != nil || previewResult == nil)
    }
}
