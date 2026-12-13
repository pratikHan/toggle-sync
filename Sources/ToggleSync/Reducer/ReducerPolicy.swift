/// What to do when the server refuses the user's latest choice (FR-12).
public enum FailurePolicy: Sendable, Hashable {
    /// Go back to the server's value and report `didRollback`. Falls back to `keep` when the
    /// server's value is unknown, because there is nothing to go back to.
    case rollback
    /// Keep the user's choice on screen, mark it failed, and report `didFail` so the UI can offer
    /// a retry.
    case keep
}

/// The parts of a toggle's configuration that change its rules. Timings live in the runner.
struct ReducerPolicy: Sendable, Hashable {
    /// Wait for a debounce timer before the first send (FR-8).
    var debounces = false
    var onFailure = FailurePolicy.rollback
    /// Tries per request, counting the first, before a transient failure counts as definite and a
    /// timeout is left uncertain (FR-15).
    var maxAttempts = 3
    /// Cancel the request in flight when the user changes their mind (FR-9). Only safe for APIs
    /// where cancelling is harmless, because the server may already have the request.
    var cancelsInFlight = false
    /// The app gave a `reconcile` hook to look up the server's value after a timeout (FR-14).
    var reconciles = false
}
