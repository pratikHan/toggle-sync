import Testing

@testable import ToggleSync

@Suite(.timeLimit(.minutes(1))) @MainActor struct ToggleSyncTests {
    struct Post {
        var id: Int
        var isLiked: Bool
        var likeCount: Int
    }

    func makeStore(
        _ configuration: ToggleConfiguration = ToggleConfiguration()
    ) -> (ToggleSync<String>, ScriptedServer) {
        let server = ScriptedServer()
        let store = ToggleSync<String>(name: "like", configuration: configuration, clock: TestClock()) {
            try await server.perform($0, $1)
        }
        return (store, server)
    }

    @Test func quickStartReadsNaturally() {
        let posts = [Post(id: 1, isLiked: false, likeCount: 124), Post(id: 2, isLiked: true, likeCount: 7)]
        let likes = ToggleSync<Int>(name: "like") { _, liked in
            ToggleReply(value: liked)
        }
        let bookmarks = ToggleSync<Int>(name: "bookmark") { _, _ in }

        let stamp = FetchStamp.now()
        likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
        bookmarks.ingest([1: true], fetchedAt: stamp)

        #expect(likes.isOn(2))
        #expect(likes.count(1) == 124)
        #expect(bookmarks.isOn(1))
        #expect(likes.name == "like")
    }

    @Test func toggleShowsAtOnceThenConfirms() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: false, count: 10)
        store.toggle("a")
        #expect(store.isOn("a"))
        #expect(store.count("a") == 11)
        #expect(store.snapshot("a").isPending)

        await waitUntil { server.callCount == 1 }
        server.succeed(0, ToggleReply(value: true, count: 11))
        await waitUntil { store.snapshot("a").status == .synced }
        #expect(store.isOn("a"))
        #expect(store.count("a") == 11)
    }

    @Test func unknownItemCountsAsOff() async {
        let (store, server) = makeStore()
        #expect(!store.isOn("new"))
        #expect(store.snapshot("new").status == .synced)
        store.toggle("new")
        #expect(store.isOn("new"))
        await waitUntil { server.callCount == 1 }
        #expect(server[0].value == true)
    }

    @Test func settingTheServerValueSendsNothing() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: true)
        store.set("a", to: true)
        await letTasksRun()
        #expect(server.callCount == 0)
    }

    @Test func performWithoutAReplyMeansTheValueWasApplied() async {
        let server = ScriptedServer()
        let store = ToggleSync<String>(name: "like") { id, isOn in
            _ = try await server.perform(id, isOn)
        }
        store.ingest("a", isOn: false)
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        // Whatever the server says is dropped by the Void `perform`.
        server.succeed(0, ToggleReply(value: false))
        await waitUntil { store.snapshot("a").status == .synced }
        #expect(store.isOn("a"))
    }

    @Test func replyFromPerformIsUsed() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: false, count: 10)
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        // The server decided otherwise, so the store follows it.
        server.succeed(0, ToggleReply(value: false, count: 10))
        await waitUntil { store.snapshot("a").status == .synced }
        #expect(!store.isOn("a"))
        #expect(store.count("a") == 10)
    }

    @Test func fetchStartedBeforeAConfirmationIsIgnored() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: false)
        let stamp = FetchStamp.now()
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        server.succeed(0)
        await waitUntil { store.snapshot("a").status == .synced }

        store.ingest("a", isOn: false, fetchedAt: stamp)
        #expect(store.isOn("a"))

        // Without a stamp, the data counts as fetched just now.
        store.ingest("a", isOn: false)
        #expect(!store.isOn("a"))
    }

    @Test func oneStampWorksAcrossStores() async {
        let (likes, likeServer) = makeStore()
        let (bookmarks, bookmarkServer) = makeStore()
        likes.ingest(["a": false])
        bookmarks.ingest(["a": false])
        let stamp = FetchStamp.now()

        likes.toggle("a")
        bookmarks.toggle("a")
        await waitUntil { likeServer.callCount == 1 && bookmarkServer.callCount == 1 }
        likeServer.succeed(0)
        bookmarkServer.succeed(0)
        await waitUntil { likes.snapshot("a").status == .synced && bookmarks.snapshot("a").status == .synced }

        likes.ingest(["a": false], fetchedAt: stamp)
        bookmarks.ingest(["a": false], fetchedAt: stamp)
        #expect(likes.isOn("a"))
        #expect(bookmarks.isOn("a"))
    }

    @Test func fetchWhileATapIsOnItsWayKeepsTheTap() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: false)
        store.toggle("a")
        store.ingest("a", isOn: false)
        #expect(store.isOn("a"))

        await waitUntil { server.callCount == 1 }
        server.succeed(0)
        await waitUntil { store.snapshot("a").status == .synced }
        #expect(store.isOn("a"))
    }

    @Test func bulkIngestSetsValuesAndCounts() {
        let (store, _) = makeStore()
        store.ingest(["a": true, "b": false])
        #expect(store.isOn("a"))
        #expect(!store.isOn("b"))

        store.ingest([(id: "a", isOn: true, count: 5), (id: "b", isOn: false, count: nil)])
        #expect(store.count("a") == 5)
        #expect(store.count("b") == nil)
    }

    @Test func keptFailureCanBeRetried() async {
        let (store, server) = makeStore(ToggleConfiguration(onFailure: .keep))
        store.ingest("a", isOn: false)
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        server.fail(0, TestError.server)
        await waitUntil { store.snapshot("a").isFailed }
        #expect(store.isOn("a"))
        #expect(store.snapshot("a").error as? TestError == .server)

        store.retry("a")
        await waitUntil { server.callCount == 2 }
        server.succeed(1)
        await waitUntil { store.snapshot("a").status == .synced }
        #expect(store.snapshot("a").error == nil)
    }

    @Test func failureRollsBackByDefault() async {
        let (store, server) = makeStore()
        store.ingest("a", isOn: false, count: 3)
        store.toggle("a")
        #expect(store.count("a") == 4)
        await waitUntil { server.callCount == 1 }
        server.fail(0, TestError.server)
        await waitUntil { !store.isOn("a") }
        #expect(store.count("a") == 3)
        #expect(store.snapshot("a").status == .synced)
    }

    @Test func configurationAllowsAtLeastOneAttempt() {
        #expect(ToggleConfiguration(maxAttempts: 0).maxAttempts == 1)
    }

    @Test func stampsAreOrdered() {
        let first = FetchStamp.now()
        let second = FetchStamp.now()
        #expect(first < second)
    }
}
