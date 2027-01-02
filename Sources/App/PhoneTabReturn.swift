import SwiftUI
import UIKit

// Each tab owns its target. A covered root may no longer be receiving SwiftUI updates,
// so observe the token on the outer container, and keep only a weak navigation reference.
@MainActor
private final class PhoneTabTarget {
    let tab: Tab
    weak var navigation: UINavigationController?
    var returnFromDetail: () -> Bool = { false }

    init(tab: Tab) {
        self.tab = tab
    }

    func activate() {
        if returnFromDetail() { return }
        guard let navigation, navigation.transitionCoordinator == nil else { return }
        let animated = !UIAccessibility.isReduceMotionEnabled
        if navigation.viewControllers.count > 1 {
            navigation.popToRootViewController(animated: animated)
            return
        }
        guard let root = navigation.topViewController?.viewIfLoaded,
              let scroll = primaryScroll(in: root) else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top),
                                animated: animated)
    }

    // Restrict lookup to this root. Skip hidden panes, text editors and horizontal chip lists.
    private func primaryScroll(in view: UIView) -> UIScrollView? {
        guard view.window != nil, !view.isHidden, view.alpha > 0.01, view.bounds.width > 0 else { return nil }
        if let scroll = view as? UIScrollView, !(scroll is UITextView), scroll.isScrollEnabled,
           scroll.alwaysBounceVertical || scroll.contentSize.height > scroll.bounds.height {
            return scroll
        }
        return view.subviews.compactMap { primaryScroll(in: $0) }.max {
            $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height
        }
    }
}

private struct PhoneTabTargetKey: EnvironmentKey {
    static let defaultValue: PhoneTabTarget? = nil
}

private extension EnvironmentValues {
    var phoneTabTarget: PhoneTabTarget? {
        get { self[PhoneTabTargetKey.self] }
        set { self[PhoneTabTargetKey.self] = newValue }
    }
}

struct PhoneTabReturnScope: ViewModifier {
    @State private var target: PhoneTabTarget
    let token: Int

    init(tab: Tab, token: Int) {
        _target = State(initialValue: PhoneTabTarget(tab: tab))
        self.token = token
    }

    func body(content: Content) -> some View {
        content
            .environment(\.phoneTabTarget, target)
            .onChange(of: token) { _, _ in target.activate() }
    }
}

private struct PhoneTabAnchor: UIViewControllerRepresentable {
    @Environment(\.phoneTabTarget) private var target
    let tab: Tab
    let returnFromDetail: () -> Bool

    final class Anchor: UIViewController {
        weak var target: PhoneTabTarget?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            target?.navigation = navigationController
        }
    }

    func makeUIViewController(context: Context) -> Anchor { Anchor() }

    func updateUIViewController(_ controller: Anchor, context: Context) {
        guard let target, target.tab == tab else { return }
        controller.target = target
        target.returnFromDetail = returnFromDetail
        if let navigation = controller.navigationController {
            target.navigation = navigation
        }
    }
}

extension View {
    func phoneTabRoot(_ tab: Tab, returnFromDetail: @escaping () -> Bool = { false }) -> some View {
        background {
            PhoneTabAnchor(tab: tab, returnFromDetail: returnFromDetail)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}
