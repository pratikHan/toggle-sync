/// A store-wide counter that orders local happenings, such as a reply arriving or a fetch starting.
/// It is not wall-clock time: it only has to say which of two things happened first (FR-17).
typealias LogicalTime = UInt64

/// Where an item stands from the user's point of view.
enum ItemStatus: Sendable, Hashable {
    /// Nothing left to do: the server has the user's choice, or there is no choice to send.
    case synced
    /// The user's choice is waiting to be sent, being sent, or waiting for a retry.
    case pending
    /// The server refused the user's latest choice and the policy kept it on screen (FR-12 `keep`).
    case failed
    /// A request for the latest choice was sent and then contact was lost, so the server may or
    /// may not have applied it (FR-14).
    case uncertain
}

/// The one request on the network for an item (FR-6).
struct InFlight<Value: Equatable & Sendable>: Sendable, Equatable {
    /// The user intent that caused this request.
    var generation: Int
    /// The absolute value sent (FR-2).
    var value: Value
    /// 1 for a first try, then 2, 3... while transient failures repeat.
    var attempt: Int
}

/// A count as the server reported it, together with the value the item had when it was counted.
/// Keeping the two together lets the displayed count stay right even when a later reply carries a
/// value but no count (FR-19).
struct CountSnapshot<Value: Equatable & Sendable>: Sendable, Equatable {
    var serverCount: Int
    var value: Value
}

/// What `perform` may report back (FR-3).
struct Reply<Value: Equatable & Sendable>: Sendable, Equatable {
    /// The value the server now holds.
    var value: Value
    var count: Int?
    /// A server version or timestamp that increases with every change, if the API has one.
    var version: Int?
}

/// Everything known about one item. Changed only by ``reduce(_:policy:)``.
struct ItemState<Value: Equatable & Sendable>: Sendable {
    /// What the user last asked for. The UI shows this, and only user actions or a rollback change it.
    var desired: Value
    /// What the server last said, or `nil` when unknown (never fetched, or contact was lost).
    var confirmed: Value?
    /// Increases on every user intent. Requests carry it so replies to older intents can be told apart.
    var generation = 0
    var inFlight: InFlight<Value>?
    var status = ItemStatus.synced
    /// The error behind a `.failed` status.
    var error: (any Error)?
    var count: CountSnapshot<Value>?

    /// The newest server version applied to `confirmed`, if the server sends versions.
    var confirmedVersion: Int?
    /// Fetches that started before this are stale (FR-17): the item has since learned something
    /// newer, or lost track of the server's value through a timeout or a cancel.
    var staleBefore: LogicalTime?

    var isDebouncing = false
    var isRetryScheduled = false
    var isReconciling = false
    /// Transient failures and timeouts in a row. Reset by any answer from the server.
    var consecutiveFailures = 0

    init(desired: Value, confirmed: Value? = nil) {
        self.desired = desired
        self.confirmed = confirmed
    }

    /// Whether something is under way that will report back as an event: a request, a debounce or
    /// retry timer, or a reconcile.
    var isBusy: Bool {
        inFlight != nil || isDebouncing || isRetryScheduled || isReconciling
    }

    /// Whether the server may not hold `desired`. True when `confirmed` is unknown.
    var needsSend: Bool {
        confirmed != desired
    }
}

extension ItemState where Value == Bool {
    /// The count to show: the server's count, adjusted by how the user's choice differs from the
    /// value the server counted with (FR-19). Taps never add up, so fast taps can't make it drift.
    var displayCount: Int? {
        guard let count else { return nil }
        let delta =
            switch (count.value, desired) {
            case (false, true): 1
            case (true, false): -1
            default: 0
            }
        return max(0, count.serverCount + delta)
    }
}
