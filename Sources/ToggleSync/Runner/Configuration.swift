/// How long to wait before each retry (FR-15).
struct Backoff: Sendable {
    /// The wait before `attempt`, where 2 is the first retry.
    var delay: @Sendable (_ attempt: Int) -> Duration

    /// The same wait before every retry.
    static func constant(_ delay: Duration) -> Backoff {
        Backoff { _ in delay }
    }

    /// Doubles the wait after every failure, from `base` up to `cap`. With `jitter`, each wait is
    /// a random fraction of that, so many clients that failed together don't retry together.
    static func exponential(
        base: Duration = .milliseconds(500),
        cap: Duration = .seconds(30),
        jitter: Bool = true
    ) -> Backoff {
        Backoff { attempt in
            let doublings = min(max(attempt - 2, 0), 30)
            let delay = min(cap, base * (1 << doublings))
            return jitter ? delay * Double.random(in: 0...1) : delay
        }
    }
}

/// How a toggle sends, waits and retries.
struct Configuration: Sendable {
    /// How long to wait after a tap before the first send, restarted by every tap (FR-8). Zero
    /// sends at once.
    var debounce = Duration.zero
    var onFailure = FailurePolicy.rollback
    /// Tries per request, counting the first.
    var maxAttempts = 3
    var backoff = Backoff.exponential()
    /// How long a request may take before it counts as uncertain (FR-14). `nil` leaves timeouts to
    /// `perform`, such as `URLSession`'s own.
    var requestTimeout: Duration?
    /// Cancel the request in flight when the user changes their mind (FR-9).
    var cancelsInFlight = false
    /// Sorts the errors `perform` throws. The default understands `URLError`.
    var classify: @Sendable (any Error) -> FailureKind = { FailureKind(classifying: $0) }

    func reducerPolicy(reconciles: Bool) -> ReducerPolicy {
        ReducerPolicy(
            debounces: debounce > .zero,
            onFailure: onFailure,
            maxAttempts: maxAttempts,
            cancelsInFlight: cancelsInFlight,
            reconciles: reconciles
        )
    }
}
