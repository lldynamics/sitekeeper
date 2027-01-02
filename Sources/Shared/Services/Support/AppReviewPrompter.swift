import Foundation
import StoreKit
import UIKit

/// Coordinates non-intrusive system App Store review prompts after genuine user milestones.
/// Never prompts during automated test runs, respects cooldown intervals, and asks at most once per app version.
final class AppReviewPrompter: @unchecked Sendable {
    enum Milestone: String, Sendable {
        case documentExport
        case reportPrepared
        case cadTakeoffOrMeasurement
    }

    static let shared = AppReviewPrompter()

    static let minimumMilestonesRequired = 3
    static let cooldownDays = 90
    static let maximumLifetimePrompts = 6

    private let preferences: UserPreferencesStore
    private let nowProvider: @Sendable () -> Date
    private let appVersionProvider: @Sendable () -> String
    private let isAutomatedSessionProvider: @Sendable () -> Bool
    private let requestReviewHandler: @MainActor @Sendable () -> Void
    private let lock = NSLock()
    private var hasPromptedInCurrentSession = false

    init(
        preferences: UserPreferencesStore = .shared,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        appVersionProvider: @escaping @Sendable () -> String = { AppBrand.appVersion },
        isAutomatedSessionProvider: @escaping @Sendable () -> Bool = { AppReviewPrompter.defaultIsAutomatedSession() },
        requestReviewHandler: @escaping @MainActor @Sendable () -> Void = { AppReviewPrompter.defaultRequestReview() }
    ) {
        self.preferences = preferences
        self.nowProvider = nowProvider
        self.appVersionProvider = appVersionProvider
        self.isAutomatedSessionProvider = isAutomatedSessionProvider
        self.requestReviewHandler = requestReviewHandler
    }

    @discardableResult
    func recordCompletedMilestone(
        _ milestone: Milestone,
        delayNanoseconds: UInt64 = 750_000_000
    ) -> Bool {
        _ = milestone
        guard !isAutomatedSessionProvider() else { return false }

        let shouldTrigger: Bool = lock.withLock {
            let nextCount = preferences.int(UserPreferenceKeys.reviewPromptMilestoneCount, default: 0) + 1
            preferences.set(nextCount, for: UserPreferenceKeys.reviewPromptMilestoneCount)
            guard evaluateEligibilityLocked(milestoneCount: nextCount) else {
                return false
            }
            markRequestedLocked()
            return true
        }

        guard shouldTrigger else { return false }
        let handler = requestReviewHandler
        Task { @MainActor in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            handler()
        }
        return true
    }

    private func evaluateEligibilityLocked(milestoneCount: Int) -> Bool {
        guard !hasPromptedInCurrentSession else { return false }
        guard milestoneCount >= Self.minimumMilestonesRequired else { return false }

        let totalPrompts = preferences.int(UserPreferenceKeys.reviewPromptRequestCount, default: 0)
        guard totalPrompts < Self.maximumLifetimePrompts else { return false }

        let currentVersion = appVersionProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        let lastVersion = preferences.string(UserPreferenceKeys.reviewPromptLastRequestedVersion)
        if !currentVersion.isEmpty, lastVersion == currentVersion {
            return false
        }

        if let lastRequested = preferences.unixDate(for: UserPreferenceKeys.reviewPromptLastRequestedAt) {
            let cooldownSeconds = TimeInterval(Self.cooldownDays) * 86_400
            if nowProvider().timeIntervalSince(lastRequested) < cooldownSeconds {
                return false
            }
        }

        return true
    }

    private func markRequestedLocked() {
        hasPromptedInCurrentSession = true
        preferences.setUnixDate(nowProvider(), for: UserPreferenceKeys.reviewPromptLastRequestedAt)
        preferences.set(appVersionProvider(), for: UserPreferenceKeys.reviewPromptLastRequestedVersion)
        let nextPromptCount = preferences.int(UserPreferenceKeys.reviewPromptRequestCount, default: 0) + 1
        preferences.set(nextPromptCount, for: UserPreferenceKeys.reviewPromptRequestCount)
    }

    private static func defaultIsAutomatedSession() -> Bool {
        let processInfo = ProcessInfo.processInfo
        if processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        if processInfo.environment.keys.contains(where: { $0.hasPrefix("UITEST_") }) {
            return true
        }
        let uiTestArguments = [
            "-ui-testing",
            "-uitest-skip-onboarding",
            "-uitest-reset-state",
            "-uitest-backup-preview",
            "-uitest-allow-clear-without-backup",
            "-uitest-dynamic-type-size"
        ]
        return uiTestArguments.contains { processInfo.arguments.contains($0) }
    }

    @MainActor
    private static func defaultRequestReview() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let activeScene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive }) else {
            return
        }
        AppStore.requestReview(in: activeScene)
    }
}
