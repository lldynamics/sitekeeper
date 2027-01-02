import SwiftUI

private struct ProjectDetailListIdentifierKey: EnvironmentKey {
    static let defaultValue = "project-detail-list"
}

extension EnvironmentValues {
    var projectDetailListIdentifier: String {
        get { self[ProjectDetailListIdentifierKey.self] }
        set { self[ProjectDetailListIdentifierKey.self] = newValue }
    }
}

struct ProjectDetailContentView<Header: View, ModePicker: View, Content: View>: View {
    @Environment(\.projectDetailListIdentifier) private var listIdentifier
    @State private var viewport = CGSize.zero
    @State private var consumedRequest: UUID?
    @State private var alignedRequest: UUID?

    private struct ScrollLayout: Equatable {
        let request: UUID?
        let viewport: CGSize
        let wide: Bool
    }

    let isWide: Bool
    let scrollRequest: ProjectDetailAnchorRequest?
    let onVisibleAnchorChange: (ProjectDetailAnchor) -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let modePicker: () -> ModePicker
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if isWide {
                modePicker()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                Divider()
            }

            ScrollViewReader { proxy in
                List {
                    header()
                        .id(ProjectDetailAnchor.overview)
                    if !isWide {
                        modePicker()
                    }
                    content()
                }
                .coordinateSpace(name: ProjectDetailScrollTracking.coordinateSpaceName)
                .accessibilityIdentifier(listIdentifier)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                            viewport = size
                        }
                    }
                }
                .task(id: ScrollLayout(request: scrollRequest?.id, viewport: viewport, wide: isWide)) {
                    await positionList(using: proxy)
                }
                .onPreferenceChange(ProjectDetailAnchorOffsetPreferenceKey.self, perform: trackSections)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.visible)
        }
        .frame(maxWidth: isWide ? 1040 : .infinity, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(isWide ? Color.appCanvasBackground : Color.clear)
    }

    private func trackSections(_ offsets: [ProjectDetailAnchor: CGFloat]) {
        guard isWide else { return }
        if let request = scrollRequest, consumedRequest != request.id {
            // Newly measured rows above a restored section can briefly make a
            // different header visible. Keep the requested picker selection.
            let y = offsets[request.anchor]
            let aligned = y.map { $0 >= 0 && $0 < min(viewport.height, ProjectDetailScrollTracking.topThreshold) } ?? false
            let id = aligned ? request.id : nil
            if alignedRequest != id { alignedRequest = id }
            return
        }
        if let anchor = ProjectDetailScrollTracking.currentAnchor(from: offsets) {
            onVisibleAnchorChange(anchor)
        }
    }

    private func positionList(using proxy: ScrollViewProxy) async {
        guard let request = scrollRequest, consumedRequest != request.id,
              viewport.width > 0, viewport.height > 0 else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        // The first layout of a grouped List estimates off-screen row heights.
        // Re-align only if the measured header missed the target after scrolling.
        let alignment = UnitPoint(x: 0.5, y: 0.1)
        withAnimation(.easeInOut(duration: 0.28)) {
            if request.anchor == .overview {
                proxy.scrollTo(ProjectDetailAnchor.overview, anchor: .top)
            } else {
                proxy.scrollTo(request.anchor.scrollID, anchor: alignment)
            }
        }
        if isWide, request.anchor != .overview {
            for delay in [320, 140] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                if alignedRequest == request.id { break }
                proxy.scrollTo(request.anchor.scrollID, anchor: alignment)
            }
        }
        consumedRequest = request.id
        if isWide { onVisibleAnchorChange(request.anchor) }
    }
}
