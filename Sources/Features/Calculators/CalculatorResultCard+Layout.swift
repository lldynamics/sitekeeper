import SwiftUI

extension CalculatorResultCard {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(result.primaryStatus.accentBarColor)
                .frame(height: 4)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: AppSpacing.normal) {
                HStack(spacing: AppSpacing.tight) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if let badgeTitle = result.primaryStatus.stampTitle {
                        Text(badgeTitle)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(light: .white, dark: .black))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(result.primaryStatus.accentBarColor)
                            )
                    }
                }

                if let savedMessage {
                    saveSuccessBanner(message: savedMessage)
                }

                if !result.headline.isEmpty {
                    Text(result.headline)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(result.primaryStatus == .normal ? .primary : result.primaryStatus.valueColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let formula = result.formula, !formula.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: AppSpacing.tight) {
                        Text(calculatorLoc("公式"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(formula)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                            .fill(Color.appSubCardBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.small, style: .continuous)
                            .stroke(Color.appEngineeringStroke, lineWidth: 1)
                    )
                }

                CalculatorResultSectionsView(sections: result.sections)

                resultActionBar
            }
            .padding(AppSpacing.relaxed)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.card, style: .continuous)
                .fill(Color.appCardBackground)
        )
        .clipShape(RoundedRectangle(cornerRadius: AppCornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.card, style: .continuous)
                .stroke(result.primaryStatus.cardStrokeColor, lineWidth: 1)
        )
        .onChange(of: copyText) { _, _ in
            savedToHistory = false
            historyRequestID = nil
            savedMessage = nil
        }
        .onChange(of: result.historyDraft) { _, _ in
            historyRequestID = nil
            savedToHistory = false
        }
        .alert(calculatorLoc("保存失败"), isPresented: $showSaveError) {
            Button(calculatorLoc("知道了"), role: .cancel) {}
        } message: {
            Text(saveErrorMessage)
        }
        .sheet(item: $pendingProjectDraft) { request in
            projectDraftConfirmation(request)
        }
        .navigationDestination(item: $activeDestination) { destination in
            ProjectDetailView(
                projectId: destination.projectId,
                initialMode: destination.mode,
                focus: destination.focus
            )
        }
    }

    private var sortedProjects: [Project] {
        store.projects.sorted { lhs, rhs in
            lhs.name.localizedCompare(rhs.name) == .orderedAscending
        }
    }

    private var selectedProject: Project? {
        guard let id = CalculatorProjectSelection.resolve(
            id: selectedProjectId, availableIDs: store.projects.map(\.id)
        ) else { return nil }
        return store.projects.first { $0.id == id }
    }

    private var canUseProjectWorkflow: Bool {
        selectedProject != nil
            && result.primaryStatus != .fail
            && !copyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var additionalSaveMenuContent: some View {
        if sortedProjects.isEmpty {
            Button(calculatorLoc("暂无项目")) {}
                .disabled(true)
        } else if let selectedProject {
            Button {
                saveResultToProjectDocument(selectedProject)
            } label: {
                Label(calculatorLoc("保存到项目资料"), systemImage: "doc.badge.plus")
            }
            Button {
                saveResultToQuickNote(selectedProject)
            } label: {
                Label(calculatorLoc("保存到随手记"), systemImage: "note.text")
            }
        } else {
            Button(calculatorLoc("请选择项目")) {}
                .disabled(true)
        }
    }

    @ViewBuilder
    private var projectPickerMenu: some View {
        if sortedProjects.isEmpty {
            Label(calculatorLoc("暂无项目"), systemImage: "building.2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            Menu {
                ForEach(sortedProjects) { project in
                    Button {
                        selectedProjectId = project.id
                    } label: {
                        if project.id == selectedProject?.id {
                            Label(project.name, systemImage: "checkmark")
                        } else {
                            Text(project.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "building.2")
                    Text(selectedProject?.name ?? calculatorLoc("选择项目")).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appPrimaryAction)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selectedProject == nil ? Color.appPrimarySurfaceSubtle : Color.appCardBackground, in: Capsule())
                .overlay(Capsule().stroke(Color.appPrimaryAction.opacity(0.45), lineWidth: 1))
                .frame(minHeight: 36)
                .contentShape(Capsule())
            }
            .accessibilityLabel(calculatorLoc("选择项目"))
            .accessibilityValue(selectedProject?.name ?? calculatorLoc("请选择项目"))
            .accessibilityIdentifier("calculator-project-picker")
        }
    }

    @ViewBuilder
    private var resultActionBar: some View {
        Divider()
            .overlay(Color.appEngineeringStroke)

        VStack(spacing: AppSpacing.tight) {
            Button {
                saveResultToHistory()
            } label: {
                Label(
                    savedToHistory ? calculatorLoc("已保存到历史记录") : calculatorLoc("保存到历史记录"),
                    systemImage: savedToHistory ? "checkmark.circle.fill" : "clock.badge.checkmark"
                )
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.appProminent())
            .disabled(savedToHistory || historyRequestID != nil || result.primaryStatus == .fail || !store.canEditBusinessData)
            .accessibilityIdentifier("calculator-save-history")

            HStack(spacing: AppSpacing.tight) {
                Button {
                    copyToClipboard()
                } label: {
                    Label(copied ? calculatorLoc("已复制") : calculatorLoc("复制结果"), systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(copied ? Color.appSuccess : Color.appPrimaryAction)
                .accessibilityLabel(copied ? calculatorLoc("已复制结果") : calculatorLoc("复制结果"))
                .accessibilityHint(calculatorLoc("将计算结果复制到剪贴板"))

                NavigationLink {
                    CalculationHistoryView()
                } label: {
                    Label(calculatorLoc("查看历史记录"), systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("calculator-open-history")
            }
        }

        businessWorkflowPanel
    }

    private var businessWorkflowPanel: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            HStack(spacing: AppSpacing.tight) {
                Label(calculatorLoc("项目工作流"), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                projectPickerMenu
                Menu {
                    additionalSaveMenuContent
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.callout.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!canUseProjectWorkflow)
                .accessibilityLabel(calculatorLoc("更多保存"))
                .accessibilityHint(calculatorLoc("保存到项目资料或随手记"))
            }

            if sortedProjects.isEmpty {
                Text(calculatorLoc("先创建项目后，可把结果写入材料、报价、日志和历史。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if selectedProject == nil {
                Text(calculatorLoc("请先选择目标工程。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: AppSpacing.tight),
                    count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
                ),
                alignment: .leading,
                spacing: AppSpacing.tight
            ) {
                workflowActionButton(
                    title: calculatorLoc("加入材料单"),
                    systemImage: "list.bullet.rectangle",
                    accessibilityHint: calculatorLoc("将结果加入当前项目的材料单")
                ) {
                    guard let selectedProject else { return }
                    requestProjectDraft(.materialSheet, project: selectedProject)
                }
                .accessibilityIdentifier("calculator-generate-material")
                workflowActionButton(
                    title: calculatorLoc("生成报价项"),
                    systemImage: "doc.text.fill",
                    accessibilityHint: calculatorLoc("将结果生成当前项目的报价项")
                ) {
                    guard let selectedProject else { return }
                    requestProjectDraft(.quoteItem, project: selectedProject)
                }
                .accessibilityIdentifier("calculator-generate-quote")
                workflowActionButton(
                    title: calculatorLoc("写入施工日志"),
                    systemImage: "text.badge.plus",
                    accessibilityHint: calculatorLoc("将结果写入当前项目的施工日志")
                ) {
                    guard let selectedProject else { return }
                    saveResultToDailyLog(selectedProject)
                }
                workflowActionButton(
                    title: calculatorLoc("绑定项目"),
                    systemImage: "link",
                    accessibilityHint: calculatorLoc("将结果绑定到当前项目的计算历史")
                ) {
                    guard let selectedProject else { return }
                    saveResultToProjectHistory(selectedProject)
                }
            }
            .controlSize(.small)
        }
        .padding(AppSpacing.normal)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .fill(Color.appSubCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                .stroke(Color.appEngineeringStroke, lineWidth: 1)
        )
    }

    private func workflowActionButton(
        title: String,
        systemImage: String,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .tint(Color.appPrimaryAction)
        .disabled(!canUseProjectWorkflow)
        .accessibilityHint(accessibilityHint)
    }

    @ViewBuilder
    private func saveSuccessBanner(message: String) -> some View {
        HStack(spacing: AppSpacing.tight) {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.appSuccess)
                .lineLimit(2)

            Spacer(minLength: 8)

            if let destination = savedDestination {
                Button(destination.actionTitle) {
                    activeDestination = destination
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(Color.appSuccess)
                .accessibilityHint(calculatorLoc("打开保存结果所在的项目页面"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.appSuccessSurfaceSubtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.appStrokeSuccess, lineWidth: 1)
        )
        .transition(.opacity)
    }
}

private extension CalculationResult.ResultStatus {
    var accentBarColor: Color {
        switch self {
        case .normal:
            return .appPrimaryAction
        case .pass:
            return .appSuccess
        case .warning:
            return .appWarning
        case .fail:
            return .appRisk
        }
    }

    var stampTitle: String? {
        switch self {
        case .normal:
            return nil
        case .pass:
            return calculatorLoc("通过")
        case .warning:
            return calculatorLoc("关注")
        case .fail:
            return calculatorLoc("不通过")
        }
    }

    var cardStrokeColor: Color {
        switch self {
        case .normal:
            return .appEngineeringStroke
        case .pass:
            return .appSuccess.opacity(0.45)
        case .warning:
            return .appWarning.opacity(0.50)
        case .fail:
            return .appRisk.opacity(0.55)
        }
    }
}
