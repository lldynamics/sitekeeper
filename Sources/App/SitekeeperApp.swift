import AppIntents
import Combine
import SwiftUI
import UIKit

@main
struct SitekeeperApp: App {
    @UIApplicationDelegateAdaptor(SitekeeperAppDelegate.self) private var appDelegate
    @State private var store: DataStore
    @State private var scenePhaseTask: Task<Void, Never>?
    @State private var backgroundFlushTask: Task<Void, Never>?
    @State private var needsAnotherBackgroundFlush = false
    @State private var dayBoundaryRefreshTask: Task<Void, Never>?
    @State private var dueReminderRefreshTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AppLanguage.restoreFromStorage()
        UserPreferencesStore.shared.removeRetiredKeys()
#if DEBUG
        if UITestLaunchConfig.disablesAnimations {
            UIView.setAnimationsEnabled(false)
        }
        if UITestLaunchConfig.shouldResetLocalState {
            UITestLaunchConfig.resetLocalState()
        }
#endif
        _store = State(initialValue: DataStore())
    }

    @ViewBuilder
    private var rootContent: some View {
        normalRootContent
    }

    @ViewBuilder
    private var normalRootContent: some View {
        let rootView = RootView()
            .environment(store)
            .environment(store.projectStore)
            .environment(store.financeStore)
            .environment(store.materialLibraryStore)
            .environment(store.materialLibraryPreferencesStore)
 #if DEBUG
            .task {
                await ReviewRegressionFixture.prepareIfRequested(store: store)
                await DataSafetyRegressionFixture.prepareIfRequested(store: store)
            }
 #endif

 #if DEBUG
        if let size = UITestLaunchConfig.dynamicTypeSizeOverride {
            rootView.dynamicTypeSize(size)
        } else {
            rootView
        }
 #else
        rootView
 #endif
    }

    var body: some Scene {
        WindowGroup {
            rootContent
#if DEBUG
                .transaction { transaction in
                    if UITestLaunchConfig.disablesAnimations {
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                }
#endif
                .task { refreshDayAndScheduleBoundaryIfActive() }
                .onReceive(Self.dayChanges()) { _ in
                    refreshDayAndScheduleBoundaryIfActive()
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            dayBoundaryRefreshTask?.cancel()
            if newPhase == .active {
                refreshDayAndScheduleBoundaryIfActive()
            }
            scenePhaseTask?.cancel()
            switch newPhase {
            case .active:
                scenePhaseTask = Task {
#if DEBUG
                    guard !UITestLaunchConfig.isUITestSession else { return }
#endif
                    await store.awaitInitialLoad()
                    guard !Task.isCancelled, store.canEditBusinessData else { return }
                    if !store.projectDrawings.isEmpty {
                        AppCADShaderLibrary.prewarmAsync()
                    }
                    await CloudAutoBackupScheduler.shared.triggerIfNeeded(store: store)
                    await IncrementalAutoBackupScheduler.shared.triggerIfNeeded(store: store)
                    await DueReminderNotificationScheduler.shared.refreshIfEnabled(
                        snapshot: DueReminderSnapshot(store: store)
                    )
                }
            case .background, .inactive:
                guard store.hasPendingPersistenceWork else { break }
                needsAnotherBackgroundFlush = true
                guard backgroundFlushTask == nil else { break }
                backgroundFlushTask = Task { @MainActor in
                    defer { backgroundFlushTask = nil }
                    await BackgroundTaskAssertion.application.run(named: "sitekeeper.final-save") {
                        while needsAnotherBackgroundFlush {
                            needsAnotherBackgroundFlush = false
                            guard store.hasPendingPersistenceWork else { break }
                            let revisionBeforeFlush = store.mutationRevision
                            await store.flushSave()
                            if store.hasUnpersistedMutations, store.mutationRevision > revisionBeforeFlush {
                                needsAnotherBackgroundFlush = true
                            }
                        }
                    }
                }
            default:
                break
            }
        }
        .onChange(of: store.projectStore.dayContext) { _, _ in
            store.publishWidgetData()
        }
        .onChange(of: store.projectStore.dueReminderVersion) { _, _ in
            dueReminderRefreshTask?.cancel()
            dueReminderRefreshTask = Task { @MainActor in
                guard await DebouncedTask.wait(for: .milliseconds(500)) else { return }
                await DueReminderNotificationScheduler.shared.refreshIfEnabled(
                    snapshot: DueReminderSnapshot(store: store)
                )
            }
        }
    }

    static func dayChanges(in center: NotificationCenter = .default) -> some Publisher<Void, Never> {
        // NotificationCenter delivers on the posting thread, including at midnight.
        Publishers.Merge3(
            center.publisher(for: UIApplication.significantTimeChangeNotification),
            center.publisher(for: .NSSystemTimeZoneDidChange),
            center.publisher(for: .NSCalendarDayChanged)
        )
        .map { _ in () }
        .receive(on: DispatchQueue.main)
    }

    @MainActor
    private func refreshDayAndScheduleBoundaryIfActive() {
        guard scenePhase == .active else { return }
        dayBoundaryRefreshTask?.cancel()
        store.projectStore.refreshDateSensitiveStateIfNeeded()
        let delay = store.projectStore.secondsUntilNextDay
        dayBoundaryRefreshTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            refreshDayAndScheduleBoundaryIfActive()
        }
    }
}

