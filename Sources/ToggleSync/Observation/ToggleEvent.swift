/// Something worth telling the user or your analytics about, such as with a toast or a haptic
/// (FR-23). Only ever sent for the user's latest choice, so a failure the user already reversed is
/// never reported (FR-13).
public enum ToggleEvent<ID: Hashable & Sendable>: Sendable {
    /// The server confirmed the user's choice.
    case didConfirm(ID, isOn: Bool)
    /// The server refused the user's choice, which stays on screen as failed
    /// (``FailurePolicy/keep``).
    case didFail(ID, error: any Error)
    /// The server refused the user's choice, and the item went back to the server's value
    /// (``FailurePolicy/rollback``).
    case didRollback(ID, error: any Error)
    /// Contact was lost after sending the user's choice.
    case becameUncertain(ID)

    /// The item the event is about.
    public var id: ID {
        switch self {
        case .didConfirm(let id, _), .didFail(let id, _), .didRollback(let id, _), .becameUncertain(let id):
            id
        }
    }

    init(_ outcome: ItemOutcome<Bool>, for id: ID) {
        switch outcome {
        case .didConfirm(let isOn): self = .didConfirm(id, isOn: isOn)
        case .didFail(let error): self = .didFail(id, error: error)
        case .didRollback(let error): self = .didRollback(id, error: error)
        case .becameUncertain: self = .becameUncertain(id)
        }
    }
}
