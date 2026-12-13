import Foundation
import Testing

@testable import ToggleSync

/// A `perform` whose calls wait until the test answers them, in any order.
final class ScriptedServer: @unchecked Sendable {
    struct Call {
        var id: String
        var value: Bool
        var onMainThread: Bool
        var wasCancelled = false
        var isAnswered = false
    }

    private let lock = NSLock()
    private var calls: [Call] = []
    private var continuations: [Int: CheckedContinuation<ToggleReply<Bool>?, any Error>] = [:]
    private var ignoringCancellation = false

    var callCount: Int { lock.withLock { calls.count } }

    /// When true, cancelled calls keep waiting for an answer, like an API that doesn't support
    /// cancellation.
    var ignoresCancellation: Bool {
        get { lock.withLock { ignoringCancellation } }
        set { lock.withLock { ignoringCancellation = newValue } }
    }

    subscript(index: Int) -> Call { lock.withLock { calls[index] } }

    func perform(_ id: String, _ value: Bool) async throws -> ToggleReply<Bool>? {
        let index = lock.withLock {
            calls.append(Call(id: id, value: value, onMainThread: Thread.isMainThread))
            return calls.count - 1
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                register(index, continuation)
            }
        } onCancel: {
            if ignoresCancellation {
                lock.withLock { calls[index].wasCancelled = true }
            } else {
                answer(index, cancelled: true) { $0.resume(throwing: CancellationError()) }
            }
        }
    }

    func succeed(_ index: Int, _ reply: ToggleReply<Bool>? = nil) {
        answer(index) { $0.resume(returning: reply) }
    }

    func fail(_ index: Int, _ error: any Error) {
        answer(index) { $0.resume(throwing: error) }
    }

    private func register(_ index: Int, _ continuation: CheckedContinuation<ToggleReply<Bool>?, any Error>) {
        lock.lock()
        defer { lock.unlock() }
        if Task.isCancelled, !ignoringCancellation {
            calls[index].wasCancelled = true
            calls[index].isAnswered = true
            continuation.resume(throwing: CancellationError())
        } else {
            continuations[index] = continuation
        }
    }

    private func answer(
        _ index: Int,
        cancelled: Bool = false,
        _ resume: (CheckedContinuation<ToggleReply<Bool>?, any Error>) -> Void
    ) {
        let continuation = lock.withLock {
            let continuation = continuations.removeValue(forKey: index)
            if continuation != nil {
                calls[index].isAnswered = true
                calls[index].wasCancelled = cancelled
            }
            return continuation
        }
        continuation.map(resume)
    }
}

/// Waits, in real time, until `condition` holds. Records an issue if it doesn't within `timeout`.
@MainActor
func waitUntil(
    timeout: Duration = .seconds(2),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Timed out waiting for condition", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

/// Gives started tasks time to run, for tests that check nothing else happens.
func letTasksRun() async {
    try? await Task.sleep(for: .milliseconds(30))
}
