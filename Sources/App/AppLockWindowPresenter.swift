import SwiftUI
import UIKit

private struct AppLockWindowOverlayRootView: View {
    let appLock: AppLockCoordinator

    var body: some View {
        AppLockOverlayContentView(
            isLocked: appLock.isLocked,
            errorMessage: appLock.errorMessage,
            isAuthenticating: appLock.isAuthenticating,
            unlockIconSystemName: appLock.unlockIconSystemName,
            onUnlock: { appLock.authenticate(userInitiated: true) }
        )
    }
}

struct AppLockWindowPresenter: UIViewRepresentable {
    let appLock: AppLockCoordinator
    let isVisible: Bool
    let tint: Color
    let preferredColorScheme: ColorScheme?
    let preferredLocale: Locale
    var onOverlayWindowStateChange: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window?.windowScene)
            coordinator?.sync()
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.configure(
            appLock: appLock,
            isVisible: isVisible,
            tint: tint,
            preferredColorScheme: preferredColorScheme,
            preferredLocale: preferredLocale,
            onOverlayWindowStateChange: onOverlayWindowStateChange
        )
        coordinator.attach(to: uiView.window?.windowScene)
        coordinator.sync()
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    final class AnchorView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private weak var appLock: AppLockCoordinator?
        private var isVisible = false
        private var tint: Color = .accentColor
        private var preferredColorScheme: ColorScheme?
        private var preferredLocale: Locale = .current
        private var onOverlayWindowStateChange: ((Bool) -> Void)?
        private var isObservingLifecycle = false
        private weak var attachedScene: UIWindowScene?
        private var overlayWindow: UIWindow?
        private var hostingController: UIHostingController<AnyView>?
        private var lastReportedActive = false
        private let notificationCenter: NotificationCenter

        init(notificationCenter: NotificationCenter = .default) {
            self.notificationCenter = notificationCenter
            super.init()
        }

        func configure(
            appLock: AppLockCoordinator,
            isVisible: Bool,
            tint: Color,
            preferredColorScheme: ColorScheme?,
            preferredLocale: Locale,
            onOverlayWindowStateChange: ((Bool) -> Void)?
        ) {
            self.appLock = appLock
            self.isVisible = isVisible
            self.tint = tint
            self.preferredColorScheme = preferredColorScheme
            self.preferredLocale = preferredLocale
            self.onOverlayWindowStateChange = onOverlayWindowStateChange
            startLifecycleObserversIfNeeded()
        }

        func attach(to scene: UIWindowScene?) {
            guard let scene else { return }
            if attachedScene !== scene {
                tearDownOverlayWindow()
                attachedScene = scene
            }
        }

        func sync(forceLayout: Bool = false) {
            guard let appLock, isVisible || appLock.blocksContent else {
                hideOverlay()
                return
            }
            guard let scene = attachedScene ?? activeWindowScene() else {
                reportOverlayWindowActive(false)
                return
            }
            if overlayWindow?.isHidden != false || overlayWindow?.windowScene !== scene {
                for window in scene.windows where window !== overlayWindow && !window.isHidden {
                    window.endEditing(true)
                }
            }
            let overlayView = makeOverlayView(for: appLock)
            let window: UIWindow
            if let existing = overlayWindow, existing.windowScene === scene {
                window = existing
            } else {
                let created = UIWindow(windowScene: scene)
                created.windowLevel = .alert + 1
                created.backgroundColor = .systemBackground
                created.accessibilityViewIsModal = true
                let controller = UIHostingController(rootView: overlayView)
                controller.view.backgroundColor = .systemBackground
                controller.view.accessibilityViewIsModal = true
                created.rootViewController = controller
                overlayWindow = created
                hostingController = controller
                window = created
            }

            hostingController?.rootView = overlayView
            if window.isHidden {
                window.isHidden = false
                window.makeKeyAndVisible()
            }
            if forceLayout {
                window.layoutIfNeeded()
            }
            reportOverlayWindowActive(true)
        }

        func tearDown() {
            stopLifecycleObservers()
            tearDownOverlayWindow()
            attachedScene = nil
            appLock = nil
        }

        private func tearDownOverlayWindow() {
            hideOverlay()
            overlayWindow?.rootViewController = nil
            overlayWindow = nil
            hostingController = nil
        }

        private func startLifecycleObserversIfNeeded() {
            guard !isObservingLifecycle else { return }
            isObservingLifecycle = true
            notificationCenter.addObserver(
                self,
                selector: #selector(handleWillResignActiveNotification(_:)),
                name: UIApplication.willResignActiveNotification,
                object: nil
            )
            for name in [UIApplication.didBecomeActiveNotification, UIScene.didActivateNotification] {
                notificationCenter.addObserver(
                    self, selector: #selector(handleActivation(_:)), name: name, object: nil
                )
            }
        }

        private func stopLifecycleObservers() {
            guard isObservingLifecycle else { return }
            isObservingLifecycle = false
            notificationCenter.removeObserver(self)
        }

        @objc
        nonisolated private func handleWillResignActiveNotification(_ notification: Notification) {
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                presentPrivacyCoverImmediatelyIfEnabled()
            }
        }

        @objc
        private func handleActivation(_ notification: Notification) {
            // SwiftUI can coalesce a brief Face ID interruption. Only release
            // the cover for this window after its own scene becomes active.
            guard let appLock, appLock.isEnabled else { return }
            if let scene = attachedScene {
                guard scene.activationState == .foregroundActive else { return }
                if let activated = notification.object as? UIScene, activated !== scene { return }
            } else if notification.name == UIScene.didActivateNotification {
                return
            }
            appLock.handleScenePhaseChange(.active)
            isVisible = appLock.blocksContent
            sync(forceLayout: true)
        }

        private func presentPrivacyCoverImmediatelyIfEnabled() {
            guard let appLock, appLock.isEnabled else { return }
            appLock.handleWillResignActive()
            isVisible = appLock.blocksContent
            sync(forceLayout: true)
        }

        private func makeOverlayView(for appLock: AppLockCoordinator) -> AnyView {
            AnyView(
                AppLockWindowOverlayRootView(appLock: appLock)
                    .tint(tint)
                    .preferredColorScheme(preferredColorScheme)
                    .environment(\.locale, preferredLocale)
            )
        }

        private func hideOverlay() {
            reportOverlayWindowActive(false)
            guard let overlayWindow, !overlayWindow.isHidden else { return }
            overlayWindow.isHidden = true
            if let scene = attachedScene {
                scene.windows
                    .first(where: { $0 !== overlayWindow && !$0.isHidden })?
                    .makeKey()
            }
        }

        private func reportOverlayWindowActive(_ active: Bool) {
            guard lastReportedActive != active else { return }
            lastReportedActive = active
            let callback = onOverlayWindowStateChange
            DispatchQueue.main.async {
                callback?(active)
            }
        }

        private func activeWindowScene() -> UIWindowScene? {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        }
    }
}
