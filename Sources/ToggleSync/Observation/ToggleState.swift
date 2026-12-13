import Observation

/// One item's state for SwiftUI, from ``ToggleSync/subscript(_:)``.
///
/// Each item has its own object, and a property only changes when its value does, so a view that
/// reads one item redraws for that item alone, not for every toggle in a feed (NFR-5).
///
/// Pass it into the view that shows it, so the view holds it while on screen and the store never
/// forgets the item from under it:
///
/// ```swift
/// struct LikeButton: View {
///     let state: ToggleState          // likes[post.id], from the parent
///     let toggle: () -> Void
///
///     var body: some View {
///         Button(action: toggle) {
///             Label("\(state.count ?? 0)", systemImage: state.isOn ? "heart.fill" : "heart")
///         }
///         .opacity(state.isUncertain ? 0.6 : 1)
///         .accessibilityValue(state.accessibilityValue)
///     }
/// }
///
/// LikeButton(state: likes[post.id]) { likes.toggle(post.id) }
/// ```
@Observable
@MainActor
public final class ToggleState {
    /// The value to show: the user's latest choice.
    public private(set) var isOn: Bool
    /// The count to show, adjusted for a choice the server hasn't confirmed yet. `nil` until the
    /// server reports a count.
    public private(set) var count: Int?
    /// Where the item stands.
    public private(set) var status: ToggleStatus
    /// Why the item is ``ToggleStatus/failed``.
    public private(set) var error: (any Error)?

    /// The user's choice is on its way to the server.
    public var isPending: Bool { status == .pending }
    /// Contact was lost after sending the user's choice. Consider showing the value dimmed.
    public var isUncertain: Bool { status == .uncertain }
    /// The server refused the user's choice. Consider offering a retry.
    public var isFailed: Bool { status == .failed }

    /// A suggested VoiceOver value, such as "On" or "On, not confirmed" (NFR-6). In English;
    /// build your own from ``isOn`` and ``status`` to localize it.
    public var accessibilityValue: String {
        let value = isOn ? "On" : "Off"
        switch status {
        case .synced: return value
        case .pending: return "\(value), saving"
        case .uncertain: return "\(value), not confirmed"
        case .failed: return "\(value), couldn't save"
        }
    }

    init(_ snapshot: ToggleSnapshot) {
        isOn = snapshot.isOn
        count = snapshot.count
        status = snapshot.status
        error = snapshot.error
    }

    /// Sets only the properties that changed, so views reading the others don't redraw.
    func apply(_ snapshot: ToggleSnapshot) {
        if isOn != snapshot.isOn { isOn = snapshot.isOn }
        if count != snapshot.count { count = snapshot.count }
        if status != snapshot.status { status = snapshot.status }
        if error != nil || snapshot.error != nil { error = snapshot.error }
    }
}
