import CoreGraphics
import Foundation
import simd
import SwiftUI
import Testing
@testable import sitekeeper

private actor MockAppLockEvaluator: AppLockAuthEvaluating {
    private let canEvaluate: Bool
    private var outcomes: [AppLockEvaluationOutcome]
    private(set) var callCount = 0

    init(canEvaluate: Bool = true, outcomes: [AppLockEvaluationOutcome]) {
        self.canEvaluate = canEvaluate
        self.outcomes = outcomes
    }

    nonisolated func canEvaluateDeviceOwnerAuthentication() -> Bool {
        canEvaluate
    }

    func evaluateDeviceOwnerAuthentication(localizedReason: String) async -> AppLockEvaluationOutcome {
        callCount += 1
        if outcomes.isEmpty {
            return .succeeded
        }
        return outcomes.removeFirst()
    }
}

private actor MockSpotlightIndexStore: SitekeeperSpotlightIndexStore {
    private(set) var deletedDomains: [String] = []
    private(set) var indexedBatches: [[SitekeeperSpotlightEntry]] = []

    func deleteDomain(_ domainIdentifier: String) async {
        deletedDomains.append(domainIdentifier)
    }

    func indexEntries(_ entries: [SitekeeperSpotlightEntry], domainIdentifier: String) async {
        indexedBatches.append(entries)
    }
}

@MainActor
struct ReleasePhase1HardeningTests {
    @Test func recordingGuardsStopAtEitherLimit() {
        #expect(!QuickNoteAudioRecorder.exceedsLimit(duration: 1799, bytes: 1))
        #expect(QuickNoteAudioRecorder.exceedsLimit(duration: 1800, bytes: 1))
        #expect(QuickNoteAudioRecorder.exceedsLimit(duration: 1, bytes: 32 * 1024 * 1024))
        #expect(QuickNoteAudioRecorder.exceedsLimit(duration: .nan, bytes: 0))
    }

    @Test func burstPixelBudgetAndRestartBackoff() {
        var limits = WatermarkCaptureLimits()
        let delays = (0..<6).compactMap { _ in limits.nextDelay() }
        #expect(delays == [0.5, 1, 2])
        #expect(WatermarkCaptureLimits.decodeEdge(count: 1) == 4096)
        for count in 1...10 {
            let edge = WatermarkCaptureLimits.decodeEdge(count: count)
            #expect(edge > 0 && edge * edge * count <= 24_000_000)
        }
    }

    @Test func dialStringsPreserveOnlyLeadingInternationalPrefix() {
        #expect(ContactPhone.dialString(" ＋８６ (010) 123-4567 ") == "+860101234567")
        #expect(ContactPhone.dialString("1+23") == "123")
        #expect(ContactPhone.dialString("+") == "")
    }

    @Test func emptyQuotationIsNotExportable() {
        #expect(QuotationReferenceSummary(items: []).amounts == nil)
    }

    @Test func presentationAndLockedColdStartsDeferAutomaticBackup() {
        for unlocked in [false, true] {
            #expect(!CloudAutoBackupScheduler.mayStartBackup(clientSession: "show", lockEnabled: false, unlocked: unlocked))
            #expect(CloudAutoBackupScheduler.mayStartBackup(clientSession: "", lockEnabled: true, unlocked: unlocked) == unlocked)
        }
        #expect(CloudAutoBackupScheduler.mayStartBackup(clientSession: "", lockEnabled: false, unlocked: false))
    }

