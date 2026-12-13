import Foundation

/// Scripted scenarios, started with a launch argument such as `-autoplay rapid-taps`, so the bugs
/// can be recorded without anyone tapping.
enum Autoplay: String {
    /// Four quick taps on both hearts (like, unlike, like, unlike) while the naive heart's replies
    /// arrive in reverse order.
    case rapidTaps = "rapid-taps"
    /// A like confirmed while a slow feed refresh is on its way.
    case staleRefresh = "stale-refresh"
    /// A request whose reply never comes back.
    case timeout

    static var requested: Autoplay? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-autoplay"), index + 1 < arguments.count else { return nil }
        return Autoplay(rawValue: arguments[index + 1])
    }

    @MainActor
    static func run(_ scenario: Autoplay, on model: DemoModel) async {
        try? await Task.sleep(for: .seconds(1.5))
        switch scenario {
        case .rapidTaps:
            model.chaos = Chaos(latency: 0.8, jitter: 0, naiveReplyDelays: [2.4, 1.8, 1.2, 0.6])
            try? await Task.sleep(for: .seconds(0.5))
            for _ in 0..<4 {
                model.toggleNaive(1)
                model.likes.toggle(1)
                try? await Task.sleep(for: .seconds(0.3))
            }

        case .staleRefresh:
            model.chaos = Chaos(latency: 0.6, jitter: 0, feedDelay: 2.5)
            try? await Task.sleep(for: .seconds(0.5))
            Task { await model.refresh() }
            try? await Task.sleep(for: .seconds(0.4))
            model.toggleNaive(1)
            model.likes.toggle(1)

        case .timeout:
            model.showsNaive = false
            model.chaos = Chaos(latency: 0.8, jitter: 0, timeoutRate: 1)
            try? await Task.sleep(for: .seconds(0.5))
            model.likes.toggle(1)
            try? await Task.sleep(for: .seconds(1.5))
            model.chaos = Chaos(latency: 0.8, jitter: 0)
        }
    }
}
