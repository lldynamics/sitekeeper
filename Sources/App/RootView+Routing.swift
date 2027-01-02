import CoreSpotlight
import SwiftUI

extension RootView {
    var canPresentRoute: Bool {
        clientSession.isEmpty && store.canEditBusinessData && !showOnboarding && presentedSheet == nil &&
            stagingToken == nil && scenePhase == .active && !appLock.blocksContent
    }

    func routedContent<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .disabled(!store.canEditBusinessData || appLock.blocksContent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("关闭")) { presentedSheet = nil }
                }
            }
    }

    func syncSpotlightIndex(immediate: Bool) {
        SitekeeperSpotlightSyncCoordinator.shared.scheduleSync(
            from: store,
            privacyLocked: appLockBiometricEnabled || !clientSession.isEmpty || !store.canEditBusinessData,
            immediate: immediate
        )
    }

    func flushPendingRoutesIfReady() {
        guard canPresentRoute else {
            return
        }
        if let staged = pendingStagedFile {
            pendingStagedFile = nil
            presentedStagedFile = staged
            presentedSheet = .incomingFile(staged)
            return
        }
        if let url = pendingDeepLinkURL {
            pendingDeepLinkURL = nil
            handleIncomingURL(url)
        }
        if let pending = SitekeeperQuickActionBridge.shared.consumePending() {
            handleQuickAction(pending)
        }
    }

    func refreshOnboardingState() {
        guard store.canEditBusinessData else {
            showOnboarding = false
            return
        }
        let needsFirstSetup = !didCompleteOnboarding && !store.hasAnyBusinessData
        let needsVersionGuide = didCompleteOnboarding && completedOnboardingVersion < currentOnboardingVersion
        showOnboarding = !skipOnboardingForUITests && (needsFirstSetup || needsVersionGuide)
    }

    func handleIncomingFileURL(_ url: URL) {
        guard canPresentRoute else {
            pendingDeepLinkURL = url
            return
        }
        let token = UUID()
        let epoch = store.persistenceEpoch
        stagingToken = token
        Task { @MainActor in
            do {
                let staged = try await FileIOTaskRunner.run(priority: .userInitiated) {
                    try IncomingExternalFileService.stageIncomingFile(from: url)
                }
                guard stagingToken == token, clientSession.isEmpty, epoch == store.persistenceEpoch else {
                    IncomingExternalFileService.cleanupStagedFile(staged)
                    if stagingToken == token { stagingToken = nil }
                    return
                }
                pendingStagedFile = staged
            } catch {
                guard stagingToken == token else { return }
                store.persistenceErrorMessage = error.localizedDescription
            }
            stagingToken = nil
            flushPendingRoutesIfReady()
        }
    }

    func handleQuickAction(_ action: SitekeeperQuickAction) {
        guard clientSession.isEmpty else { return }
        guard canPresentRoute else {
            SitekeeperQuickActionBridge.shared.enqueue(action)
            return
        }
        if action == .quickNote {
            selectedTab = .quickNote
            return
        }
        presentedSheet = .shortcut(action)
    }

    @ViewBuilder
    func quickActionDestinationView(for action: SitekeeperQuickAction) -> some View {
        switch action {
        case .newLog:
            DailyLogView(initialProjectId: store.currentEntryProjectID, autoOpenComposer: true)
        case .newTodo:
            SiteTodoView(initialProjectId: store.currentEntryProjectID, autoOpenComposer: true)
        case .watermarkCamera:
            WatermarkCameraToolView(initialProjectId: store.currentEntryProjectID, autoOpenCameraOnAppear: true)
        case .quickNote:
            QuickNoteView(embedsNavigationStack: false)
        case .calculators:
            QuickToolCategoryListView()
        }
    }

    func finishOnboarding() {
        didCompleteOnboarding = true
        completedOnboardingVersion = currentOnboardingVersion
        showOnboarding = false
        flushPendingRoutesIfReady()
    }

    func migrateOnboardingVersionIfNeeded() {
        guard didCompleteOnboarding, completedOnboardingVersion == 0 else { return }
        completedOnboardingVersion = currentOnboardingVersion
    }
}

extension RootView {
    @ViewBuilder
    func routeSheet(_ route: Presentation) -> some View {
        switch route {
        case .restore:
            NavigationStack { DataManagementView(initialRoute: .restore) }
        case .widget(let destination):
            NavigationStack { routedContent { widgetDeepLinkView(for: destination) } }
        case .shortcut(let action):
            NavigationStack { routedContent { quickActionDestinationView(for: action) } }
        case .incomingFile(let staged):
            if staged.kind == .backupArchive {
                NavigationStack { BackupView(initialPreparedArchiveURL: staged.stagedURL) }
            } else {
                IncomingFileArchiveSheet(
                    file: staged,
                    initialProjectId: store.currentEntryProjectID ?? store.projects.first?.id,
                    onCompleted: { archiveNotice = .info($0) }
                )
            }
        }
    }
}