    @Test func appLockStartsLockedCoversInactiveAndAvoidsCancelLoop() async {
        let evaluator = MockAppLockEvaluator(outcomes: [
            .cancelled(message: "Cancelled"),
            .succeeded
        ])
        let coordinator = AppLockCoordinator(isEnabled: true, evaluator: evaluator)
        #expect(coordinator.isLocked)
        #expect(coordinator.blocksContent)
        #expect(coordinator.blocksNavigationAndActions)

        coordinator.handleInitialAppear()
        await coordinator.waitForAuthentication()
        #expect(await evaluator.callCount == 1)
        #expect(coordinator.isLocked)
        #expect(coordinator.hasCancelledAuthentication)

        // Returning to .active after Face ID cancellation must not re-prompt automatically.
        coordinator.handleScenePhaseChange(.inactive)
        coordinator.handleScenePhaseChange(.active)
        await coordinator.waitForAuthentication()
        #expect(await evaluator.callCount == 1)

        // Backgrounding resets cancellation and re-arms prompt; user unlock succeeds.
        coordinator.handleScenePhaseChange(.background)
        #expect(!coordinator.hasCancelledAuthentication)
        #expect(coordinator.blocksContent)
        coordinator.handleScenePhaseChange(.active)
        coordinator.authenticate(userInitiated: true)
        await coordinator.waitForAuthentication()
        #expect(!coordinator.isLocked)
        #expect(!coordinator.blocksContent)

        // Brief inactive state (App Switcher) covers content without relocking.
        coordinator.handleScenePhaseChange(.inactive)
        #expect(coordinator.blocksContent)
        #expect(!coordinator.isLocked)
        coordinator.handleScenePhaseChange(.active)
        #expect(!coordinator.blocksContent)
    }

    @Test func unavailableAuthenticationRequiresRecoveryAndRetry() async {
        let evaluator = MockAppLockEvaluator(outcomes: [.unavailable, .succeeded])
        let coordinator = AppLockCoordinator(isEnabled: true, evaluator: evaluator)
        coordinator.handleInitialAppear()
        await coordinator.waitForAuthentication()
        #expect(coordinator.blocksNavigationAndActions && coordinator.blocksContent)
        #expect(!coordinator.errorMessage.isEmpty)
        coordinator.authenticate(userInitiated: true)
        coordinator.handleScenePhaseChange(.background)
        await coordinator.waitForAuthentication()
        #expect(coordinator.blocksContent && !coordinator.isAuthenticating)
        coordinator.handleScenePhaseChange(.active)
        await coordinator.waitForAuthentication()
        #expect(!coordinator.blocksContent)
    }

    @Test func enrollmentArmsFirstInactiveAndDoesNotRepeatAfterAuthentication() async {
        let evaluator = MockAppLockEvaluator(outcomes: [.succeeded])
        let coordinator = AppLockCoordinator(isEnabled: false, evaluator: evaluator)
        coordinator.syncEnabled(true)
        coordinator.handleScenePhaseChange(.inactive)
        #expect(coordinator.isLocked)
        coordinator.handleScenePhaseChange(.active)
        await coordinator.waitForAuthentication()
        coordinator.handleScenePhaseChange(.inactive)
        #expect(!coordinator.isLocked && coordinator.blocksContent)
    }

    @Test func spotlightPrioritizesActiveProjectsBeforeTruncation() {
        var projects = (0...200).map { Project(name: String($0), location: "", status: .paused) }
        projects.append(Project(name: "current", location: ""))
        let entries = SitekeeperSpotlightIndexer.makeEntries(
            projects: projects, drawings: [], financialRecords: [], privacyLocked: false
        )
        #expect(entries.count == 200)
        #expect(entries.first?.title == "current")
    }

    @Test func appLockEnrollmentReflectsDeviceCapability() {
        let unavailable = MockAppLockEvaluator(canEvaluate: false, outcomes: [])
        let available = MockAppLockEvaluator(canEvaluate: true, outcomes: [])
        #expect(!AppLockCoordinator.canEnrollOnDevice(evaluator: unavailable))
        #expect(AppLockCoordinator.canEnrollOnDevice(evaluator: available))
    }
}

// MARK: - Privacy and search indexing

