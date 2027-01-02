import Foundation
import Observation

actor CloudAutoBackupScheduler {
    @MainActor static weak var lockCoordinator: AppLockCoordinator?

    @MainActor static var privacyAllowsBackup: Bool {
        let prefs = UserPreferencesStore.shared
        let enabled = prefs.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false)
        return mayStartBackup(clientSession: prefs.string(UserPreferenceKeys.clientSession), lockEnabled: enabled,
                              unlocked: lockCoordinator.map { !$0.isLocked && !$0.isPrivacyCoverActive } ?? false)
    }

    static func mayStartBackup(clientSession: String, lockEnabled: Bool, unlocked: Bool) -> Bool {
        clientSession.isEmpty && (!lockEnabled || unlocked)
    }

    static let shared = CloudAutoBackupScheduler()
    private var isRunning = false
    private let operation: @Sendable (DataStore) async -> Void

    init(operation: @escaping @Sendable (DataStore) async -> Void = { store in await CloudAutoBackupJob.run(store: store) }) {
        self.operation = operation
    }

    func triggerIfNeeded(store: DataStore) async {
        await store.awaitInitialLoad()
        guard !Task.isCancelled, await store.canEditBusinessData else { return }
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        await operation(store)
    }
}

/// A presentation or privacy cover revokes this operation even if the user
/// returns to the app before a coordinated file write can resume.
struct AutomaticBackupPrivacy: Sendable {
    private let preferences: UserPreferencesStore
    private let lockEnabled: Bool
    private let revoked = TaskCancellationRelay()

    init(preferences: UserPreferencesStore) {
        self.preferences = preferences
        lockEnabled = preferences.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false)
    }

    @MainActor
    func authorize(lock: AppLockCoordinator?) throws {
        try checkCurrent()
        let blocked = withObservationTracking {
            if preferences.isPresentingToClient { return true }
            guard lockEnabled else { return false }
            guard let lock, lock.isEnabled else { return true }
            return lock.isLocked || lock.isPrivacyCoverActive
        } onChange: { [weak revoked] in
            revoked?.cancel()
        }
        if blocked { throw CancellationError() }
    }

    func checkCurrent() throws {
        try Task.checkCancellation()
        guard preferences.string(UserPreferenceKeys.clientSession, trimWhitespace: false).isEmpty,
              preferences.bool(UserPreferenceKeys.appLockBiometricEnabled, default: false) == lockEnabled,
              !revoked.isCancelled() else { throw CancellationError() }
    }
}

/// An automatic ZIP may only be published under the same settings used to build it.
/// Two partial archives can contain entirely different kinds of records.
struct CloudAutoBackupRequest: Sendable {
    let interval: CloudBackupAutoInterval
    let options: CloudBackupContentOptions
    let requiresWiFi: Bool
    private let preferences: UserPreferencesStore
    private let privacy: AutomaticBackupPrivacy

    init(preferences: UserPreferencesStore = .shared) {
        self.preferences = preferences
        interval = CloudBackupSettingsStore.loadAutoInterval(preferences: preferences)
        options = CloudBackupSettingsStore.loadContentOptions(preferences: preferences)
        requiresWiFi = CloudBackupSettingsStore.loadAutoBackupRequiresWiFi(preferences: preferences)
        privacy = AutomaticBackupPrivacy(preferences: preferences)
    }

    @MainActor
    func authorizeUpload(lock: AppLockCoordinator?) throws {
        try checkCurrent()
        try privacy.authorize(lock: lock)
    }

    func checkCurrent() throws {
        try privacy.checkCurrent()
        guard interval != .disabled, options.hasSelectedContent,
              CloudBackupSettingsStore.loadAutoInterval(preferences: preferences) == interval,
              CloudBackupSettingsStore.loadContentOptions(preferences: preferences) == options,
              CloudBackupSettingsStore.loadAutoBackupRequiresWiFi(preferences: preferences) == requiresWiFi else {
            throw CancellationError()
        }
    }

    func checkBeforeCommit(usingWiFi: @autoclosure () -> Bool = CloudNetworkPolicyChecker.currentlyUsingWiFi) throws {
        try checkCurrent()
        if requiresWiFi, !usingWiFi() {
            preferences.set(AppLocalization.string("自动备份已跳过：当前不是 Wi‑Fi 网络。"), for: UserPreferenceKeys.cloudBackupAutoLastStatus)
            throw CancellationError()
        }
    }
}

