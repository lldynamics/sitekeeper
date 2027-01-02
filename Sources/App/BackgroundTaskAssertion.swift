import UIKit

/// Keeps the process running while the final save finishes after the app leaves the foreground.
/// The system may expire the assertion early; it is then released without being ended twice.
@MainActor
struct BackgroundTaskAssertion {
    var begin: @MainActor (String, @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    var end: @MainActor (UIBackgroundTaskIdentifier) -> Void

    static let application = BackgroundTaskAssertion(
        begin: { UIApplication.shared.beginBackgroundTask(withName: $0, expirationHandler: $1) },
        end: { UIApplication.shared.endBackgroundTask($0) }
    )

    func run(named name: String, _ work: () async -> Void) async {
        let token = Token(end: end)
        token.start(begin(name) { token.finish() })
        defer { token.finish() }
        await work()
    }

    @MainActor
    private final class Token {
        private var identifier = UIBackgroundTaskIdentifier.invalid
        private var finished = false
        private let end: @MainActor (UIBackgroundTaskIdentifier) -> Void

        init(end: @escaping @MainActor (UIBackgroundTaskIdentifier) -> Void) {
            self.end = end
        }

        func start(_ value: UIBackgroundTaskIdentifier) {
            guard value != .invalid else { return }
            if finished {
                end(value)
            } else {
                identifier = value
            }
        }

        func finish() {
            guard !finished else { return }
            finished = true
            let value = identifier
            identifier = .invalid
            if value != .invalid { end(value) }
        }
    }
}
