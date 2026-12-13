extension ToggleSync {
    /// The item's observable state for SwiftUI (FR-21). The same object every time for the same
    /// item, and views reading it redraw only when that item changes.
    public subscript(id: ID) -> ToggleState {
        if let state = states[id] {
            return state
        }
        let state = ToggleState(snapshot(id))
        states[id] = state
        return state
    }

    /// The item's state now and after every visible change, for UIKit or any async code (FR-22).
    /// Keeps only the newest state if the consumer falls behind.
    public func updates(for id: ID) -> AsyncStream<ToggleSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.yield(snapshot(id))
            let token = itemSubscribers[id, default: Subscribers()].add(continuation)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in
                    self?.itemSubscribers[id]?.remove(token)
                    if self?.itemSubscribers[id]?.isEmpty == true {
                        self?.itemSubscribers[id] = nil
                    }
                }
            }
        }
    }

    /// The ID of every item whose visible state changes, such as to reload a table row (FR-22).
    public var changes: AsyncStream<ID> {
        AsyncStream { continuation in
            let token = changeSubscribers.add(continuation)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.changeSubscribers.remove(token) }
            }
        }
    }

    /// Confirmations, failures, rollbacks and lost contact, for toasts, haptics and analytics
    /// (FR-23). Each access returns a new stream that receives every event from then on.
    ///
    /// ```swift
    /// for await event in likes.events {
    ///     if case .didRollback(_, let error) = event { showToast(error) }
    /// }
    /// ```
    public var events: AsyncStream<ToggleEvent<ID>> {
        AsyncStream { continuation in
            let token = eventSubscribers.add(continuation)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.eventSubscribers.remove(token) }
            }
        }
    }

    /// Open streams, for tests.
    var subscriberCount: Int {
        itemSubscribers.values.reduce(0) { $0 + $1.count } + changeSubscribers.count + eventSubscribers.count
    }

    func itemChanged(_ id: ID) {
        let snapshot = snapshot(id)
        states[id]?.apply(snapshot)
        itemSubscribers[id]?.yield(snapshot)
        changeSubscribers.yield(id)
        #if canImport(Combine)
            subjects[id]?.send(snapshot)
        #endif
    }

    func send(_ event: ToggleEvent<ID>) {
        eventSubscribers.yield(event)
        #if canImport(Combine)
            eventSubject.send(event)
        #endif
    }
}
