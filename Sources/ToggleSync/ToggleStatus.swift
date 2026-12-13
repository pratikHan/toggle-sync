/// Where an item stands from the user's point of view.
public enum ToggleStatus: Sendable, Hashable {
    /// Nothing left to do: the server has the user's choice, or there is no choice to send.
    case synced
    /// The user's choice is waiting to be sent, being sent, or waiting for a retry.
    case pending
    /// The server refused the user's latest choice and the failure policy is
    /// ``FailurePolicy/keep``. Offer a retry.
    case failed
    /// The user's latest choice was sent and then contact was lost, so the server may or may not
    /// have applied it (FR-14).
    case uncertain
}

/// What `perform` may report back (FR-3).
public struct ToggleReply<Value: Equatable & Sendable>: Sendable, Equatable {
    /// The value the server now holds.
    public var value: Value
    /// The server's count for the item, such as its number of likes, if the reply has one.
    public var count: Int?
    /// A server version or timestamp that increases with every change, if the API has one. Used to
    /// spot stale fetches.
    public var version: Int?

    /// Creates a reply.
    public init(value: Value, count: Int? = nil, version: Int? = nil) {
        self.value = value
        self.count = count
        self.version = version
    }
}

/// An item's state at one moment, for reading outside SwiftUI.
public struct ToggleSnapshot: Sendable {
    /// The value to show: the user's latest choice.
    public var isOn: Bool
    /// The count to show, adjusted for a choice the server hasn't confirmed yet (FR-19). `nil` until
    /// the server reports a count.
    public var count: Int?
    /// Where the item stands.
    public var status: ToggleStatus
    /// Why the item is ``ToggleStatus/failed``.
    public var error: (any Error)?

    /// The user's choice is on its way to the server.
    public var isPending: Bool { status == .pending }
    /// Contact was lost after sending the user's choice.
    public var isUncertain: Bool { status == .uncertain }
    /// The server refused the user's choice.
    public var isFailed: Bool { status == .failed }
}
