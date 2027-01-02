import CoreSpotlight
import SwiftUI

struct RootView: View {
    @Environment(DataStore.self) var store
    @Environment(\.scenePhase) var scenePhase
    @State var selectedTab: Tab = .dashboard
    @AppStorage(UserPreferenceKeys.appTheme) private var appTheme = AppTheme.warmAmber.rawValue
    @AppStorage(UserPreferenceKeys.appearanceMode) private var appearanceMode = AppAppearanceMode.system.rawValue
    @AppStorage(UserPreferenceKeys.fieldLargeText) private var fieldLargeText = false
    @AppStorage(UserPreferenceKeys.didCompleteOnboarding) var didCompleteOnboarding = false
    @AppStorage(UserPreferenceKeys.completedOnboardingVersion) var completedOnboardingVersion = 0
    @AppStorage(UserPreferenceKeys.languageCode) private var languageCode = AppLanguage.chinese.rawValue
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var privacyMaskAmountsEnabled = false
    @AppStorage(UserPreferenceKeys.appLockBiometricEnabled) var appLockBiometricEnabled = false
    @State var appLock = AppLockCoordinator(
        isEnabled: UserPreferencesStore.shared.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false)
    )
    @State private var isAppLockWindowActive = false
    @AppStorage(UserPreferenceKeys.clientSession) var clientSession = ""
    @State var showOnboarding = false
    enum Presentation: Identifiable {
        case restore
        case widget(WidgetDeepLinkDestination)
        case shortcut(SitekeeperQuickAction)
        case incomingFile(StagedIncomingFile)

        var id: String {
            switch self {
            case .restore: "restore"
            case .widget(let destination): "widget-\(destination.id)"
            case .shortcut(let action): "shortcut-\(action.rawValue)"
            case .incomingFile(let file): "incoming-\(file.id.uuidString)"
            }
        }
    }

    @State var pendingDeepLinkURL: URL?
    @State var pendingStagedFile: StagedIncomingFile?
    @State var presentedStagedFile: StagedIncomingFile?
    @State var archiveNotice: OperationToastNotice?
    @State var stagingToken: UUID?
    @State var presentedSheet: Presentation?
    @State private var projectComposerOpenToken = 0
    @State private var consumedProjectComposerOpenToken = 0

    let currentOnboardingVersion = 1

    var skipOnboardingForUITests: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uitest-skip-onboarding")
            || ProcessInfo.processInfo.environment["UITEST_SKIP_ONBOARDING"] == "1"
#else
        false
