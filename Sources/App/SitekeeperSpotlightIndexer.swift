import CoreSpotlight
import Foundation
import OSLog
import UniformTypeIdentifiers

struct SitekeeperSpotlightEntry: Equatable, Sendable {
    let identifier: String
    let title: String
    let description: String
}

protocol SitekeeperSpotlightIndexStore: Sendable {
    var supportsIncrementalUpdates: Bool { get }
    func deleteDomain(_ domainIdentifier: String) async throws
    func deleteIdentifiers(_ identifiers: [String]) async throws
    func indexEntries(_ entries: [SitekeeperSpotlightEntry], domainIdentifier: String) async throws
}

extension SitekeeperSpotlightIndexStore {
    var supportsIncrementalUpdates: Bool { false }
    func deleteIdentifiers(_ identifiers: [String]) async throws {}
}

struct SystemSpotlightIndexStore: SitekeeperSpotlightIndexStore {
    var supportsIncrementalUpdates: Bool { true }

    func deleteDomain(_ domainIdentifier: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier]) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func deleteIdentifiers(_ identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: identifiers) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func indexEntries(_ entries: [SitekeeperSpotlightEntry], domainIdentifier: String) async throws {
        guard !entries.isEmpty else { return }
        let items = entries.map { entry in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = entry.title
            attributes.contentDescription = entry.description
            return CSSearchableItem(
                uniqueIdentifier: entry.identifier,
                domainIdentifier: domainIdentifier,
                attributeSet: attributes
            )
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            CSSearchableIndex.default().indexSearchableItems(items) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}

enum SitekeeperSpotlightIndexer {
    static let domainIdentifier = "com.chengjinfang.sitekeeper.spotlight"
    private static let projectPrefix = "project:"
    private static let drawingPrefix = "drawing:"
    private static let financePrefix = "finance:"

    static func makeEntries(
        projects: [Project],
        drawings: [ProjectDrawing],
        financialRecords: [ProjectFinancialRecord],
        privacyLocked: Bool
    ) -> [SitekeeperSpotlightEntry] {
        guard !privacyLocked else { return [] }

        let projects = projects.filter { $0.status == .active || $0.status == .paused }
            .sorted {
                if $0.status != $1.status { return $0.status == .active }
                if $0.startDate != $1.startDate { return $0.startDate > $1.startDate }
                return $0.id.uuidString < $1.id.uuidString
            }
        let active = Set(projects.lazy.filter { $0.status == .active }.map(\.id))
        var entries = projectEntries(projects)
        let projectNameByID = Dictionary(
            projects.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )

        for drawing in drawings.filter({ $0.isCurrentVersion && projectNameByID[$0.projectId] != nil }).sorted(by: {
            if active.contains($0.projectId) != active.contains($1.projectId) { return active.contains($0.projectId) }
            if $0.importedAt != $1.importedAt { return $0.importedAt > $1.importedAt }
            return $0.id.uuidString < $1.id.uuidString
        }).prefix(200) {
            guard !Task.isCancelled else { return [] }
            let projectName = projectNameByID[drawing.projectId] ?? ""
            entries.append(SitekeeperSpotlightEntry(
                identifier: "\(drawingPrefix)\(drawing.projectId.uuidString):\(drawing.id.uuidString)",
                title: drawing.name,
                description: projectName
            ))
        }

        for record in recentInvoices(financialRecords, active: active, projectNameByID: projectNameByID) {
            guard !Task.isCancelled else { return [] }
            let projectName = projectNameByID[record.projectId] ?? ""
            entries.append(SitekeeperSpotlightEntry(
                identifier: "\(financePrefix)\(record.projectId.uuidString):\(record.id.uuidString)",
                title: record.invoiceNumber,
                description: projectName
            ))
        }

        return entries
    }

    private static func recentInvoices(
        _ financialRecords: [ProjectFinancialRecord], active: Set<UUID>, projectNameByID: [UUID: String]
    ) -> ArraySlice<ProjectFinancialRecord> {
        financialRecords.filter({
            $0.normalizedStatus == .active && !$0.invoiceNumber.isEmpty && projectNameByID[$0.projectId] != nil
        }).sorted(by: {
            if active.contains($0.projectId) != active.contains($1.projectId) { return active.contains($0.projectId) }
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }).prefix(200)
    }

    private static func projectEntries(_ projects: [Project]) -> [SitekeeperSpotlightEntry] {
        projects.prefix(200).map { project in
            SitekeeperSpotlightEntry(
                identifier: "\(projectPrefix)\(project.id.uuidString)",
                title: project.name,
                description: ""
            )
        }
    }

    static func projectID(from identifier: String) -> UUID? {
        if identifier.hasPrefix(projectPrefix) {
            return UUID(uuidString: String(identifier.dropFirst(projectPrefix.count)))
        }
        if identifier.hasPrefix(drawingPrefix) {
            let tail = identifier.dropFirst(drawingPrefix.count)
            return tail.split(separator: ":").first.flatMap { UUID(uuidString: String($0)) }
        }
        if identifier.hasPrefix(financePrefix) {
            let tail = identifier.dropFirst(financePrefix.count)
            return tail.split(separator: ":").first.flatMap { UUID(uuidString: String($0)) }
        }
        return nil
    }

    static func deepLinkURL(for identifier: String) -> URL? {
        guard let projectID = projectID(from: identifier) else { return nil }
        var route = "sitekeeper://widget/project?id=\(projectID.uuidString)"
        if identifier.hasPrefix(drawingPrefix) || identifier.hasPrefix(financePrefix) {
            let parts = identifier.split(separator: ":")
            guard parts.count == 3, let item = UUID(uuidString: String(parts[2])) else { return nil }
            route += "&\(parts[0])=\(item.uuidString)"
        }
        return URL(string: route)
    }
}

@MainActor
final class SitekeeperSpotlightSyncCoordinator {
    static let shared = SitekeeperSpotlightSyncCoordinator()

    private let indexStore: any SitekeeperSpotlightIndexStore
    private let debounceNanoseconds: UInt64
    private var generation: UInt64 = 0
    private var debounceTask: Task<Void, Never>?
    private var workerTask: Task<Void, Never>?
    private var lastSubmittedEntries: [SitekeeperSpotlightEntry]?

    init(
        indexStore: any SitekeeperSpotlightIndexStore = SystemSpotlightIndexStore(),
        debounceMilliseconds: UInt64 = 350
    ) {
        self.indexStore = indexStore
        self.debounceNanoseconds = debounceMilliseconds * 1_000_000
    }

    func clearPrimaryIndex(for store: DataStore) {
        guard store.storeURL.deletingLastPathComponent().standardizedFileURL.path ==
            DataStore.defaultDocumentsDirectory.standardizedFileURL.path else { return }
        // CoreSpotlight is an external service. Submit deletion immediately without
        // making a persistence transaction depend on the service calling back.
        scheduleEntries([], immediate: true, force: true)
    }

    func scheduleSync(from store: DataStore, privacyLocked: Bool, immediate: Bool = false) {
        if privacyLocked {
            scheduleEntries([], immediate: true, force: true)
            return
        }
        let projects = store.projects
        let drawings = store.projectDrawings
        let financialRecords = store.projectFinancialRecords
        let shouldRunImmediately = immediate || projects.isEmpty
        generation &+= 1
        let targetGeneration = generation
        debounceTask?.cancel()

        let delay = shouldRunImmediately ? 0 : debounceNanoseconds
        debounceTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard let self, !Task.isCancelled, self.generation == targetGeneration else { return }
            let entries = await Task.detached(priority: .utility) {
                SitekeeperSpotlightIndexer.makeEntries(
                    projects: projects,
                    drawings: drawings,
                    financialRecords: financialRecords,
                    privacyLocked: false
                )
            }.cancellationLinkedValue
            guard !Task.isCancelled, self.generation == targetGeneration else { return }
            self.enqueue(entries, generation: targetGeneration, force: false)
        }
    }

    func scheduleEntries(_ entries: [SitekeeperSpotlightEntry], immediate: Bool = false, force: Bool = false) {
        generation &+= 1
        let targetGeneration = generation
        debounceTask?.cancel()

        let delay = immediate ? 0 : debounceNanoseconds
        if immediate {
            debounceTask = nil
            enqueue(entries, generation: targetGeneration, force: force)
            return
        }
        debounceTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard let self, !Task.isCancelled, self.generation == targetGeneration else { return }
            self.enqueue(entries, generation: targetGeneration, force: force)
        }
    }

    private func enqueue(_ entries: [SitekeeperSpotlightEntry], generation targetGeneration: UInt64, force: Bool) {
        let previousWorker = workerTask
        let store = indexStore
        let domain = SitekeeperSpotlightIndexer.domainIdentifier
        workerTask = Task {
            await previousWorker?.value
            guard self.generation == targetGeneration else { return }
            if !force, self.lastSubmittedEntries == entries { return }
            let previousEntries = self.lastSubmittedEntries
            // A superseded worker may have already modified the system index.
            // Only cache a successful, current transaction.
            self.lastSubmittedEntries = nil
            let canApplyDiff = !force && !entries.isEmpty && store.supportsIncrementalUpdates && previousEntries != nil
            for attempt in 0..<3 {
                guard self.generation == targetGeneration else { return }
                do {
                    if canApplyDiff, attempt == 0, let previousEntries {
                        try await Self.applyIncrementalDiff(
                            previous: previousEntries,
                            next: entries,
                            store: store,
                            domain: domain,
                            isCurrent: { self.generation == targetGeneration }
                        )
                    } else {
                        try await store.deleteDomain(domain)
                        guard self.generation == targetGeneration else { return }
                        if !entries.isEmpty {
                            try await store.indexEntries(entries, domainIdentifier: domain)
                        }
                    }
                    if self.generation == targetGeneration { self.lastSubmittedEntries = entries }
                    return
                } catch {
                    Logger().error("Spotlight operation failed: \((error as NSError).code)")
                    if attempt < 2 { try? await Task.sleep(for: .milliseconds(150 * (attempt + 1))) }
                }
            }
        }
    }

    private static func applyIncrementalDiff(
        previous: [SitekeeperSpotlightEntry],
        next: [SitekeeperSpotlightEntry],
        store: any SitekeeperSpotlightIndexStore,
        domain: String,
        isCurrent: @MainActor () -> Bool
    ) async throws {
        let previousByID = Dictionary(previous.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let nextIDs = Set(next.map(\.identifier))
        let removedIDs = previous.map(\.identifier).filter { !nextIDs.contains($0) }
        let upserted = next.filter { previousByID[$0.identifier] != $0 }
        if !removedIDs.isEmpty {
            try await store.deleteIdentifiers(removedIDs)
            guard isCurrent() else { return }
        }
        if !upserted.isEmpty {
            try await store.indexEntries(upserted, domainIdentifier: domain)
        }
    }

    func waitForIdle() async {
        await debounceTask?.value
        await workerTask?.value
    }
}