extension ReleasePhase1HardeningTests {
    @Test func spotlightRespectsPrivacyLockDuplicateIDsAndDeepLinkRouting() async throws {
        let projectID = UUID()
        let projects = [
            Project(id: projectID, name: "一号楼改造", location: "上海"),
            Project(id: projectID, name: "重复项目ID", location: "苏州")
        ]
        let drawings = [
            ProjectDrawing(projectId: projectID, name: "一层平面图", fileName: "floor1.dwg", fileType: "dwg", version: "V2")
        ]
        let records = [
            ProjectFinancialRecord(
                projectId: projectID,
                direction: .income,
                category: .collection,
                amount: MoneyValue(12000),
                counterparty: "甲方建设",
                invoiceNumber: "INV-2026-001"
            )
        ]

        let lockedEntries = SitekeeperSpotlightIndexer.makeEntries(
            projects: projects,
            drawings: drawings,
            financialRecords: records,
            privacyLocked: true
        )
        #expect(lockedEntries.isEmpty)

        let openEntries = SitekeeperSpotlightIndexer.makeEntries(
            projects: projects,
            drawings: drawings,
            financialRecords: records,
            privacyLocked: false
        )
        #expect(openEntries.count == 4)

        for entry in openEntries {
            let url = try #require(SitekeeperSpotlightIndexer.deepLinkURL(for: entry.identifier))
            let destination = WidgetDeepLinkDestination(url: url)
            if entry.identifier.hasPrefix("drawing:") {
                #expect(destination == .drawing(projectID, drawings[0].id))
            } else if entry.identifier.hasPrefix("finance:") {
                #expect(destination == .financialRecord(projectID, records[0].id))
            } else {
                #expect(destination == .project(projectID))
            }
            #expect(!entry.description.contains("甲方建设"))
            #expect(!entry.description.contains("上海") && !entry.description.contains("苏州"))
        }
        let legacyURL = try #require(URL(string: "sitekeeper://project/\(projectID.uuidString)"))
        #expect(WidgetDeepLinkDestination(url: legacyURL) == .project(projectID))

        await verifySpotlightSynchronization(openEntries)
    }

    private func verifySpotlightSynchronization(_ openEntries: [SitekeeperSpotlightEntry]) async {
        let mockStore = MockSpotlightIndexStore()
        let sync = SitekeeperSpotlightSyncCoordinator(indexStore: mockStore, debounceMilliseconds: 0)
        sync.scheduleEntries(openEntries, immediate: true)
        await sync.waitForIdle()
        // Identical content should be skipped without triggering redundant Spotlight rebuilds.
        sync.scheduleEntries(openEntries, immediate: true)
        await sync.waitForIdle()
        #expect(await mockStore.deletedDomains.count == 1)
        #expect(await mockStore.indexedBatches.count == 1)

        sync.scheduleEntries([], immediate: true)
        await sync.waitForIdle()
        #expect(await mockStore.deletedDomains.count == 2)
        #expect(await mockStore.indexedBatches.count == 1)
    }

    @Test func privacyMaskHidesAmountsAcrossSharedFormatters() {
        let previous = AppPrivacyMask.isEnabled
        defer { AppPrivacyMask.setEnabled(previous) }

        AppPrivacyMask.setEnabled(true)
        #expect(AppPrivacyMask.displayMoney(MoneyValue(8800)) == AppPrivacyMask.placeholder)
        let record = ProjectFinancialRecord(
            projectId: UUID(),
            direction: .income,
            category: .collection,
            amount: MoneyValue(5600),
            counterparty: "测试甲方"
        )
        let summary = ProjectFinancialReceiptOCRSupport.duplicateRecordSummary(record)
        #expect(summary.contains(AppPrivacyMask.placeholder))
        #expect(!summary.contains("5,600"))
        #expect(!summary.contains("5600"))

        AppPrivacyMask.setEnabled(false)
        #expect(AppPrivacyMask.displayMoney(MoneyValue(8800)) == ReportBuilder.money(MoneyValue(8800)))
    }
}

private actor PausedIndexStore: SitekeeperSpotlightIndexStore {
    var suspended: CheckedContinuation<Void, Never>?
    var contents: [SitekeeperSpotlightEntry] = []
    var deletions = 0
    func deleteDomain(_ domainIdentifier: String) async throws {
        deletions += 1
        if deletions == 1 { throw CocoaError(.fileWriteUnknown) }
        contents = []
    }
    func indexEntries(_ entries: [SitekeeperSpotlightEntry], domainIdentifier: String) async {
        await withCheckedContinuation { suspended = $0 }
        contents = entries
    }
    func resume() {
        suspended?.resume()
        suspended = nil
    }
    var waiting: Bool { suspended != nil }
}

