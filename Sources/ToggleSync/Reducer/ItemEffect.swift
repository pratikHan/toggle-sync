/// Something the app may want to react to, such as a toast, a haptic or an analytics event (FR-23).
/// Only ever reported for the user's latest intent (FR-13).
enum ItemOutcome<Value: Equatable & Sendable>: Sendable {
    /// The server confirmed `value`, which is what the user wants.
    case didConfirm(Value)
    /// The server refused the user's choice, and the choice stays on screen as failed.
    case didFail(any Error)
    /// The server refused the user's choice, and the item went back to the server's value.
    case didRollback(any Error)
    /// Contact was lost after sending the user's choice.
    case becameUncertain
}

/// Work the reducer asks for. The effect runner does it and reports back with an ``ItemEvent``.
enum ItemEffect<Value: Equatable & Sendable>: Sendable {
    /// Call `perform` with `value`, then report `.succeeded` or `.failed` for `generation`.
    case send(generation: Int, value: Value, attempt: Int)
    /// Start, or restart, the debounce timer, then report `.debounceFired(generation:)`.
    case startDebounce(generation: Int)
    /// Wait the backoff for `attempt`, then report `.retryFired`.
    case scheduleRetry(attempt: Int)
    /// Cancel the request for `generation`. Its result, if any, is ignored (FR-9).
    case cancel(generation: Int)
    /// Call the `reconcile` hook, then report `.reconciled` or `.reconcileFailed`.
    case reconcile
    /// Tell the app.
    case notify(ItemOutcome<Value>)
}
