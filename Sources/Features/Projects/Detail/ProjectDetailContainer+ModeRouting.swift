import SwiftUI

extension ProjectDetailContainer {
    func openMode(_ mode: ProjectDetailMode, prefersInlineSections: Bool, isUserInitiated: Bool = true) {
        routeState.selectMode(mode, anchor: Self.anchor(for: mode), prefersInlineSections: prefersInlineSections,
                              isUserInitiated: isUserInitiated)
    }

    func syncSingleCanvasAnchorIfNeeded(for mode: ProjectDetailMode) {
        guard usesSingleCanvasLayoutOnPad else { return }
        routeState.requestAnchorScroll(Self.anchor(for: mode))
    }

    static func anchor(for mode: ProjectDetailMode) -> ProjectDetailAnchor {
        switch mode {
        case .overview:
            .overview
        case .records:
            .records
        case .assets:
            .assets
        case .finance:
            .finance
        case .timeline:
            .timeline
        }
    }

    func usesInlineDetailLayout(for availableWidth: CGFloat) -> Bool {
        usesSingleCanvasLayoutOnPad && availableWidth >= 600
    }
}