#endif
    }

    private var preferredAppearance: ColorScheme? {
        switch StringEnumFallback.value(appearanceMode, default: AppAppearanceMode.system) {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    private var preferredLocale: Locale {
        StringEnumFallback.value(languageCode, default: AppLanguage.chinese).preferredLocale
    }

    private var activeTintColor: Color {
        StringEnumFallback.value(appTheme, default: AppTheme.warmAmber).palette.primaryText
    }

    // A resize must not replace the entire navigation tree and dismiss editors.
    // NavigationSplitView handles compact collapse without replacing its content.
    @State private var usesPadSplitShell = UIDevice.current.userInterfaceIdiom == .pad

    private var pendingProjectComposerOpenToken: Int {
        projectComposerOpenToken == consumedProjectComposerOpenToken ? 0 : projectComposerOpenToken
    }
}

extension RootView {
    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            if !clientSession.isEmpty {
                ClientPresentationView(session: $clientSession)
                    .disabled(appLock.blocksContent)
                    .accessibilityHidden(appLock.blocksContent)
            } else {
                mainContentShell
                    .disabled(!store.canEditBusinessData || appLock.blocksContent)
                    .allowsHitTesting(!showOnboarding && store.canEditBusinessData && !appLock.blocksContent)
                    .accessibilityHidden(showOnboarding || !store.canEditBusinessData || appLock.blocksContent)
            }
            if clientSession.isEmpty && !store.canEditBusinessData {
                StoreAvailabilityOverlay(
                    failed: store.loadState == .failed,
                    onRetry: { store.loadAsync() },
                    onRestore: { presentedSheet = .restore }
                )
                .accessibilityHidden(appLock.blocksContent)
            }

            if stagingToken != nil && !appLock.blocksContent && clientSession.isEmpty {
                ProgressView(AppLocalization.string("正在准备文件…"))
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            if clientSession.isEmpty && showOnboarding {
                FirstLaunchOnboardingView(
                    onCreateProject: {
                        selectedTab = .records
                        projectComposerOpenToken += 1
                    },
                    onImportBackup: {
                        Task { @MainActor in
                            presentedSheet = .restore
                        }
                    },
                    onSkip: finishOnboarding
                )
                .background(Color(.systemBackground))
                .ignoresSafeArea()
                .accessibilityHidden(appLock.blocksContent)
            }

            if appLock.blocksContent && !isAppLockWindowActive {
                AppLockOverlayContentView(
                    isLocked: appLock.isLocked,
                    errorMessage: appLock.errorMessage,
                    isAuthenticating: appLock.isAuthenticating,
                    unlockIconSystemName: appLock.unlockIconSystemName,
                    onUnlock: { appLock.authenticate(userInitiated: true) }
                )
            }
        }
        .background {
            AppLockWindowPresenter(
                appLock: appLock,
                isVisible: appLock.blocksContent,
                tint: activeTintColor,
                preferredColorScheme: preferredAppearance,
                preferredLocale: preferredLocale,
                onOverlayWindowStateChange: { isAppLockWindowActive = $0 }
            )
            .frame(width: 0, height: 0)
            RootStoreObserverBridge(
                onSpotlightDataChanged: {
                    if store.canEditBusinessData {
                        syncSpotlightIndex(immediate: false)
                    }
                },
                onHasBusinessDataChanged: { hasBusinessData in
                    if hasBusinessData, showOnboarding {
                        finishOnboarding()
                    }
                    refreshOnboardingState()
                }
            )
            .frame(width: 0, height: 0)
        }
        .tint(activeTintColor)
        .preferredColorScheme(preferredAppearance)
        .environment(\.locale, preferredLocale)
        .environment(appLock)
        .alert(AppLocalization.string("数据读写异常"), isPresented: persistenceErrorBinding) {
            Button(AppLocalization.string("知道了"), role: .cancel) {
                store.persistenceErrorMessage = nil
            }
        } message: {
            Text(store.persistenceErrorMessage ?? "")
        }
        .operationToast(notice: $archiveNotice)
        .sheet(item: $presentedSheet, onDismiss: {
            // A picker can temporarily cover the form. Release its file only when the sheet closes.
            if let file = presentedStagedFile {
                presentedStagedFile = nil
                IncomingExternalFileService.cleanupStagedFile(file)
            }
            if showOnboarding && store.hasAnyBusinessData { finishOnboarding() }
            flushPendingRoutesIfReady()
        }, content: routeSheet)
        .onAppear {
            migrateOnboardingVersionIfNeeded()
            refreshOnboardingState()
            CloudAutoBackupScheduler.lockCoordinator = appLock
            appLock.syncEnabled(appLockBiometricEnabled)
            appLock.handleInitialAppear()
            let requiresPrivacyRefresh = appLockBiometricEnabled || !clientSession.isEmpty
            if requiresPrivacyRefresh { store.publishWidgetData() }
            syncSpotlightIndex(immediate: requiresPrivacyRefresh || !store.canEditBusinessData)
            if store.canEditBusinessData {
                flushPendingRoutesIfReady()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sitekeeperQuickActionRequested)) { notification in
            let consumed = SitekeeperQuickActionBridge.shared.consumePending()
            let action = consumed ?? (notification.object as? String).flatMap(SitekeeperQuickAction.init(rawValue:))
            if let action {
                handleQuickAction(action)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            appLock.handleScenePhaseChange(phase)
            if phase == .active {
                if appLockBiometricEnabled || !clientSession.isEmpty { syncSpotlightIndex(immediate: true) }
                flushPendingRoutesIfReady()
            }
        }
        .onChange(of: clientSession) { _, token in
            if !token.isEmpty {
                presentedSheet = nil
                pendingDeepLinkURL = nil
                stagingToken = nil
                archiveNotice = nil
                if let pendingStagedFile {
                    IncomingExternalFileService.cleanupStagedFile(pendingStagedFile)
                    self.pendingStagedFile = nil
                }
            }
            store.publishWidgetData()
            syncSpotlightIndex(immediate: true)
        }
        .onChange(of: privacyMaskAmountsEnabled) { _, _ in
            AppPrivacyMaskObserver.shared.notifyChanged()
        }
        .onChange(of: appLockBiometricEnabled) { _, enabled in
            appLock.syncEnabled(enabled)
            Task { @MainActor in
                await DueReminderNotificationScheduler.shared.refreshIfEnabled(snapshot: DueReminderSnapshot(store: store))
            }
            store.publishWidgetData()
            if store.canEditBusinessData || enabled {
                syncSpotlightIndex(immediate: true)
            }
            if !enabled {
                flushPendingRoutesIfReady()
            }
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if !isLocked {
                flushPendingRoutesIfReady()
            }
        }
        .onChange(of: appLock.isPrivacyCoverActive) { _, covered in
            guard !covered, !appLock.isLocked, appLockBiometricEnabled else { return }
            flushPendingRoutesIfReady()
            Task {
#if DEBUG
                guard !UITestLaunchConfig.isUITestSession else { return }
#endif
                await CloudAutoBackupScheduler.shared.triggerIfNeeded(store: store)
                await IncrementalAutoBackupScheduler.shared.triggerIfNeeded(store: store)
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  let url = SitekeeperSpotlightIndexer.deepLinkURL(for: identifier) else { return }
            handleIncomingURL(url)
        }
        .onChange(of: store.canEditBusinessData) { _, canEdit in
            refreshOnboardingState()
            syncSpotlightIndex(immediate: true)
            if canEdit {
                flushPendingRoutesIfReady()
            }
        }
        .onOpenURL(perform: handleIncomingURL)
        // A minimum leaves larger system and accessibility sizes intact.
        .dynamicTypeSize((fieldLargeText ? DynamicTypeSize.xxLarge : .xSmall)...)
    }
}

/// Isolates high-frequency store mutation observers from `RootView.body` so edits
/// to unrelated collections never invalidate the entire root view hierarchy.
private struct RootStoreObserverBridge: View {
    @Environment(DataStore.self) private var store
    let onSpotlightDataChanged: () -> Void
    let onHasBusinessDataChanged: (Bool) -> Void

    private struct SpotlightSignature: Equatable {
        let projects: UInt64
        let drawings: UInt64
        let financialRecords: UInt64
    }

    private var spotlightSignature: SpotlightSignature {
        let versions = store.persistenceVersions
        return SpotlightSignature(
            projects: versions["projects", default: 0],
            drawings: versions["projectDrawings", default: 0],
            financialRecords: versions["projectFinancialRecords", default: 0]
        )
    }

    var body: some View {
        Color.clear
            .onChange(of: spotlightSignature) { _, _ in
                onSpotlightDataChanged()
            }
            .onChange(of: store.hasAnyBusinessData) { _, hasBusinessData in
                onHasBusinessDataChanged(hasBusinessData)
            }
    }
}

extension RootView {
    @ViewBuilder
    var mainContentShell: some View {
        if usesPadSplitShell {
            RootPadNavigationShell(
                selectedTab: $selectedTab,
                projectComposerOpenToken: pendingProjectComposerOpenToken,
                onComposerConsumed: consumeProjectComposerRequest
            )
        } else {
            RootPhoneTabShell(
                selectedTab: $selectedTab,
                projectComposerOpenToken: pendingProjectComposerOpenToken,
                onComposerConsumed: consumeProjectComposerRequest
            )
        }
    }

    private func consumeProjectComposerRequest(_ token: Int) {
        guard token == projectComposerOpenToken else { return }
        // Keep the one-time request above all adaptive navigation shells.
        consumedProjectComposerOpenToken = token
    }

    private var persistenceErrorBinding: Binding<Bool> {
        Binding(
            get: { clientSession.isEmpty && store.persistenceErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    store.persistenceErrorMessage = nil
                }
            }
        )
    }

    @ViewBuilder
    func widgetDeepLinkView(for destination: WidgetDeepLinkDestination) -> some View {
        switch destination {
        case .todos:
            SiteTodoView()
                .navigationTitle(AppLocalization.string("现场待办"))
                .navigationBarTitleDisplayMode(.inline)
        case .projects:
            EmptyView()
        case .lowStock:
            MaterialCenterView(initialTab: .warehouse)
        case .missingReceipt:
            ProjectListView(initialOverviewFilter: .missingReceipt)
        case .backupOverdue:
            DataManagementView(initialRoute: .backup)
        case .priceSpike:
            MaterialPriceSpikeDetailView()
        case .drawing(let project, let id):
            ProjectDetailView(projectId: project, initialMode: .assets, focus: .drawing(id))
        case .financialRecord(let project, let id):
            ProjectDetailView(projectId: project, initialMode: .finance, focus: .financialRecord(id))
        case .project(let projectId):
            if store.projects.contains(where: { $0.id == projectId }) {
                ProjectDetailView(projectId: projectId)
            } else {
                ContentUnavailableView(
                    AppLocalization.string("项目不存在"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(AppLocalization.string("该项目可能已被删除或尚未同步到本机。"))
                )
            }
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard clientSession.isEmpty else { return }
        if url.isFileURL {
            handleIncomingFileURL(url)
            return
        }
        if let action = SitekeeperQuickAction(url: url) {
            handleQuickAction(action)
            return
        }
        guard let destination = WidgetDeepLinkDestination(url: url) else { return }
        guard canPresentRoute else {
            pendingDeepLinkURL = url
            return
        }
        switch destination {
        case .projects:
            selectedTab = .records
            return
        case .todos, .priceSpike:
            selectedTab = .dashboard
        case .lowStock:
            selectedTab = .checklist
        case .missingReceipt, .project, .drawing, .financialRecord:
            selectedTab = .records
        case .backupOverdue:
            selectedTab = .profile
        }
        presentedSheet = .widget(destination)
    }
}