extension ReleasePhase1HardeningTests {
    @Test func lockingDuringIndexWriteForcesFinalDeletionEvenAfterEarlierEmptySync() async throws {
        let index = PausedIndexStore()
        let sync = SitekeeperSpotlightSyncCoordinator(indexStore: index, debounceMilliseconds: 0)
        sync.scheduleEntries([], immediate: true)
        await sync.waitForIdle()
        #expect(await index.deletions == 2)
        sync.scheduleEntries([.init(identifier: "1", title: "A", description: "")], immediate: true)
        for _ in 0..<200 {
            if await index.waiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await index.waiting)
        sync.scheduleEntries([], immediate: true)
        await index.resume()
        await sync.waitForIdle()
        #expect(await index.contents.isEmpty)
        #expect(await index.deletions == 4)
    }
}

extension ReleasePhase1HardeningTests {
    @Test func presentationApprovesOnlySelectedItemsFromThisProjectAndRequiresAuthentication() async {
        let project = Project(name: "A", location: "hidden")
        let other = Project(name: "B", location: "")
        let first = LogPhoto(fileName: "1.jpg", note: "private")
        let hidden = LogPhoto(fileName: "2.jpg")
        let foreign = LogPhoto(fileName: "3.jpg")
        let logs = [
            DailyLog(date: .today(), weather: "", content: "", workers: 1, photos: [first, hidden], projectId: project.id),
            DailyLog(date: .today(), weather: "", content: "", workers: 1, photos: [foreign], projectId: other.id)
        ]
        let data = ClientPresentation(project: project, tasks: [], todos: [], quotes: [], logs: logs, drawings: [],
                                      selected: [.photo(first.id), .photo(foreign.id)], showQuote: true)
        #expect(data.photos.map(\.id) == [first.id])
        #expect(data.quote == nil)
        let auth = MockAppLockEvaluator(outcomes: [.unavailable, .failed(message: ""), .cancelled(message: ""), .succeeded])
        for _ in 0..<3 { #expect(await !ClientSession.authorizeExit(auth)) }
        #expect(await ClientSession.authorizeExit(auth))
    }

    @Test func presentationRequiresSeparateReviewConsentAndTypedFileSelection() {
        let project = Project(name: "P", location: "")
        let photo = LogPhoto(fileName: "keep.jpg")
        let log = DailyLog(date: .today(), weather: "", content: "", workers: 0, photos: [photo], projectId: project.id)
        let drawing = ProjectDrawing(id: photo.id, projectId: project.id, name: "private", fileName: "a.pdf", fileType: "pdf")
        var review = SiteTodo(title: "internal", projectId: project.id)
        review.review = SiteTodoReview()
        func make(showReview: Bool) -> ClientPresentation {
            ClientPresentation(project: project, tasks: [], todos: [review], quotes: [], logs: [log], drawings: [drawing],
                               selected: [.photo(photo.id)], showQuote: false, showReview: showReview)
        }
        let restricted = make(showReview: false)
        #expect(restricted.photos.map(\.id) == [photo.id])
        #expect(restricted.drawings.isEmpty)
        #expect(!restricted.showReview)
        #expect(restricted.reviewCount == 0)
        #expect(make(showReview: true).reviewCount == 1)
    }

    @Test func legacyPriceTodoNeverShowsAmountsOrTagsUnderMask() {
        var item = SiteTodo(title: "Review", note: "1200 / 1500\n[price-spike:X]")
        #expect(item.visibleNote(masked: true) == AppPrivacyMask.placeholder)
        #expect(item.visibleNote(masked: false) == "1200 / 1500")
        item.readableNote = "Checked"
        #expect(item.note == "Checked\n[price-spike:X]")
        #expect(SiteTodo(title: "Review", note: "A\n[dashboard-risk:stock]").readableNote == "A")
    }

    @Test func spotlightIncrementalStoreDeletesOnlyRemovedAndUpsertsChangedEntries() async {
        let store = IncrementalMockSpotlightStore()
        let sync = SitekeeperSpotlightSyncCoordinator(indexStore: store, debounceMilliseconds: 0)
        let first = [
            SitekeeperSpotlightEntry(identifier: "project:1", title: "A", description: ""),
            SitekeeperSpotlightEntry(identifier: "project:2", title: "B", description: "")
        ]
        sync.scheduleEntries(first, immediate: true)
        await sync.waitForIdle()
        #expect(await store.domainDeletions == 1)
        #expect(await store.indexedBatches.count == 1)

        let second = [
            SitekeeperSpotlightEntry(identifier: "project:1", title: "A", description: ""),
            SitekeeperSpotlightEntry(identifier: "project:3", title: "C", description: "")
        ]
        sync.scheduleEntries(second, immediate: true)
        await sync.waitForIdle()
        #expect(await store.domainDeletions == 1)
        #expect(await store.deletedIDBatches == [["project:2"]])
        #expect(await store.indexedBatches.last == [SitekeeperSpotlightEntry(identifier: "project:3", title: "C", description: "")])

        sync.scheduleEntries([], immediate: true)
        await sync.waitForIdle()
        #expect(await store.domainDeletions == 2)
    }
}

private actor IncrementalMockSpotlightStore: SitekeeperSpotlightIndexStore {
    nonisolated var supportsIncrementalUpdates: Bool { true }
    var domainDeletions = 0
    var deletedIDBatches: [[String]] = []
    var indexedBatches: [[SitekeeperSpotlightEntry]] = []

    func deleteDomain(_ domainIdentifier: String) async {
        domainDeletions += 1
    }

    func deleteIdentifiers(_ identifiers: [String]) async {
        deletedIDBatches.append(identifiers)
    }

    func indexEntries(_ entries: [SitekeeperSpotlightEntry], domainIdentifier: String) async {
        indexedBatches.append(entries)
    }
}

extension ReleasePhase1HardeningTests {
    @Test @MainActor func authenticationFinishingDuringInactivityKeepsPrivacyCoverUntilActive() async {
        let evaluator = MockAppLockEvaluator(outcomes: [.succeeded])
        let lock = AppLockCoordinator(isEnabled: true, evaluator: evaluator)
        lock.handleInitialAppear()
        lock.handleWillResignActive()
        lock.handleScenePhaseChange(.inactive)
        await lock.waitForAuthentication()
        #expect(!lock.isLocked)
        #expect(lock.blocksContent)
        lock.handleScenePhaseChange(.active)
        #expect(!lock.blocksContent)
        #expect(await evaluator.callCount == 1)
    }

    @Test @MainActor func lockWindowEndsEditingAndReleasesKeyWindowOnDismissal() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let original = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        let field = UITextField(frame: CGRect(x: 0, y: 80, width: 120, height: 40))
        controller.view.addSubview(field)
        let presenter = AppLockWindowPresenter.Coordinator()
        defer {
            presenter.tearDown()
            window.isHidden = true
            original?.makeKey()
        }
        window.makeKeyAndVisible()
        #expect(field.becomeFirstResponder())
        let lock = AppLockCoordinator(isEnabled: true, evaluator: MockAppLockEvaluator(outcomes: [.unavailable]))
        presenter.configure(appLock: lock, isVisible: true, tint: .blue, preferredColorScheme: nil,
                            preferredLocale: .current, onOverlayWindowStateChange: nil)
        presenter.attach(to: scene)
        presenter.sync(forceLayout: true)
        #expect(!field.isFirstResponder)
        let overlay = try #require(scene.windows.first { $0.isKeyWindow })
        #expect(overlay !== window)
        #expect(overlay.windowLevel > UIWindow.Level.alert)
        presenter.tearDown()
        #expect(overlay.isHidden)
    }
}
