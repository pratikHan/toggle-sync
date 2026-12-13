import Foundation
import Observation
import ToggleSync

struct Post: Identifiable, Hashable {
    var id: Int
    var title: String
    var author: String
}

/// The hand-written like button most apps start with: flip locally, call a flip endpoint, take
/// whatever each reply says, flip back on error, and let a refresh overwrite it.
struct NaiveLike {
    var liked = false
    var likes = 0
}

@Observable
@MainActor
final class DemoModel {
    let posts = [
        Post(id: 1, title: "Sunrise over the harbor", author: "Maya"),
        Post(id: 2, title: "Three ways to brew coffee", author: "Tomás"),
        Post(id: 3, title: "My first marathon", author: "Aiko"),
        Post(id: 4, title: "Fixing a bike chain", author: "Sam"),
        Post(id: 5, title: "Rainy day reading list", author: "Lena"),
    ]

    var chaos = Chaos() {
        didSet {
            let chaos = chaos
            Task { await server.setChaos(chaos) }
        }
    }
    var showsNaive = true
    private(set) var naive: [Int: NaiveLike] = [:]
    /// Flip requests still on their way, per post.
    private(set) var naiveInFlight: [Int: Int] = [:]
    private(set) var serverState = ServerState()
    private(set) var message: String?
    private(set) var isRefreshing = false

    let likes: ToggleSync<Int>
    private let server: DemoServer
    private var messageTask: Task<Void, Never>?

    init() {
        let server = DemoServer(otherLikes: [1: 124, 2: 7, 3: 42, 4: 3, 5: 18])
        self.server = server
        likes = ToggleSync(
            name: "like",
            configuration: ToggleConfiguration(backoff: .constant(.seconds(1)))
        ) { id, liked in
            let reply = try await server.setLike(id, to: liked)
            return ToggleReply(value: reply.liked, count: reply.likes)
        }
    }

    func start() async {
        await server.observe { [weak self] state in
            Task { @MainActor in
                // Copies can arrive out of order; keep the newest.
                guard let self, state.revision > self.serverState.revision else { return }
                self.serverState = state
            }
        }
        await refresh()
        Task { await showEvents() }
        if let scenario = Autoplay.requested {
            await Autoplay.run(scenario, on: self)
        }
    }

    // MARK: - Actions

    func toggleNaive(_ id: Int) {
        var like = naive[id, default: NaiveLike()]
        like.liked.toggle()
        like.likes += like.liked ? 1 : -1
        naive[id] = like
        naiveInFlight[id, default: 0] += 1
        Task {
            defer { naiveInFlight[id, default: 1] -= 1 }
            do {
                let reply = try await server.flipLike(id)
                naive[id] = NaiveLike(liked: reply.liked, likes: reply.likes)
            } catch {
                var like = naive[id, default: NaiveLike()]
                like.liked.toggle()
                like.likes += like.liked ? 1 : -1
                naive[id] = like
            }
        }
    }

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        let stamp = FetchStamp.now()
        guard let feed = try? await server.feed() else { return }
        likes.ingest(feed.map { ($0.id, $0.liked, count: $0.likes) }, fetchedAt: stamp)
        for post in feed {
            naive[post.id] = NaiveLike(liked: post.naiveLiked, likes: post.naiveLikes)
        }
    }

    func show(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { message = nil }
        }
    }

    private func showEvents() async {
        for await event in likes.events {
            switch event {
            case .didRollback: show("Couldn't save the like. Rolled back.")
            case .didFail: show("Couldn't save the like.")
            case .becameUncertain: show("Lost contact. Checking…")
            case .didConfirm: break
            }
        }
    }
}
