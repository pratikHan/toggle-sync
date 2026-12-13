/// How a request failed, decided from the error `perform` threw by
/// ``ToggleConfiguration/classify``.
public enum FailureKind: Sendable, Hashable {
    /// The server definitely did not apply the change: an HTTP 4xx/5xx, or an error before sending.
    case definite
    /// A failure worth retrying, such as a 503 or no connection before sending (FR-15).
    case transient
    /// The request may have reached the server, but no answer came back: a timeout or a dropped
    /// connection after sending (FR-14).
    case uncertain
}

/// How fresh fetched data is, so a fetch that started before a confirmation can't overwrite it
/// (FR-17).
struct IngestStamp: Sendable, Hashable {
    /// When the fetch started. Always available.
    var startedAt: LogicalTime
    /// The server's version of the item, if the API has one. A fetch is stale if either its
    /// version or its start time says so.
    var version: Int?
}

/// Something that happened to an item.
enum ItemEvent<Value: Equatable & Sendable>: Sendable {
    /// The user asked for `value` (FR-5).
    case intent(Value)
    /// The user asked to try again after a `.failed` or `.uncertain` status (FR-12 `keep`).
    case retry
    /// The debounce timer started for `generation` ran out (FR-8).
    case debounceFired(generation: Int)
    /// The backoff timer after a transient failure ran out (FR-15).
    case retryFired
    /// The request for `generation` succeeded. A `nil` reply means the requested value was applied
    /// (FR-3).
    case succeeded(generation: Int, reply: ToggleReply<Value>?)
    /// The request for `generation` failed.
    case failed(generation: Int, error: any Error, kind: FailureKind)
    /// The `reconcile` hook reported the server's value (FR-14).
    case reconciled(Value)
    /// The `reconcile` hook failed.
    case reconcileFailed(any Error)
    /// A feed or detail fetch brought the server's value (FR-16).
    case ingest(Value, count: Int?, stamp: IngestStamp)
}
