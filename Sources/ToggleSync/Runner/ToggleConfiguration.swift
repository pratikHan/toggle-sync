/// How long to wait before each retry (FR-15).
public struct Backoff: Sendable {
    /// The wait before `attempt`, where 2 is the first retry.
    public var delay: @Sendable (_ attempt: Int) -> Duration

    /// Creates a backoff from a function of the attempt number, where 2 is the first retry.
    public init(delay: @escaping @Sendable (_ attempt: Int) -> Duration) {
        self.delay = delay
    }

    /// The same wait before every retry.
    public static func constant(_ delay: Duration) -> Backoff {
        Backoff { _ in delay }
    }

    /// Doubles the wait after every failure, from `base` up to `cap`. With `jitter`, each wait is
    /// a random fraction of that, so many clients that failed together don't retry together.
    public static func exponential(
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
public struct ToggleConfiguration: Sendable {
    /// How long to wait after a tap before the first send, restarted by every tap (FR-8). Zero
    /// sends at once.
    public var debounce: Duration
    /// What to do when the server refuses the user's latest choice.
    public var onFailure: FailurePolicy
    /// Tries per request, counting the first.
    public var maxAttempts: Int
    /// How long to wait before each retry.
    public var backoff: Backoff
    /// How long a request may take before it counts as uncertain (FR-14). `nil` leaves timeouts to
    /// `perform`, such as `URLSession`'s own.
    public var requestTimeout: Duration?
    /// Cancel the request in flight when the user changes their mind (FR-9). Only safe for APIs
    /// where cancelling is harmless, because the server may already have the request.
    public var cancelsInFlight: Bool
    /// Sorts the errors `perform` throws. The default understands `URLError`; see
    /// ``FailureKind/init(classifying:)``.
    public var classify: @Sendable (any Error) -> FailureKind
    /// How many items the store keeps before it forgets idle ones, least recently used first, down
    /// to 90% of the limit (FR-24). An item is only forgotten when it is synced with nothing under way, nothing
    /// outside the store holds its ``ToggleState``, and no stream or publisher follows it. `nil`
    /// keeps every item.
    public var idleItemLimit: Int?

    /// Creates a configuration. The defaults send at once, roll back on failure, and retry
    /// transient failures twice with exponential backoff.
    public init(
        debounce: Duration = .zero,
        onFailure: FailurePolicy = .rollback,
        maxAttempts: Int = 3,
        backoff: Backoff = .exponential(),
        requestTimeout: Duration? = nil,
        cancelsInFlight: Bool = false,
        classify: @escaping @Sendable (any Error) -> FailureKind = { FailureKind(classifying: $0) },
        idleItemLimit: Int? = 1_000
    ) {
        self.debounce = debounce
        self.onFailure = onFailure
        self.maxAttempts = max(1, maxAttempts)
        self.backoff = backoff
        self.requestTimeout = requestTimeout
        self.cancelsInFlight = cancelsInFlight
        self.classify = classify
        self.idleItemLimit = idleItemLimit.map { max(0, $0) }
    }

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
