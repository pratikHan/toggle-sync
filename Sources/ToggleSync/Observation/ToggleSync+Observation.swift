extension ToggleSync {
    /// The item's observable state for SwiftUI (FR-21). The same object every time for the same
    /// item, and views reading it redraw only when that item changes.
    ///
    /// Pass it into the view that shows it, as a property, rather than looking it up inside
    /// `body`. While a view holds it, the store knows the item is on screen and never forgets it
    /// (FR-24).
    public subscript(id: ID) -> ToggleState {
        touch(id)
        if let state = states[id] {
            return state
        }
        let state = ToggleState(currentSnapshot(id))
        states[id] = state
        evictIfNeeded()
        return state
    }

    /// The item's state now and after every visible change, for UIKit or any async code (FR-22).
    /// Keeps only the newest state if the consumer falls behind.
    public func updates(for id: ID) -> AsyncStream<ToggleSnapshot> {
        touch(id)
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            continuation.yield(currentSnapshot(id))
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
        touchIfKnown(id)
        let snapshot = currentSnapshot(id)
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
