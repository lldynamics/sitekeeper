import LocalAuthentication
import SwiftUI
import UIKit

enum AppLockEvaluationOutcome: Equatable, Sendable {
    case succeeded
    case unavailable
    case cancelled(message: String)
    case failed(message: String)
}

protocol AppLockAuthEvaluating: Sendable {
    func canEvaluateDeviceOwnerAuthentication() -> Bool
    func evaluateDeviceOwnerAuthentication(localizedReason: String) async -> AppLockEvaluationOutcome
    func preferredUnlockIconSystemName() -> String
}

extension AppLockAuthEvaluating {
    func preferredUnlockIconSystemName() -> String {
        "lock.open.fill"
    }
}

@MainActor
private final class AppAuthenticationSession {
    let context = LAContext()
    func invalidate() { context.invalidate() }
}

struct LocalAuthEvaluator: AppLockAuthEvaluating {
    func canEvaluateDeviceOwnerAuthentication() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func preferredUnlockIconSystemName() -> String {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return "lock.open.fill"
        }
        switch context.biometryType {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        case .none:
            return "lock.open.fill"
        @unknown default:
            return "lock.open.fill"
        }
    }

    @MainActor func evaluateDeviceOwnerAuthentication(localizedReason: String) async -> AppLockEvaluationOutcome {
        let session = AppAuthenticationSession()
        let context = session.context
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return .unavailable
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: localizedReason) { success, error in
                    if success {
                        continuation.resume(returning: .succeeded)
                        return
                    }
                    guard let nsError = error as NSError? else {
                        continuation.resume(returning: .cancelled(message: ""))
                        return
                    }
                    if nsError.domain == LAError.errorDomain,
                       let code = LAError.Code(rawValue: nsError.code),
                       code == .userCancel || code == .systemCancel || code == .appCancel {
                        continuation.resume(returning: .cancelled(message: nsError.localizedDescription))
                    } else {
                        continuation.resume(returning: .failed(message: nsError.localizedDescription))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in session.invalidate() }
        }
    }
}

@MainActor
@Observable
final class AppLockCoordinator {
    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    private(set) var isPrivacyCoverActive: Bool
    private(set) var isAuthenticating = false
    private(set) var hasCancelledAuthentication = false
    private(set) var errorMessage = ""
    private(set) var unlockIconSystemName = "lock.open.fill"

    @ObservationIgnored private var sceneInactive = false
    @ObservationIgnored private var authentication: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lockOnFirstInactive = false

    func waitForAuthentication() async { await authentication?.value }

    private func invalidateAuthentication() {
        generation &+= 1
        authentication?.cancel()
        authentication = nil
        isAuthenticating = false
    }

    private let evaluator: any AppLockAuthEvaluating

    var blocksContent: Bool {
        isEnabled && (isLocked || isPrivacyCoverActive)
    }

    var blocksNavigationAndActions: Bool {
        isEnabled && isLocked
    }

    init(
        isEnabled: Bool,
        evaluator: any AppLockAuthEvaluating = LocalAuthEvaluator()
    ) {
        self.isEnabled = isEnabled
        self.isLocked = isEnabled
        self.isPrivacyCoverActive = isEnabled
        self.evaluator = evaluator
        self.unlockIconSystemName = isEnabled ? evaluator.preferredUnlockIconSystemName() : "lock.open.fill"
    }

    func refreshUnlockIcon() {
        unlockIconSystemName = isEnabled ? evaluator.preferredUnlockIconSystemName() : "lock.open.fill"
    }

    static func canEnrollOnDevice(
        evaluator: any AppLockAuthEvaluating = LocalAuthEvaluator()
    ) -> Bool {
        evaluator.canEvaluateDeviceOwnerAuthentication()
    }

    func syncEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        invalidateAuthentication()
        isEnabled = enabled
        lockOnFirstInactive = enabled
        refreshUnlockIcon()
        if !enabled {
            sceneInactive = false
            isLocked = false
            isPrivacyCoverActive = false
            isAuthenticating = false
            hasCancelledAuthentication = false
            errorMessage = ""
        }
    }

    func handleWillResignActive() {
        handleScenePhaseChange(.inactive)
    }

    func authorizeSettingsChange() async -> AppLockEvaluationOutcome {
        guard !isLocked, !isAuthenticating else { return .cancelled(message: "") }
        let request = generation
        isAuthenticating = true
        defer { if generation == request { isAuthenticating = false } }
        let outcome = await evaluator.evaluateDeviceOwnerAuthentication(
            localizedReason: AppLocalization.string("security.lock.reason")
        )
        guard !Task.isCancelled, generation == request, !isLocked else { return .cancelled(message: "") }
        return outcome
    }

    func handleInitialAppear() {
        guard isEnabled, isLocked else { return }
        authenticate(userInitiated: false)
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        guard isEnabled else {
            if phase == .background, isAuthenticating { invalidateAuthentication() }
            return
        }
        sceneInactive = phase != .active
        switch phase {
        case .inactive:
            isPrivacyCoverActive = true
            if lockOnFirstInactive && !isAuthenticating {
                lockOnFirstInactive = false
                isLocked = true
            }
        case .background:
            lockOnFirstInactive = false
            invalidateAuthentication()
            isLocked = true
            isPrivacyCoverActive = true
            hasCancelledAuthentication = false
            errorMessage = ""
        case .active:
            if isLocked {
                refreshUnlockIcon()
                isPrivacyCoverActive = true
                if !isAuthenticating, !hasCancelledAuthentication {
                    authenticate(userInitiated: false)
                }
            } else {
                isPrivacyCoverActive = false
            }
        @unknown default:
            break
        }
    }

    func authenticate(userInitiated: Bool) {
        guard isEnabled, isLocked else { return }
        if isAuthenticating {
            return
        }
        if !userInitiated && hasCancelledAuthentication {
            return
        }

        isAuthenticating = true
        errorMessage = ""
        let evaluator = self.evaluator
        let reason = AppLocalization.string("security.lock.reason")

        let request = generation
        authentication = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let outcome = await evaluator.evaluateDeviceOwnerAuthentication(localizedReason: reason)
            guard let self, !Task.isCancelled, request == self.generation else { return }
            self.isAuthenticating = false
            guard self.isEnabled else {
                self.isLocked = false
                self.isPrivacyCoverActive = false
                return
            }
            switch outcome {
            case .succeeded:
                self.isLocked = false
                self.isPrivacyCoverActive = self.sceneInactive
                self.hasCancelledAuthentication = false
                self.errorMessage = ""
            case .unavailable:
                self.isLocked = true
                self.isPrivacyCoverActive = true
                self.hasCancelledAuthentication = true
                self.errorMessage = AppLocalization.string("security.lock.recover")
            case .cancelled(let message):
                self.hasCancelledAuthentication = true
                self.errorMessage = message
            case .failed(let message):
                self.hasCancelledAuthentication = true
                self.errorMessage = message
            }
        }
    }
}

struct AppLockOverlayContentView: View {
    let isLocked: Bool
    let errorMessage: String
    let isAuthenticating: Bool
    var unlockIconSystemName: String = "lock.open.fill"
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Color.appPrimaryAction)
                Text(AppLocalization.string("security.lock.title"))
                    .font(.headline)
                if isLocked {
                    if !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.appRisk)
                            .multilineTextAlignment(.center)
                    }
                    Button(action: onUnlock) {
                        Label(AppLocalization.string("security.lock.unlockButton"), systemImage: unlockIconSystemName)
                    }
                    .buttonStyle(.appProminent())
                    .disabled(isAuthenticating)
                }
            }
            .padding(28)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("app-lock-overlay")
    }
}
