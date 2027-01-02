import SwiftUI

enum WidgetDeepLinkDestination: Identifiable, Equatable {
    case todos
    case projects
    case lowStock
    case missingReceipt
    case backupOverdue
    case priceSpike
    case project(UUID)
    case drawing(UUID, UUID)
    case financialRecord(UUID, UUID)

    var id: String {
        switch self {
        case .todos:
            return "todos"
        case .projects:
            return "projects"
        case .lowStock:
            return "low-stock"
        case .missingReceipt:
            return "missing-receipt"
        case .backupOverdue:
            return "backup-overdue"
        case .priceSpike:
            return "price-spike"
        case .drawing(let project, let item): return "drawing-\(project)-\(item)"
        case .financialRecord(let project, let item): return "finance-\(project)-\(item)"
        case .project(let projectId):
            return "project-\(projectId.uuidString)"
        }
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "sitekeeper" else {
            return nil
        }
        let host = url.host?.lowercased() ?? ""
        if host == "project" {
            let candidate = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let projectID = UUID(uuidString: candidate) else {
                return nil
            }
            self = .project(projectID)
            return
        }
        guard host == "widget" else {
            return nil
        }
        self.init(widgetURL: url)
    }

    private init?(widgetURL url: URL) {
        let route = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch route {
        case "todos":
            self = .todos
        case "projects":
            self = .projects
        case "low-stock":
            self = .lowStock
        case "missing-receipt":
            self = .missingReceipt
        case "backup-overdue":
            self = .backupOverdue
        case "price-spike":
            self = .priceSpike
        case "project":
            self.init(projectURL: url)
        default:
            return nil
        }
    }

    private init?(projectURL url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let projectIDText = components.queryItems?.first(where: { $0.name == "id" })?.value,
              let projectID = UUID(uuidString: projectIDText) else {
            return nil
        }
        if let value = components.queryItems?.first(where: { $0.name == "drawing" })?.value,
           let item = UUID(uuidString: value) {
            self = .drawing(projectID, item)
        } else if let value = components.queryItems?.first(where: { $0.name == "finance" })?.value,
                  let item = UUID(uuidString: value) {
            self = .financialRecord(projectID, item)
        } else {
            self = .project(projectID)
        }
    }
}

enum Tab: Hashable, CaseIterable, Identifiable {
    case dashboard
    case records
    case checklist
    case quickNote
    case profile

    var id: Self { self }

    var title: String {
        switch self {
        case .dashboard:
            return AppLocalization.string("工作台")
        case .records:
            return AppLocalization.string("项目")
        case .checklist:
            return AppLocalization.string("工具箱")
        case .quickNote:
            return AppLocalization.string("随手记")
        case .profile:
            return AppLocalization.string("我的")
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard:
            return "house.fill"
        case .records:
            return "building.2.fill"
        case .checklist:
            return "books.vertical.fill"
        case .quickNote:
            return "square.and.pencil"
        case .profile:
            return "person.circle"
        }
    }

    func tabSymbol(selected: Bool) -> String {
        switch self {
        case .dashboard:
            return selected ? "house.fill" : "house"
        case .records:
            return selected ? "building.2.fill" : "building.2"
        case .checklist:
            return selected ? "books.vertical.fill" : "books.vertical"
        case .quickNote:
            return "square.and.pencil"
        case .profile:
            return selected ? "person.circle.fill" : "person.circle"
        }
    }
}

struct FirstLaunchOnboardingView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sample: OnboardingProject?
    @State private var createAfterSample = false
    let onCreateProject: () -> Void
    let onImportBackup: () -> Void
    let onSkip: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                choices
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(AppLocalization.string("首次设置"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $sample, onDismiss: {
                guard createAfterSample else { return }
                createAfterSample = false
                onCreateProject()
            }) { session in
                OnboardingProjectView(sample: session, clear: { sample = nil }, createProject: {
                    createAfterSample = true
                    sample = nil
                })
                .dynamicTypeSize(typeSize)
            }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "building.2.crop.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Color.appPrimaryAction)
                    .accessibilityHidden(true)
                Text("\(AppLocalization.string("欢迎使用")) \(AppLocalization.string("app_brand_display_name"))")
                    .font(.largeTitle.bold())
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AppLocalization.string("focus.prompt")).font(.headline)
                        DashboardFocusPicker().labelsHidden()
                    }
                } else {
                    LabeledContent(AppLocalization.string("focus.prompt")) {
                        DashboardFocusPicker().labelsHidden()
                    }
                }
                OnboardingFocusCardGrid()
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appPrimaryAction)
                    Text(AppLocalization.string("数据默认保存在本机，可随时手动导出完整 ZIP 备份"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .fill(Color.appSubCardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .stroke(Color.appEngineeringStroke, lineWidth: 1)
                )
            }

            VStack(spacing: 12) {
                Button(action: onCreateProject) {
                    actionRow(
                        title: AppLocalization.string("新建项目"),
                        subtitle: AppLocalization.string("从空白开始创建你的第一个工程"),
                        icon: "building.2.fill",
                        isPrimary: true
                    )
                }
                .buttonStyle(.appProminent())
                .accessibilityIdentifier("onboarding-create-project")
                Button {
                    sample = OnboardingProject()
                } label: {
                    actionRow(
                        title: AppLocalization.string("体验示例工程"),
                        subtitle: AppLocalization.string("查看经营看板、日报和图纸，可一键清除"),
                        icon: "building.2.crop.circle",
                        isPrimary: false
                    )
                }
                .buttonStyle(.bordered)
                .tint(Color.appPrimaryAction)
                .accessibilityIdentifier("onboarding-sample-open")
                Button(action: onImportBackup) {
                    actionRow(
                        title: AppLocalization.string("导入备份"),
                        subtitle: AppLocalization.string("从 ZIP 恢复已有项目数据"),
                        icon: "square.and.arrow.down.fill",
                        isPrimary: false
                    )
                }
                .buttonStyle(.bordered)
                Button(AppLocalization.string("稍后设置"), action: onSkip)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("onboarding-skip")
            }
            .buttonBorderShape(.roundedRectangle(radius: AppCornerRadius.medium))
        }
    }

    private func actionRow(title: String, subtitle: String, icon: String, isPrimary: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isPrimary ? Color.appOnPrimaryAction : Color.appPrimaryAction)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(isPrimary ? Color.appOnPrimaryAction : Color.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(isPrimary ? Color.appOnPrimaryAction.opacity(0.85) : Color.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

private struct OnboardingFocusCardGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(UserPreferenceKeys.dashboardFocus) private var focus = DashboardFocus.standard
    @AppStorage(UserPreferenceKeys.dashboardFavorites) private var favorites = ""

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [
            GridItem(.flexible(), spacing: AppSpacing.tight),
            GridItem(.flexible(), spacing: AppSpacing.tight)
        ]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: AppSpacing.tight) {
            ForEach(DashboardFocus.allCases, id: \.rawValue) { choice in
                let isSelected = focus == choice
                Button {
                    focus = choice
                    favorites = ""
                    AppHaptics.impact(.light)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: choice.systemImage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSelected ? Color.appPrimaryAction : Color.secondary)
                            Text(choice.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.appPrimaryAction)
                            }
                        }
                        Text(choice.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .fill(isSelected ? Color.appPrimarySurface : Color.appSubCardBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                            .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: isSelected ? 1.5 : 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(choice.title)，\(choice.subtitle)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("onboarding-focus-card-\(choice.rawValue)")
            }
        }
    }
}
