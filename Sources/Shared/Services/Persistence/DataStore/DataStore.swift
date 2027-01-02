import Foundation
import Observation

@MainActor
@Observable
final class DataStore {
    @ObservationIgnored let projectStore: ProjectStore
    @ObservationIgnored let financeStore: FinanceStore
    @ObservationIgnored let materialLibraryStore: MaterialLibraryStore
    @ObservationIgnored let materialLibraryPreferencesStore: MaterialLibraryPreferencesStore
    @ObservationIgnored private let mutationSink = DomainStoreMutationSink()
    @ObservationIgnored var isApplyingSnapshot = false
    @ObservationIgnored var savingPaymentProjects: Set<UUID> = []

    enum LoadState { case loading, ready, failed }

    var persistenceVersions: [String: UInt64] { mutationSink.versions }

    var persistenceEdits: [String: SnapshotSectionEncoder.Edit] { mutationSink.edits }

    var legacyDateProvenance: [LegacyDateProvenance] = []
    var persistenceErrorMessage: String?
    private(set) var loadState: LoadState = .loading
    var isApplyingBackup = false {
        didSet { if isApplyingBackup { invalidateDataHealthScan() } }
    }
    var activeBackupExportCount = 0

    func setLoadState(_ state: LoadState) {
        loadState = state
        if state != .ready { invalidateDataHealthScan() }
    }

    /// 版本签名：任何数据变化时刷新，观察者可据此判定索引是否已过期
    /// 仅用于“是否变更”判定，主线程自增即可。
    var searchIndexVersion = 0
    var dataVersion = UUID()
    var verifiedBackupVersion: UUID?
    var latestDataHealthScan: DataHealthScanSummary?
    var latestDataHealthSnapshot: DataHealthScanSnapshot?

    let storeURL: URL
    let persistenceActor: DataStorePersistenceActor
    @ObservationIgnored var persistenceEpoch: UInt64 = 0
    @ObservationIgnored var mutationRevision: UInt64 = 0
    @ObservationIgnored var lastPersistedMutationRevision: UInt64 = 0
    @ObservationIgnored var lastMutationTimestamp: String = Formatters.now()
    var hasUnpersistedMutations: Bool { mutationRevision > lastPersistedMutationRevision }
    var hasPendingPersistenceWork: Bool {
        hasUnpersistedMutations
            || needsSaveAfterInitialLoad
            || scheduledSaveTask != nil
            || persistTask != nil
            || !activeFlushTasks.isEmpty
    }
    @ObservationIgnored var latestPersistToken = 0
    @ObservationIgnored var persistTask: Task<Void, Never>?
    @ObservationIgnored var activeFlushTasks: [UUID: Task<Void, Error>] = [:]
    @ObservationIgnored var initialLoadTask: Task<Void, Never>?
    @ObservationIgnored var needsSaveAfterInitialLoad = false
    @ObservationIgnored var scheduledSaveTask: Task<Void, Never>?
    @ObservationIgnored var scheduledSaveToken = UUID()
    let autosaveClock = ContinuousClock()
    @ObservationIgnored var autosaveFirstMutationAt: ContinuousClock.Instant?
    @ObservationIgnored var autosaveLastMutationAt: ContinuousClock.Instant?
    let autosaveDebounceInterval: Duration = .milliseconds(500)
    let autosaveMaxLatency: Duration = .seconds(3)
    @ObservationIgnored let dataHealthWorker: DataHealthScanWorker
    @ObservationIgnored var dataHealthLastCompletedAt: Date?
    @ObservationIgnored var dataHealthScanGeneration = UUID()
    @ObservationIgnored var dataHealthSupplementalScanPending = false
    @ObservationIgnored var dataHealthScanTask: Task<DataHealthScanSummary?, Never>?
    @ObservationIgnored var widgetPublishTask: Task<Void, Never>?
    @ObservationIgnored var widgetPublishGeneration: UInt64 = 0
    let dataHealthScanDebounceInterval: Duration = .milliseconds(900)
    let dataHealthScheduledScanMaxAge: TimeInterval = 6 * 60 * 60

    init(storageDirectory: URL? = nil, dataHealthWorker: DataHealthScanWorker = DataHealthScanWorker()) {
        self.dataHealthWorker = dataHealthWorker
        projectStore = ProjectStore(mutationSink: mutationSink)
        financeStore = FinanceStore(mutationSink: mutationSink)
        materialLibraryStore = MaterialLibraryStore(mutationSink: mutationSink)
        materialLibraryPreferencesStore = MaterialLibraryPreferencesStore(mutationSink: mutationSink)
        let documentsDirectory = storageDirectory ?? Self.defaultDocumentsDirectory
        storeURL = documentsDirectory.appendingPathComponent("sitekeeper.json")
        persistenceActor = DataStorePersistenceActor(storeURL: storeURL)
        mutationSink.owner = self
        loadAsync()
    }
}

/// All domain data changes enter the same persistence coordinator, including direct
/// child-store writes. The sink is immutable in each store and does not retain its owner.
@MainActor
@Observable
final class DomainStoreMutationSink {
    @ObservationIgnored weak var owner: DataStore?

    private(set) var versions: [String: UInt64] = [:]

    @ObservationIgnored private(set) var edits: [String: SnapshotSectionEncoder.Edit] = [:]

    func didMutate(_ collection: String, replacedAt index: Int? = nil) {
        versions[collection, default: 0] &+= 1
        // Bulk assignment, appending, insertion and reordering clear the positional hint.
        edits[collection] = index.map {
            SnapshotSectionEncoder.Edit(revision: versions[collection, default: 0], index: $0)
        }
        guard let owner else { return }
        owner.invalidateDataHealthScan()
        guard owner.loadState == .ready, !owner.isApplyingBackup, !owner.isApplyingSnapshot else { return }
        owner.mutationRevision &+= 1
        owner.lastMutationTimestamp = Formatters.now()
        owner.scheduleSave()
    }
}
