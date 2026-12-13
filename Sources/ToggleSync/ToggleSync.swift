#if canImport(Combine)
    import Combine
#endif

/// Correct optimistic toggles, such as like, favorite or bookmark, for every item of one kind.
///
/// Declare once how to set the value on the server, then call ``toggle(_:)``. The new value shows
/// at once; requests are combined so at most one per item is on the network, replies to older taps
/// can't flip the value back, and failures roll back or stay for a retry.
///
/// Create one store per kind of toggle and share it across screens, so an item shows the same
/// state in a feed, on its detail screen and anywhere else (FR-20).
///
/// ```swift
/// let likes = ToggleSync<Post.ID>(name: "like") { id, liked in
///     let response = try await api.setLike(postID: id, liked: liked)
///     return ToggleReply(value: response.liked, count: response.likeCount)
/// }
///
/// likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
/// likes.toggle(post.id)
/// ```
@MainActor
public final class ToggleSync<ID: Hashable & Sendable> {
    /// How a toggle sends, waits and retries.
    public typealias Configuration = ToggleConfiguration

    /// Sets an item's value on the server, and optionally reports what the server now holds.
    ///
    /// It sets an absolute value, never "flip", so it is safe to repeat: a retry, or a request
    /// after a timeout, can't undo the user's choice (FR-2). Return `nil` when the response has
    /// nothing to report; success then means the requested value was applied (FR-3).
    public typealias Perform = @Sendable (_ id: ID, _ isOn: Bool) async throws -> ToggleReply<Bool>?

    /// Looks up an item's value on the server, to settle a request that timed out (FR-14).
    public typealias Reconcile = @Sendable (_ id: ID) async throws -> Bool

    /// The kind of toggle, such as "like".
    public let name: String

    let engine: ToggleEngine<ID, Bool>

    // Observation (see ToggleSync+Observation.swift).
    var states: [ID: ToggleState] = [:]
    var itemSubscribers: [ID: Subscribers<ToggleSnapshot>] = [:]
    var changeSubscribers = Subscribers<ID>()
    var eventSubscribers = Subscribers<ToggleEvent<ID>>()
    #if canImport(Combine)
        var subjects: [ID: CurrentValueSubject<ToggleSnapshot, Never>] = [:]
        let eventSubject = PassthroughSubject<ToggleEvent<ID>, Never>()
    #endif

    // Eviction (see ToggleSync+Eviction.swift).
    let idleItemLimit: Int?
    /// Every item the store tracks, with when it was last used.
    var lastUsed: [ID: UInt64] = [:]
    /// Uses in order, oldest first. An entry is stale once the item is used again or forgotten.
    var useLog: [(order: UInt64, id: ID)] = []
    var useCount: UInt64 = 0
    /// Set when too few items could be forgotten, so the store isn't scanned again until it grows.
    var evictionPausedBelow = 0

    /// Creates a store.
    ///
    /// - Parameters:
    ///   - name: The kind of toggle, such as "like".
    ///   - configuration: How to send, wait and retry.
    ///   - clock: The clock for debounce, backoff and timeouts. Replace it in tests.
    ///   - reconcile: Looks up an item's value after a timeout. Without it, the value is sent again,
    ///     which is safe because it is absolute.
    ///   - perform: Sets an item's value on the server. Runs off the main actor.
    public init(
        name: String,
        configuration: Configuration = Configuration(),
        clock: any Clock<Duration> = ContinuousClock(),
        reconcile: Reconcile? = nil,
        perform: @escaping Perform
    ) {
        self.name = name
        idleItemLimit = configuration.idleItemLimit
        engine = ToggleEngine(configuration: configuration, clock: clock, perform: perform, reconcile: reconcile)
        engine.onChange = { [weak self] id in
            self?.itemChanged(id)
        }
        engine.onOutcome = { [weak self] id, outcome in
            self?.send(ToggleEvent(outcome, for: id))
        }
    }

    /// Creates a store whose `perform` returns nothing. Success means the requested value was
    /// applied.
    public convenience init(
        name: String,
        configuration: Configuration = Configuration(),
        clock: any Clock<Duration> = ContinuousClock(),
        reconcile: Reconcile? = nil,
        perform: @escaping @Sendable (_ id: ID, _ isOn: Bool) async throws -> Void
    ) {
        self.init(name: name, configuration: configuration, clock: clock, reconcile: reconcile) { id, isOn in
            try await perform(id, isOn)
            return nil
        }
    }

