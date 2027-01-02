import Testing
@testable import sitekeeper

/// .serialized only orders tests inside a single suite. Attachment roots, the
/// default store and preference overrides also need exclusion across suites.
/// Acquire once per leaf case, including its fixture initializer and teardown.
struct SharedSandbox: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? nil : self
    }

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        try await Self.gate.run(function)
    }

    private static let gate = Gate()

    private actor Gate {
        private var held = false
        private var queue: [CheckedContinuation<Void, Never>] = []

        func run(_ body: @Sendable () async throws -> Void) async throws {
            if held {
                await withCheckedContinuation { queue.append($0) }
            }
            held = true
            defer {
                if queue.isEmpty {
                    held = false
                } else {
                    queue.removeFirst().resume()
                }
            }
            try Task.checkCancellation()
            let preferences = UserPreferencesStore.shared
            let key = TransferLimitPolicy.profileUserDefaultsKey
            let original = preferences.object(for: key) as? String
            defer {
                if preferences.object(for: key) as? String != original {
                    if let original {
                        preferences.set(original, for: key)
                    } else {
                        preferences.removeObject(for: key)
                    }
                }
            }
            try await body()
        }
    }
}
