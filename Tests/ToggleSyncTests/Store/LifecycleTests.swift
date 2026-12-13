import Combine
import Foundation
import Testing

@testable import ToggleSync

@Suite(.timeLimit(.minutes(1))) @MainActor struct LifecycleTests {
    struct Setup {
        let store: ToggleSync<String>
        let server: ScriptedServer
        let clock: TestClock
    }

    func makeStore(
        _ configuration: ToggleConfiguration = ToggleConfiguration(),
        reconcile: ToggleSync<String>.Reconcile? = nil
    ) -> Setup {
        let server = ScriptedServer()
        let clock = TestClock()
        let store = ToggleSync<String>(name: "like", configuration: configuration, clock: clock, reconcile: reconcile) {
            try await server.perform($0, $1)
        }
        return Setup(store: store, server: server, clock: clock)
    }

    func limit(_ limit: Int?) -> ToggleConfiguration {
        ToggleConfiguration(idleItemLimit: limit)
    }

    // MARK: - Eviction (FR-24)

    @Test func forgetsTheLeastRecentlyUsedIdleItems() {
        let store = makeStore(limit(3)).store
        store.ingest("a", isOn: true)
        store.ingest("b", isOn: true)
        store.ingest("c", isOn: true)
        _ = store.isOn("a")
        store.ingest("d", isOn: true)

        #expect(store.trackedCount == 3)
        #expect(store.engine["b"] == nil)
        #expect(store.engine["a"] != nil)
        #expect(store.engine["d"] != nil)
    }

    @Test func forgottenItemStartsOver() {
        let store = makeStore(limit(1)).store
        store.ingest("a", isOn: true)
        store.ingest("b", isOn: true)
        #expect(!store.isOn("a"))
        // Reading an unknown item doesn't start tracking it.
        #expect(store.trackedCount == 1)
    }

    @Test func keepsAChoiceOnItsWay() async {
        let s = makeStore(limit(1))
        s.store.ingest("a", isOn: false)
        s.store.toggle("a")
        s.store.ingest("b", isOn: true)
        #expect(s.store.engine["a"] != nil)
        #expect(s.store.engine["b"] == nil)

        await waitUntil { s.server.callCount == 1 }
        s.server.succeed(0)
        await waitUntil { s.store.snapshot("a").status == .synced }
    }

    @Test func keepsFailedItems() async {
        let s = makeStore(ToggleConfiguration(onFailure: .keep, idleItemLimit: 1))
        s.store.toggle("a")
        await waitUntil { s.server.callCount == 1 }
        s.server.fail(0, TestError.server)
        await waitUntil { s.store.snapshot("a").isFailed }
        s.store.ingest("b", isOn: true)
        s.store.ingest("c", isOn: true)
        #expect(s.store.snapshot("a").isFailed)
    }

    @Test func keepsItemsAViewHolds() {
        let store = makeStore(limit(1)).store
        var held: ToggleState? = store["a"]
        store.ingest("b", isOn: true)
        #expect(store.states["a"] === held)
        #expect(store.engine["b"] == nil)

        held = nil
        store.ingest("c", isOn: true)
        #expect(store.states["a"] == nil)
    }

    @Test func forgetsStateThatOnlyTheStoreHolds() {
        let store = makeStore(limit(1)).store
        _ = store["a"]
        store.ingest("b", isOn: true)
        #expect(store.states["a"] == nil)
        #expect(store.engine["b"] != nil)
    }

    @Test func keepsItemsWithStreams() async {
        let store = makeStore(limit(1)).store
        let consumer = Task {
            for await _ in store.updates(for: "a") {}
        }
        await waitUntil { store.subscriberCount == 1 }
        store.ingest("b", isOn: true)
        #expect(store.trackedCount == 1)
        #expect(store.itemSubscribers["a"] != nil)

        consumer.cancel()
        await waitUntil { store.subscriberCount == 0 }
        store.ingest("c", isOn: true)
        #expect(store.engine["c"] != nil)
        #expect(store.lastUsed["a"] == nil)
    }

    @Test func keepsItemsWithCombineSubscribers() {
        let store = makeStore(limit(1)).store
        var subscription: AnyCancellable? = store.publisher(for: "a").sink { _ in }
        store.ingest("b", isOn: true)
        #expect(store.subjects["a"] != nil)

        subscription?.cancel()
        subscription = nil
        store.ingest("c", isOn: true)
        #expect(store.subjects["a"] == nil)
    }

    @Test func noLimitKeepsEverything() {
        let store = makeStore(limit(nil)).store
        store.ingest(Dictionary(uniqueKeysWithValues: (0..<50).map { ("\($0)", true) }))
        #expect(store.trackedCount == 50)
    }

    @Test func forgettingCancelsLeftoverTimers() async {
        let s = makeStore(ToggleConfiguration(debounce: .milliseconds(300), idleItemLimit: 1))
        s.store.ingest("a", isOn: false)
        s.store.toggle("a")
        s.store.toggle("a")
        // The taps cancelled out, but the first debounce timer is still sleeping.
        #expect(s.store.engine.jobCount(for: "a") == 1)
        s.store.ingest("b", isOn: true)
        #expect(s.store.engine["a"] == nil)
        #expect(s.store.engine.jobCount(for: "a") == 0)
    }

    // MARK: - Uncertainty (FR-14), end to end

    @Test func timeoutThenReconcileSettlesTheItem() async {
        let s = makeStore(ToggleConfiguration(requestTimeout: .seconds(5)), reconcile: { _ in true })
        var events = s.store.events.makeAsyncIterator()
        s.store.ingest("a", isOn: false)
        s.store.toggle("a")
        await waitUntil { s.server.callCount == 1 && s.clock.sleeperCount == 1 }
        s.clock.advance(by: .seconds(5))

        guard case .becameUncertain("a") = await events.next() else {
            Issue.record("expected becameUncertain")
            return
        }
        guard case .didConfirm("a", isOn: true) = await events.next() else {
            Issue.record("expected didConfirm")
            return
        }
        #expect(s.store.snapshot("a").status == .synced)
        #expect(s.server.callCount == 1)
    }

    @Test func timeoutWithoutReconcileResendsTheSameValue() async {
        let s = makeStore(ToggleConfiguration(backoff: .constant(.seconds(1)), requestTimeout: .seconds(5)))
        s.store.ingest("a", isOn: false)
        s.store.toggle("a")
        await waitUntil { s.server.callCount == 1 && s.clock.sleeperCount == 1 }
        s.clock.advance(by: .seconds(5))
        await waitUntil { s.store.snapshot("a").isUncertain && s.clock.sleeperCount == 1 }

        s.clock.advance(by: .seconds(1))
        await waitUntil { s.server.callCount == 2 }
        #expect(s.server[1].value == true)
        s.server.succeed(1)
        await waitUntil { s.store.snapshot("a").status == .synced }
    }

    @Test func givingUpLeavesItUncertainUntilRetry() async {
        let s = makeStore(ToggleConfiguration(maxAttempts: 1))
        s.store.ingest("a", isOn: false)
        s.store.toggle("a")
        await waitUntil { s.server.callCount == 1 }
        s.server.fail(0, URLError(.timedOut))
        await waitUntil { s.store.snapshot("a").isUncertain }
        #expect(s.store.isOn("a"))

        s.store.retry("a")
        await waitUntil { s.server.callCount == 2 }
        s.server.succeed(1)
        await waitUntil { s.store.snapshot("a").status == .synced }
    }

    // MARK: - Persistence hook (FR-25)

    @Test func unconfirmedChoicesListWhatTheServerLacks() async {
        let s = makeStore(ToggleConfiguration(onFailure: .keep))
        s.store.ingest(["a": false, "b": false, "c": false])
        s.store.toggle("a")
        s.store.toggle("b")
        await waitUntil { s.server.callCount == 2 }
        let bIndex = s.server[0].id == "b" ? 0 : 1
        s.server.fail(bIndex, TestError.server)
        await waitUntil { s.store.snapshot("b").isFailed }
        #expect(s.store.unconfirmedChoices == ["a": true, "b": true])

        s.server.succeed(1 - bIndex)
        await waitUntil { s.store.snapshot("a").status == .synced }
        #expect(s.store.unconfirmedChoices == ["b": true])
    }

    @Test func restoringSavedChoicesResendsThem() async {
        let before = makeStore()
        before.store.ingest("a", isOn: false)
        before.store.toggle("a")
        let saved = before.store.unconfirmedChoices

        let after = makeStore()
        after.store.ingest("a", isOn: false)
        for (id, isOn) in saved {
            after.store.set(id, to: isOn)
        }
        #expect(after.store.isOn("a"))
        await waitUntil { after.server.callCount == 1 }
        #expect(after.server[0].value == true)
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct EvictionCostTests {
    /// Eviction runs in batches over a use log, so a long feed stays cheap. The bound is loose on
    /// purpose (about 0.05 s for each case in a release build); it catches a return to work that
    /// grows with every item, which took 13 s.
    @Test(arguments: [false, true])
    func longFeedStaysCheap(viewsHoldEveryItem: Bool) {
        let store = ToggleSync<Int>(name: "like", configuration: ToggleConfiguration(idleItemLimit: 1_000)) { _, _ in }
        var held: [ToggleState] = []
        let start = ContinuousClock.now
        for id in 0..<10_000 {
            store.ingest(id, isOn: true)
            if viewsHoldEveryItem {
                held.append(store[id])
            }
        }
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(store.trackedCount == (viewsHoldEveryItem ? 10_000 : 910))
    }
}