/// Cloud side effects are separate from launch readiness and single-flight coordination.
private enum CloudAutoBackupJob {
    private static let retryCooldown: TimeInterval = 30 * 60

    static func run(store: DataStore) async {
        guard await CloudAutoBackupScheduler.privacyAllowsBackup else { return }
        let hasData = await MainActor.run { store.hasAnyBusinessData }
        let request = CloudAutoBackupRequest()
        let now = Date()
        let options = request.options
        guard hasData, request.interval != .disabled, await refreshPendingUploads() else { return }
        guard shouldContinue(CloudBackupExecutionGate.evaluateSchedule(
            hasData: hasData,
            interval: request.interval,
            now: now,
            lastSuccess: options.archiveScope == .complete
                ? UserPreferencesStore.shared.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt)
                : CloudBackupSettingsStore.loadLastSuccessDate(),
            lastAttempt: CloudBackupSettingsStore.loadAutoLastAttemptDate(),
            retryCooldown: retryCooldown,
            options: options
        )) else { return }

        guard shouldContinue(await CloudBackupExecutionGate.evaluateEnvironment(requiresWiFi: request.requiresWiFi)) else { return }

        do {
            let result = try await export(store: store, request: request)
            CloudBackupSettingsStore.saveAutoLastAttemptDate(now)
            guard let result else { return }
            CloudBackupSettingsStore.saveAutoLastStatus(result.savedFile.uploadStatusMessage)
            await MainActor.run {
                store.publishWidgetData()
            }
        } catch is CancellationError {
            // A revoked request must not delay a fresh backup under new settings.
            return
        } catch {
            CloudBackupSettingsStore.saveAutoLastAttemptDate(now)
            let failedAt = Date()
            CloudBackupSettingsStore.saveAutoLastStatus(
                String(
                    format: AppLocalization.string("自动备份失败（%@）：%@"),
                    Formatters.dateTime.string(from: failedAt),
                    error.localizedDescription
                )
            )
        }
    }

    private static func export(store: DataStore, request: CloudAutoBackupRequest) async throws -> CloudBackupExecutionResult? {
        try await store.withBackupExport {
            try request.checkCurrent()
            guard CloudAutoBackupScheduler.privacyAllowsBackup else { throw CancellationError() }
            let snapshot = store.makeCloudBackupSnapshot(options: request.options)
            let decision = try await FileIOTaskRunner.run(priority: .utility) {
                CloudBackupExecutionGate.evaluateSnapshot(snapshot)
            }
            try request.checkCurrent()
            guard CloudAutoBackupScheduler.privacyAllowsBackup else { throw CancellationError() }
            guard Self.shouldContinue(decision) else { return nil }
            return try await CloudBackupCoordinator.shared.backupToCloud(
                snapshot: snapshot, scope: request.options.archiveScope, automaticRequest: request
            )
        }
    }

    private static func shouldContinue(_ decision: CloudBackupExecutionGateDecision) -> Bool {
        switch decision {
        case .allow:
            return true
        case .skip(let message):
            if let message, !message.isEmpty { CloudBackupSettingsStore.saveAutoLastStatus(message) }
            return false
        }
    }

    private static func refreshPendingUploads() async -> Bool {
        do {
            let reason = try await FileIOTaskRunner.run(priority: .utility) {
                guard let origin = CloudBackupDeviceIdentity.loadOrCreate() else { throw CloudBackupError.identityUnavailable }
                let files = try CloudBackupService.refreshUploadStatusAndPrune(
                    keepMostRecent: CloudBackupSettingsStore.loadRetentionCount(), origin: origin
                )
                return CloudBackupRetentionPolicy.automaticBackupBlockReason(
                    in: CloudBackupService.localBackups(files),
                    pendingFileName: CloudBackupService.pendingFileNameForSchedule(origin: origin, preferences: .shared)
                )
            }
            if let message = reason {
                CloudBackupSettingsStore.saveAutoLastStatus(message)
                return false
            }
        } catch CloudBackupError.identityUnavailable {
            CloudBackupSettingsStore.saveAutoLastStatus(CloudBackupError.identityUnavailable.localizedDescription)
            return false
        } catch {
            if !CloudBackupSettingsStore.loadPendingFileName().isEmpty {
                CloudBackupSettingsStore.saveAutoLastStatus(CloudBackupRetentionPolicy.unconfirmedStatusMessage)
                return false
            }
        }
        return true
    }
}
