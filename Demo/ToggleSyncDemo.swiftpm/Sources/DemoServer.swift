import Foundation

/// How badly the pretend network behaves. Set from the chaos panel.
struct Chaos: Sendable, Equatable {
    /// Seconds for a request to reach the server and its reply to come back.
    var latency = 0.6
    /// Up to this many seconds are randomly added to or removed from each half of the trip, so
    /// requests and replies overtake each other.
    var jitter = 0.4
    /// Chance that the server refuses a request.
    var failureRate = 0.0
    /// Chance that the reply never arrives. The server may or may not have applied the request.
    var timeoutRate = 0.0
    /// Extra seconds a feed refresh takes to come back after the server read it, so a tap can
    /// happen while it is on its way.
    var feedDelay = 0.0
    /// Reply delays for the flip endpoint's next requests, in order. Lets a recording make later
    /// replies arrive first every time instead of by chance.
    var naiveReplyDelays: [Double] = []
}

/// What the server holds, for showing next to what each heart claims.
struct ServerState: Sendable {
    var liked: [Int: Bool] = [:]
    var naiveLiked: [Int: Bool] = [:]
    var likes: [Int: Int] = [:]
    var naiveLikes: [Int: Int] = [:]
    var requests = 0
    var naiveRequests = 0
    /// Increases with every change, so an older copy arriving late is ignored.
    var revision = 0
}

/// An in-process server with two endpoints: one that sets a like (what ToggleSync calls), and one
/// that flips it (what the naive heart calls). They keep separate data so the two hearts don't
/// affect each other.
actor DemoServer {
    struct Post: Sendable {
        var id: Int
        var liked: Bool
        var likes: Int
        var naiveLiked: Bool
        var naiveLikes: Int
    }

    private var state = ServerState()
    private var chaos = Chaos()
    private let otherLikes: [Int: Int]
    private var onChange: (@Sendable (ServerState) -> Void)?

    init(otherLikes: [Int: Int]) {
        self.otherLikes = otherLikes
        var state = ServerState()
        for id in otherLikes.keys {
            state.liked[id] = false
            state.naiveLiked[id] = false
        }
        Self.recount(&state, otherLikes: otherLikes)
        self.state = state
    }

    func setChaos(_ chaos: Chaos) {
        self.chaos = chaos
    }

    func observe(_ onChange: @escaping @Sendable (ServerState) -> Void) {
        self.onChange = onChange
        onChange(state)
    }

    /// Sets an absolute value. Safe to repeat.
    func setLike(_ id: Int, to liked: Bool) async throws -> (liked: Bool, likes: Int) {
        state.requests += 1
        publish()
        return try await deliver {
            $0.liked[id] = liked
        } reply: {
            ($0.liked[id] ?? false, $0.likes[id] ?? 0)
        }
    }

    /// Flips the value: what a typical hand-written like button calls.
    func flipLike(_ id: Int) async throws -> (liked: Bool, likes: Int) {
        state.naiveRequests += 1
        publish()
        let replyDelay = chaos.naiveReplyDelays.isEmpty ? nil : chaos.naiveReplyDelays.removeFirst()
        return try await deliver(replyDelay: replyDelay) {
            $0.naiveLiked[id]?.toggle()
        } reply: {
            ($0.naiveLiked[id] ?? false, $0.naiveLikes[id] ?? 0)
        }
    }

    /// The feed, as the server holds it when the request arrives.
    func feed() async throws -> [Post] {
        try await Task.sleep(for: .seconds(oneWay()))
        let posts = otherLikes.keys.sorted().map { id in
            Post(
                id: id,
                liked: state.liked[id] ?? false,
                likes: state.likes[id] ?? 0,
                naiveLiked: state.naiveLiked[id] ?? false,
                naiveLikes: state.naiveLikes[id] ?? 0
            )
        }
        try await Task.sleep(for: .seconds(chaos.feedDelay + oneWay()))
        return posts
    }

    /// Carries a request to the server, applies it, and carries the reply back, misbehaving as
    /// the chaos settings say. The reply describes the server right after applying, like a real
    /// response would.
    private func deliver(
        replyDelay: Double? = nil,
        _ apply: (inout ServerState) -> Void,
        reply: (ServerState) -> (liked: Bool, likes: Int)
    ) async throws -> (liked: Bool, likes: Int) {
        let timesOut = Double.random(in: 0..<1) < chaos.timeoutRate
        let fails = Double.random(in: 0..<1) < chaos.failureRate
        try await Task.sleep(for: .seconds(oneWay()))
        if fails {
            throw URLError(.badServerResponse)
        }
        // A request that times out reaches the server half of the time.
        guard !timesOut else {
            if Bool.random() {
                applyNow(apply)
            }
            try await Task.sleep(for: .seconds(chaos.latency * 2))
            throw URLError(.timedOut)
        }
        applyNow(apply)
        let response = reply(state)
        try await Task.sleep(for: .seconds(replyDelay ?? oneWay()))
        return response
    }

    private func applyNow(_ apply: (inout ServerState) -> Void) {
        apply(&state)
        Self.recount(&state, otherLikes: otherLikes)
        publish()
    }

    private func oneWay() -> Double {
        let jitter = chaos.jitter > 0 ? Double.random(in: -chaos.jitter...chaos.jitter) : 0
        return max(0.05, chaos.latency / 2 + jitter)
    }

    private static func recount(_ state: inout ServerState, otherLikes: [Int: Int]) {
        for (id, others) in otherLikes {
            state.likes[id] = others + (state.liked[id] == true ? 1 : 0)
            state.naiveLikes[id] = others + (state.naiveLiked[id] == true ? 1 : 0)
        }
    }

    private func publish() {
        state.revision += 1
        onChange?(state)
    }
}
