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

    private typealias Answer = Result<ToggleReply<Bool>?, any Error>

    private let lock = NSLock()
    private var calls: [Call] = []
    private var continuations: [Int: CheckedContinuation<ToggleReply<Bool>?, any Error>] = [:]
    /// Answers given after a call was counted but before it started waiting.
    private var earlyAnswers: [Int: Answer] = [:]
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
                answer(index, .failure(CancellationError()), cancelled: true)
            }
        }
    }

    func succeed(_ index: Int, _ reply: ToggleReply<Bool>? = nil) {
        answer(index, .success(reply))
    }

    func fail(_ index: Int, _ error: any Error) {
        answer(index, .failure(error))
    }

    private func register(_ index: Int, _ continuation: CheckedContinuation<ToggleReply<Bool>?, any Error>) {
        lock.lock()
        defer { lock.unlock() }
        if let early = earlyAnswers.removeValue(forKey: index) {
            continuation.resume(with: early)
        } else if Task.isCancelled, !ignoringCancellation {
            calls[index].wasCancelled = true
            calls[index].isAnswered = true
            continuation.resume(throwing: CancellationError())
        } else {
            continuations[index] = continuation
        }
    }

    /// Answers a call once. A call that isn't waiting yet gets the answer when it starts to.
    private func answer(_ index: Int, _ answer: Answer, cancelled: Bool = false) {
        let continuation = lock.withLock { () -> CheckedContinuation<ToggleReply<Bool>?, any Error>? in
            guard !calls[index].isAnswered else { return nil }
            calls[index].isAnswered = true
            calls[index].wasCancelled = cancelled
            guard let continuation = continuations.removeValue(forKey: index) else {
                earlyAnswers[index] = answer
                return nil
            }
            return continuation
        }
        continuation?.resume(with: answer)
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