enum SitekeeperQuickAction: String, CaseIterable, Identifiable, Sendable {
    case newLog
    case newTodo
    case watermarkCamera
    case quickNote
    case calculators

    var id: String { rawValue }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "sitekeeper",
              url.host?.lowercased() == "action" else { return nil }
        let name = url.pathComponents.dropFirst().first ?? ""
        self.init(rawValue: name)
    }
}

extension Notification.Name {
    static let sitekeeperQuickActionRequested = Notification.Name("com.chengjinfang.sitekeeper.quickActionRequested")
}

@MainActor
final class SitekeeperQuickActionBridge {
    static let shared = SitekeeperQuickActionBridge()
    private var pendingAction: SitekeeperQuickAction?
    private let center: NotificationCenter

    init(center: NotificationCenter = .default) {
        self.center = center
    }

    func enqueue(_ action: SitekeeperQuickAction) {
        pendingAction = action
    }

    func trigger(_ action: SitekeeperQuickAction) {
        pendingAction = action
        center.post(name: .sitekeeperQuickActionRequested, object: action.rawValue)
    }

    func consumePending() -> SitekeeperQuickAction? {
        defer { pendingAction = nil }
        return pendingAction
    }
}

enum SitekeeperIntentDispatcher {
    @TaskLocal static var receiver: SitekeeperQuickActionBridge?

    @MainActor
    static func trigger(_ action: SitekeeperQuickAction) {
        (receiver ?? .shared).trigger(action)
    }
}

struct NewDailyLogAppIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.newLog.title"
    static let description = IntentDescription("intent.newLog.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SitekeeperIntentDispatcher.trigger(.newLog)
        return .result()
    }
}

struct NewSiteTodoAppIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.newTodo.title"
    static let description = IntentDescription("intent.newTodo.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SitekeeperIntentDispatcher.trigger(.newTodo)
        return .result()
    }
}

struct OpenWatermarkCameraAppIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.watermark.title"
    static let description = IntentDescription("intent.watermark.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SitekeeperIntentDispatcher.trigger(.watermarkCamera)
        return .result()
    }
}

struct OpenQuickNoteAppIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.quickNote.title"
    static let description = IntentDescription("intent.quickNote.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SitekeeperIntentDispatcher.trigger(.quickNote)
        return .result()
    }
}

struct SitekeeperAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewDailyLogAppIntent(),
            phrases: [
                "New log in \(.applicationName)",
                "Write daily log in \(.applicationName)"
            ],
            shortTitle: "intent.newLog.title",
            systemImageName: "book.pages.fill"
        )
        AppShortcut(
            intent: NewSiteTodoAppIntent(),
            phrases: [
                "New todo in \(.applicationName)",
                "Add site todo in \(.applicationName)"
            ],
            shortTitle: "intent.newTodo.title",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: OpenWatermarkCameraAppIntent(),
            phrases: [
                "Take watermark photo in \(.applicationName)",
                "Open watermark camera in \(.applicationName)"
            ],
            shortTitle: "intent.watermark.title",
            systemImageName: "camera.fill"
        )
        AppShortcut(
            intent: OpenQuickNoteAppIntent(),
            phrases: [
                "New quick note in \(.applicationName)",
                "Open quick notes in \(.applicationName)"
            ],
            shortTitle: "intent.quickNote.title",
            systemImageName: "note.text.badge.plus"
        )
    }
}