    // MARK: - User intent

    /// Flips the item's value at once and sends it. An item the store has never seen counts as off.
    public func toggle(_ id: ID) {
        set(id, to: !isOn(id))
    }

    /// Sets the item's value at once and sends it, unless the server already has it (FR-5, FR-7).
    public func set(_ id: ID, to isOn: Bool) {
        touch(id)
        engine.handle(.intent(isOn), for: id)
        evictIfNeeded()
    }

    /// Sends the user's choice again after it ``ToggleStatus/failed`` or became
    /// ``ToggleStatus/uncertain``. Does nothing otherwise.
    public func retry(_ id: ID) {
        touchIfKnown(id)
        engine.handle(.retry, for: id)
    }

    // MARK: - Server data

    /// Records an item's value from a feed or detail fetch (FR-16).
    ///
    /// The server's value is noted, and also shown unless the user's own choice is on its way.
    /// Data from a fetch that started before the item last heard from the server is ignored
    /// (FR-17).
    ///
    /// - Parameters:
    ///   - id: The item.
    ///   - isOn: The item's value on the server.
    ///   - count: The server's count for the item, such as its number of likes.
    ///   - version: A server version or timestamp that increases with every change, if the API
    ///     has one.
    ///   - stamp: When the fetch started, from ``FetchStamp/now()``. Without one, the data counts
    ///     as fetched just now, so it can overwrite a toggle confirmed while the fetch was on its
    ///     way. Pass one whenever a fetch can overlap a toggle.
    public func ingest(
        _ id: ID,
        isOn: Bool,
        count: Int? = nil,
        version: Int? = nil,
        fetchedAt stamp: FetchStamp? = nil
    ) {
        record(id, isOn: isOn, count: count, version: version, stamp: stamp ?? .now())
        evictIfNeeded()
    }

    /// Records many items' values from one fetch (FR-18). See ``ingest(_:isOn:count:version:fetchedAt:)``.
    public func ingest(_ values: [ID: Bool], fetchedAt stamp: FetchStamp? = nil) {
        let stamp = stamp ?? .now()
        for (id, isOn) in values {
            record(id, isOn: isOn, count: nil, version: nil, stamp: stamp)
        }
        evictIfNeeded()
    }

    /// Records many items' values and counts from one fetch (FR-18). See
    /// ``ingest(_:isOn:count:version:fetchedAt:)``.
    public func ingest(_ entries: [(id: ID, isOn: Bool, count: Int?)], fetchedAt stamp: FetchStamp? = nil) {
        let stamp = stamp ?? .now()
        for entry in entries {
            record(entry.id, isOn: entry.isOn, count: entry.count, version: nil, stamp: stamp)
        }
        evictIfNeeded()
    }

    private func record(_ id: ID, isOn: Bool, count: Int?, version: Int?, stamp: FetchStamp) {
        touch(id)
        engine.handle(.ingest(isOn, count: count, stamp: IngestStamp(startedAt: stamp.time, version: version)), for: id)
    }

    // MARK: - Reading

    /// The value to show for the item: the user's latest choice, or the server's value if there is
    /// none. Off for an item the store has never seen.
    public func isOn(_ id: ID) -> Bool {
        touchIfKnown(id)
        return engine[id]?.desired ?? false
    }

    /// The count to show for the item, adjusted for a choice the server hasn't confirmed yet
    /// (FR-19). `nil` until the server reports a count.
    public func count(_ id: ID) -> Int? {
        touchIfKnown(id)
        return engine[id]?.displayCount
    }

    /// Everything about the item at this moment.
    public func snapshot(_ id: ID) -> ToggleSnapshot {
        touchIfKnown(id)
        return currentSnapshot(id)
    }

    func currentSnapshot(_ id: ID) -> ToggleSnapshot {
        guard let state = engine[id] else {
            return ToggleSnapshot(isOn: false, count: nil, status: .synced, error: nil)
        }
        return ToggleSnapshot(isOn: state.desired, count: state.displayCount, status: state.status, error: state.error)
    }
}
