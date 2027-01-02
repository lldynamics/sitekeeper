import SwiftUI

extension ProjectDetailContainer {
    private var fieldActionsEnabled: Bool {
        store.canEditBusinessData && drawingWork.task == nil && !exportState.isExportingProjectPackage
    }

    func projectFieldActionBar(project: Project) -> some View {
        ProjectFieldActionBar(projectName: project.name) { action in
            routeState.openFieldAction(
                action, projectID: project.id, liveProjectID: self.project?.id, canEdit: fieldActionsEnabled
            )
        }
        .disabled(!fieldActionsEnabled)
    }

    var projectAddMenu: some View {
        Menu {
            Button {
                routeState.presentation = .quickAdd(.log)
            } label: {
                Label(AppLocalization.string("写施工日志"), systemImage: "book.pages.fill")
            }
            Button {
                routeState.presentation = .addFinancial
            } label: {
                Label(AppLocalization.string("新增账目"), systemImage: AppSymbol.receiptFilled)
            }
            Button {
                routeState.presentation = .batchReceiptOCR
            } label: {
                Label(AppLocalization.string("finance.batchOCR.entryTitle"), systemImage: "doc.viewfinder.fill")
            }
            Button {
                routeState.presentation = .quickAdd(.material)
            } label: {
                Label(AppLocalization.string("新增材料"), systemImage: "shippingbox.fill")
            }
            Button {
                routeState.presentation = .quickAdd(.quote)
            } label: {
                Label(AppLocalization.string("新增报价"), systemImage: "doc.text.fill")
            }
            Button {
                routeState.presentation = .quickAdd(.labor)
            } label: {
                Label(AppLocalization.string("新增人工记录"), systemImage: "person.2.fill")
            }
            Button {
                routeState.presentation = .addContact
            } label: {
                Label(AppLocalization.string("新增联系人"), systemImage: "person.crop.circle.badge.plus")
            }
        } label: {
            Label(AppLocalization.string("新增记录"), systemImage: "plus.circle.fill")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(AppLocalization.string("新增记录"))
        .accessibilityIdentifier("project-detail-add-menu")
    }

    func projectMoreMenu(project: Project, snapshot: ProjectDetailSnapshot) -> some View {
        Menu {
            Button {
                openTodoFilterFromMetric()
            } label: {
                Label(AppLocalization.string("处理待办"), systemImage: "checklist.checked")
            }
            Button {
                routeState.presentation = .editProject(ProjectEditDraft(project: project, progressTasks: snapshot.relatedProgress))
            } label: {
                Label(AppLocalization.string("编辑项目资料"), systemImage: "square.and.pencil")
            }

            Divider()

            Button {
                routeState.documentScanCategory = nil
                routeState.presentation = .documentScanSetup
            } label: {
                Label(AppLocalization.string("扫描项目资料"), systemImage: "doc.viewfinder.fill")
            }
            Button {
                assetState.showDrawingImporter = true
            } label: {
                Label(AppLocalization.string("导入图纸原件"), systemImage: "square.on.square.squareshape.controlhandles")
            }

            Divider()

            projectDeliveryActions(project: project, snapshot: snapshot)
        } label: {
            Label(AppLocalization.string("更多操作"), systemImage: "ellipsis.circle")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(AppLocalization.string("更多操作"))
        .accessibilityIdentifier("project-detail-more-menu")
    }

    @ViewBuilder
    private func projectDeliveryActions(project: Project, snapshot: ProjectDetailSnapshot) -> some View {
        Button { showsClientSetup = true } label: {
            Label(AppLocalization.string("client.title"), systemImage: "person.crop.rectangle")
        }
        .accessibilityIdentifier("project-client-mode")

        NavigationLink { ProjectFieldWorkflowView(project: project) } label: {
            Label(AppLocalization.string("现场汇报与核对"), systemImage: "doc.text.magnifyingglass")
        }
        .accessibilityIdentifier("project-detail-field-workflow")

        Button {
            routeState.presentation = .deliveryGuide
        } label: {
            Label(AppLocalization.string("打开交付向导"), systemImage: "checklist.checked")
        }
        Button {
            requestExportProjectPackage(project, snapshot: snapshot)
        } label: {
            Label(AppLocalization.string("导出交付包"), systemImage: "archivebox.fill")
        }
        Button {
            exportProjectHandoffPackage(project)
        } label: {
            Label(AppLocalization.string("handoff.export.menuTitle"), systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
        }
        .accessibilityIdentifier("project-detail-export-handoff")
    }
}

private struct ProjectFieldActionBar: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppLockCoordinator.self) private var appLock
    let projectName: String
    let perform: (ProjectFieldAction) -> Void

    private var canAct: Bool { isEnabled && scenePhase == .active && !appLock.blocksContent }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                actions(showIcons: true)
            }
            actions(showIcons: false)
            ScrollView(.horizontal) {
                actions(showIcons: false)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("project-detail-field-actions-scroll")
        }
        .padding(.horizontal, AppSpacing.normal)
        .padding(.vertical, AppSpacing.tight)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .disabled(!canAct)
        .opacity(canAct ? 1 : 0.5)
    }

    private func actions(showIcons: Bool) -> some View {
        ProjectFieldActionLayout {
            ForEach(ProjectFieldAction.allCases, id: \.self) { action in
                Button {
                    guard canAct else { return }
                    perform(action)
                } label: {
                    HStack(spacing: AppSpacing.tight) {
                        if showIcons { Image(systemName: action.symbol) }
                        Text(verbatim: action.title)
                    }
                    .font(.callout.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, AppSpacing.tight)
                    .padding(.vertical, AppSpacing.compact)
                    .frame(minWidth: 44, minHeight: 48)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(action == .log ? Color.appOnPrimaryButton : Color.primary)
                    .background(
                        action == .log ? Color.appPrimaryButtonFill : Color.appPrimarySurface,
                        in: RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.appCard)
                .accessibilityLabel(action.title)
                .accessibilityValue(Text(verbatim: projectName))
                .accessibilityIdentifier("project-detail-field-\(action.rawValue)")
            }
        }
    }
}

// Reserve the full width of each localized label before sharing the spare
// space. Equal-width buttons can clip the longest title at accessibility sizes.
private struct ProjectFieldActionLayout: Layout {
    private let spacing = AppSpacing.tight

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
        let available = proposal.width ?? width
        return CGSize(width: available.isFinite ? max(width, available) : width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let natural = sizeThatFits(proposal: .unspecified, subviews: subviews, cache: &cache)
        let extra = max(0, bounds.width - natural.width) / CGFloat(subviews.count)
        var x = bounds.minX
        for view in subviews {
            let width = view.sizeThatFits(.unspecified).width + extra
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

private extension ProjectFieldAction {
    var title: String {
        switch self {
        case .log: AppLocalization.string("写日志")
        case .finance: AppLocalization.string("记账")
        case .camera: AppLocalization.string("拍照")
        }
    }

    var symbol: String {
        switch self {
        case .log: "book.pages.fill"
        case .finance: AppSymbol.receiptFilled
        case .camera: "camera.fill"
        }
    }
}
