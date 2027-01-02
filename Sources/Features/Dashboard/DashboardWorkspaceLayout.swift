import SwiftUI

struct DashboardWidthReader: View {
    @Binding var width: CGFloat

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, newWidth in width = newWidth }
        }
    }
}

struct DashboardPadHeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// Keep the three child owners in declaration order: header, scrolling columns, risk strip.
// Place risk labels below search visually, without moving or recreating either owner.
// Only the columns consume the viewport's remaining height.
struct DashboardIndependentWorkspaceLayout: Layout {
    let viewportSize: CGSize
    let minimumPaneHeight: CGFloat
    let spacing: CGFloat

    private struct Measurements {
        let width: CGFloat
        let headerHeight: CGFloat
        let paneHeight: CGFloat
        let riskHeight: CGFloat

        func totalHeight(spacing: CGFloat) -> CGFloat {
            headerHeight + paneHeight + riskHeight + spacing * 2
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = measurements(proposedWidth: proposal.width, subviews: subviews)
        return CGSize(width: sizes.width, height: sizes.totalHeight(spacing: spacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measurements(proposedWidth: bounds.width, subviews: subviews)
        let heights = [sizes.headerHeight, sizes.paneHeight, sizes.riskHeight]
        var y = bounds.minY
        for index in [0, 2, 1] {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: sizes.width, height: heights[index]))
            y += heights[index] + spacing
        }
    }

    private func measurements(proposedWidth: CGFloat?, subviews: Subviews) -> Measurements {
        let width = proposedWidth.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? max(0, viewportSize.width)
        let intrinsicProposal = ProposedViewSize(width: width, height: nil)
        let headerHeight = subviews[0].sizeThatFits(intrinsicProposal).height
        let riskHeight = subviews[2].sizeThatFits(intrinsicProposal).height
        let paneHeight = max(minimumPaneHeight, viewportSize.height - headerHeight - riskHeight - spacing * 2)
        return Measurements(width: width, headerHeight: headerHeight, paneHeight: paneHeight, riskHeight: riskHeight)
    }
}
