import Foundation

/// The error reported when a request takes longer than ``ToggleConfiguration/requestTimeout``.
public struct RequestTimedOut: Error, Equatable {
    /// Creates the error.
    public init() {}
}

extension FailureKind {
    /// The default sorting of errors thrown by `perform`.
    ///
    /// - A timeout or a dropped connection may have happened after the server got the request,
    ///   so it is `.uncertain`.
    /// - No connection at all means nothing was sent, so it is `.transient`.
    /// - Anything else, including the app's own errors for HTTP 4xx/5xx, is `.definite`. Apps that
    ///   want to retry a 503 supply their own `classify`.
    public init(classifying error: any Error) {
        if error is RequestTimedOut {
            self = .uncertain
            return
        }
        guard let urlError = error as? URLError else {
            self = .definite
            return
        }
        switch urlError.code {
        case .timedOut, .networkConnectionLost:
            self = .uncertain
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
            .internationalRoamingOff, .dataNotAllowed:
            self = .transient
        default:
            self = .definite
        }
    }
}
