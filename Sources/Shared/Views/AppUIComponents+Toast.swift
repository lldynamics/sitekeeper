import SwiftUI

struct OperationToastNotice: Identifiable {
    let id = UUID()
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var autoDismissDuration: Duration = .milliseconds(1_600)

    static func info(_ message: String) -> OperationToastNotice {
        OperationToastNotice(message: message)
    }
}

private struct OperationToastBanner: View {
    let notice: OperationToastNotice
    let edge: VerticalEdge
    let action: () -> Void

    // High-contrast bright gold readable on the always-dark toast surface in both Light and Dark modes.
    private static let darkSurfaceActionTint = Color(red: 1.0, green: 0.82, blue: 0.30)

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.actionTitle == nil ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(notice.actionTitle == nil ? Color.white.opacity(0.9) : Self.darkSurfaceActionTint)
                .accessibilityHidden(true)

            Text(notice.message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if let actionTitle = notice.actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.bold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("operation-toast-action")
                .buttonStyle(.plain)
                .foregroundStyle(Self.darkSurfaceActionTint)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, notice.actionTitle == nil ? 9 : 2)
        .background(
            Capsule().fill(Color(red: 0.11, green: 0.13, blue: 0.16).opacity(0.92))
        )
        .overlay(
            Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        .padding(edge == .top ? .top : .bottom, 8)
        .transition(.move(edge: edge == .top ? .top : .bottom).combined(with: .opacity))
    }
}

struct UndoableDeletionAuditContext {
    let summary: String
    var detail: String = ""
    var source: String = ""
}

extension UndoableDeletionAuditContext {
    init(_ context: DataStoreDeletionAuditContext) {
        self.init(summary: context.summary, detail: context.detail, source: context.source)
    }
}

@MainActor
final class UndoableDeletionCoordinator {
    private var pendingCommitTask: Task<Void, Never>?
    private var pendingCommit: (() -> Void)?
    private var pendingNoticeID: UUID?
    private let delay: Duration

    init(delay: Duration = .seconds(4)) {
        self.delay = delay
    }

    func queue(
        notice: Binding<OperationToastNotice?>,
        message: String,
        undoMessage: String = AppLocalization.string("已撤销删除"),
        actionTitle: String = AppLocalization.string("撤销"),
        commit: @escaping () -> Void,
        undo: @escaping () -> Void,
        audit: UndoableDeletionAuditContext? = nil
    ) {
        flushPendingCommit()

        if let audit {
            OperationAuditLog.record(
                action: .delete,
                outcome: .started,
                summary: audit.summary,
                detail: audit.detail,
                source: audit.source
            )
        }

        var banner = OperationToastNotice(message: message, actionTitle: actionTitle, autoDismissDuration: self.delay)
        let noticeID = banner.id
        pendingNoticeID = noticeID
        pendingCommit = {
            if notice.wrappedValue?.id == noticeID { notice.wrappedValue = nil }
            commit()
            if let audit {
                OperationAuditLog.record(
                    action: .delete,
                    outcome: .succeeded,
                    summary: audit.summary,
                    detail: audit.detail,
                    source: audit.source
                )
            }
        }

        let delay = delay
        pendingCommitTask = Task { @MainActor [weak self] in
            guard await DebouncedTask.wait(for: delay), self?.pendingNoticeID == noticeID else { return }
            self?.flushPendingCommit()
        }

        banner.action = { [weak self] in
            guard let self, self.pendingNoticeID == noticeID else { return }
            self.cancelPendingCommit()
            undo()
            if let audit {
                OperationAuditLog.record(
                    action: .delete,
                    outcome: .cancelled,
                    summary: audit.summary,
                    detail: audit.detail,
                    source: audit.source
                )
            }
            notice.wrappedValue = .info(undoMessage)
        }
        notice.wrappedValue = banner
    }

    func flushPendingCommit() {
        let commit = pendingCommit
        cancelPendingCommit()
        commit?()
    }

    func cancelPendingCommit() {
        pendingCommitTask?.cancel()
        pendingCommitTask = nil
        pendingCommit = nil
        pendingNoticeID = nil
    }

    static func restoringItems<Item: Identifiable>(
        snapshot: [Item],
        current: [Item],
        deletedIDs: Set<Item.ID>
    ) -> [Item] where Item.ID: Hashable {
        let snapshotIDs = Set(snapshot.map(\.id))
        var currentByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in snapshot where deletedIDs.contains(item.id) {
            currentByID[item.id] = item
        }
        let newItems = current.filter { !snapshotIDs.contains($0.id) }
        let restoredSnapshotItems = snapshot.compactMap { currentByID[$0.id] }
        return newItems + restoredSnapshotItems
    }
}

struct OperationToastNoticeModifier: ViewModifier {
    @Binding var notice: OperationToastNotice?
    var onDismiss: (() -> Void)? = nil
    var edge: VerticalEdge = .top
    @State private var hideTask: Task<Void, Never>?

    @ViewBuilder
    private var banner: some View {
        if let displayed = notice {
            OperationToastBanner(notice: displayed, edge: edge) {
                guard notice?.id == displayed.id else { return }
                hideTask?.cancel()
                notice = nil
                onDismiss?()
                displayed.action?()
            }
        }
    }

    @ViewBuilder
    private func presenting(_ content: Content) -> some View {
        if edge == .bottom {
            // Reserve the action's own row so an underlying search field cannot take the tap.
            VStack(spacing: 0) {
                content
                banner
            }
        } else {
            content.overlay(alignment: .top) { banner }
        }
    }

    func body(content: Content) -> some View {
        presenting(content)
            .onChange(of: notice?.id) { _, newID in
                hideTask?.cancel()
                guard newID != nil else {
                    onDismiss?()
                    return
                }
                AppHaptics.success()
                let duration = notice?.autoDismissDuration ?? .milliseconds(1_600)
                hideTask = Task { @MainActor in
                    guard await DebouncedTask.wait(for: duration) else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        notice = nil
                    }
                    onDismiss?()
                }
            }
            .animation(.easeOut(duration: 0.2), value: notice?.id)
    }
}

private struct OperationToastMessageBridgeModifier: ViewModifier {
    @Binding var message: String?
    @State private var notice: OperationToastNotice?

    func body(content: Content) -> some View {
        content
            .modifier(OperationToastNoticeModifier(
                notice: $notice,
                onDismiss: {
                    message = nil
                }
            ))
            .onChange(of: message) { _, newValue in
                guard let newValue, !newValue.isEmpty else {
                    notice = nil
                    return
                }
                notice = .info(newValue)
            }
            .onAppear {
                if let message, !message.isEmpty {
                    notice = .info(message)
                }
            }
    }
}

extension View {
    func operationToast(message: Binding<String?>) -> some View {
        modifier(OperationToastMessageBridgeModifier(message: message))
    }

    func operationToast(notice: Binding<OperationToastNotice?>, edge: VerticalEdge = .top) -> some View {
        modifier(OperationToastNoticeModifier(notice: notice, edge: edge))
    }
}
