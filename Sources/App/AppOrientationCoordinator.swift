import SwiftUI
import UIKit

@MainActor
final class AppOrientationCoordinator {
    static let shared = AppOrientationCoordinator()

    private(set) var activeLandscapeTokens: Set<UUID> = []
    private let isPhoneProvider: () -> Bool
    private let onOrientationMaskChanged: @MainActor (UIInterfaceOrientationMask) -> Void

    init(
        isPhoneProvider: @escaping () -> Bool = { UIDevice.current.userInterfaceIdiom == .phone },
        onOrientationMaskChanged: @escaping @MainActor (UIInterfaceOrientationMask) -> Void = AppOrientationCoordinator.applyOrientationMask
    ) {
        self.isPhoneProvider = isPhoneProvider
        self.onOrientationMaskChanged = onOrientationMaskChanged
    }

    var allowsLandscapeOnPhone: Bool {
        !activeLandscapeTokens.isEmpty
    }

    var supportedOrientations: UIInterfaceOrientationMask {
        guard isPhoneProvider() else {
            return .all
        }
        return allowsLandscapeOnPhone ? .allButUpsideDown : .portrait
    }

    func acquireLandscapeAllowance(id: UUID) {
        let previous = supportedOrientations
        activeLandscapeTokens.insert(id)
        let updated = supportedOrientations
        if updated != previous {
            onOrientationMaskChanged(updated)
        }
    }

    func releaseLandscapeAllowance(id: UUID) {
        let previous = supportedOrientations
        activeLandscapeTokens.remove(id)
        let updated = supportedOrientations
        if updated != previous {
            onOrientationMaskChanged(updated)
        }
    }

    private static func applyOrientationMask(_ mask: UIInterfaceOrientationMask) {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if mask == .portrait, scene.interfaceOrientation.isLandscape {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
            }
        }
    }
}

final class SitekeeperAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        AppOrientationCoordinator.shared.supportedOrientations
    }
}

private struct PhoneLandscapeAllowanceModifier: ViewModifier {
    let isEnabled: Bool
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear {
                sync(isEnabled)
            }
            .onChange(of: isEnabled) { _, enabled in
                sync(enabled)
            }
            .onDisappear {
                AppOrientationCoordinator.shared.releaseLandscapeAllowance(id: token)
            }
    }

    private func sync(_ enabled: Bool) {
        if enabled {
            AppOrientationCoordinator.shared.acquireLandscapeAllowance(id: token)
        } else {
            AppOrientationCoordinator.shared.releaseLandscapeAllowance(id: token)
        }
    }
}

extension View {
    func allowsLandscapeOnPhone(_ enabled: Bool = true) -> some View {
        modifier(PhoneLandscapeAllowanceModifier(isEnabled: enabled))
    }
}
