import Combine
import Foundation
import Observation
import Testing

@testable import ToggleSync

/// Set from an observation callback, which may run on any thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() {
        lock.withLock { raised = true }
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct ObservationTests {
    func makeStore(
        _ configuration: ToggleConfiguration = ToggleConfiguration()
    ) -> (ToggleSync<String>, ScriptedServer) {
        let server = ScriptedServer()
        let store = ToggleSync<String>(name: "like", configuration: configuration, clock: TestClock()) {
            try await server.perform($0, $1)
        }
        store.ingest(["a": false, "b": false])
        return (store, server)
    }

    /// Raises the flag when any property `read` touches changes.
    func track(_ read: @escaping () -> Void) -> Flag {
        let flag = Flag()
        withObservationTracking(read) { flag.raise() }
        return flag
    }

    func describe(_ event: ToggleEvent<String>?) -> String {
        switch event {
        case .didConfirm(let id, let isOn): "confirm \(id) \(isOn)"
        case .didFail(let id, _): "fail \(id)"
        case .didRollback(let id, _): "rollback \(id)"
        case .becameUncertain(let id): "uncertain \(id)"
        case nil: "none"
        }
    }

    // MARK: - SwiftUI

    @Test func sameObjectForTheSameItem() {
        let (store, _) = makeStore()
        #expect(store["a"] === store["a"])
        #expect(store["a"] !== store["b"])
    }

    @Test func stateFollowsTheItem() async {
        let (store, server) = makeStore()
        let state = store["new"]
        #expect(!state.isOn)

        store.ingest("new", isOn: true, count: 3)
        #expect(state.isOn)
        #expect(state.count == 3)

        store.toggle("new")
        #expect(!state.isOn)
        #expect(state.count == 2)
        #expect(state.isPending)

        await waitUntil { server.callCount == 1 }
        server.succeed(0)
        await waitUntil { state.status == .synced }
    }

    @Test func viewOfOneItemIgnoresOthers() {
        let (store, _) = makeStore()
        let a = store["a"]
        let flag = track {
            _ = a.isOn
            _ = a.count
            _ = a.status
            _ = a.error
        }
        store.toggle("b")
        #expect(!flag.isRaised)
        store.toggle("a")
        #expect(flag.isRaised)
    }

    @Test func viewRedrawsOnlyForPropertiesItReads() {
        let (store, _) = makeStore()
        let a = store["a"]
        let flag = track { _ = a.count }
        // Value and status change; the count (still unknown) doesn't.
        store.toggle("a")
        #expect(a.isOn)
        #expect(!flag.isRaised)
    }

    @Test func bookkeepingChangesDoNotRedraw() {
        let (store, _) = makeStore()
        store.toggle("a")
        let a = store["a"]
        let flag = track {
            _ = a.isOn
            _ = a.count
            _ = a.status
            _ = a.error
        }
        // Noted as the server's value, but the tap on its way still decides what shows.
        store.ingest("a", isOn: false)
        #expect(!flag.isRaised)
    }

    @Test func accessibilityValueDescribesTheState() async {
        let (store, server) = makeStore(ToggleConfiguration(onFailure: .keep, maxAttempts: 1))
        #expect(store["a"].accessibilityValue == "Off")
        store.toggle("a")
        #expect(store["a"].accessibilityValue == "On, saving")
        await waitUntil { server.callCount == 1 }
        server.fail(0, TestError.server)
        await waitUntil { store["a"].isFailed }
        #expect(store["a"].accessibilityValue == "On, couldn't save")

        store.toggle("b")
        await waitUntil { server.callCount == 2 }
        server.fail(1, URLError(.timedOut))
        await waitUntil { store["b"].isUncertain }
        #expect(store["b"].accessibilityValue == "On, not confirmed")
    }

    @Test func bindingReadsAndSets() async {
        let (store, server) = makeStore()
        let binding = store.binding(for: "a")
        #expect(binding.wrappedValue == false)
        binding.wrappedValue = true
        #expect(store.isOn("a"))
        #expect(binding.wrappedValue == true)
        await waitUntil { server.callCount == 1 }
        #expect(server[0].value == true)
    }

    // MARK: - Streams

    @Test func updatesStartWithTheCurrentStateThenFollowChanges() async {
        let (store, server) = makeStore()
        var updates = store.updates(for: "a").makeAsyncIterator()
        #expect(await updates.next()?.isOn == false)

        store.toggle("a")
        let pending = await updates.next()
        #expect(pending?.isOn == true)
        #expect(pending?.isPending == true)

        await waitUntil { server.callCount == 1 }
        server.succeed(0)
        #expect(await updates.next()?.status == .synced)
    }

    @Test func changesNameTheItem() async {
        let (store, _) = makeStore()
        var changes = store.changes.makeAsyncIterator()
        store.toggle("b")
        #expect(await changes.next() == "b")
    }

    @Test func eventsReachEverySubscriber() async {
        let (store, server) = makeStore()
        var first = store.events.makeAsyncIterator()
        var second = store.events.makeAsyncIterator()
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        server.fail(0, TestError.server)
        #expect(describe(await first.next()) == "rollback a")
        #expect(describe(await second.next()) == "rollback a")

        store.toggle("b")
        await waitUntil { server.callCount == 2 }
        server.succeed(1)
        #expect(describe(await first.next()) == "confirm b true")
    }

    @Test func streamsCloseWhenTheConsumerStops() async {
        let (store, _) = makeStore()
        let consumer = Task {
            for await _ in store.events {}
        }
        let itemConsumer = Task {
            for await _ in store.updates(for: "a") {}
        }
        await waitUntil { store.subscriberCount == 2 }
        consumer.cancel()
        itemConsumer.cancel()
        await waitUntil { store.subscriberCount == 0 }
        #expect(store.itemSubscribers.isEmpty)
    }

    // MARK: - Combine

    @Test func publisherSendsTheCurrentStateThenChanges() {
        let (store, _) = makeStore()
        var received: [Bool] = []
        let cancellable = store.publisher(for: "a").sink { received.append($0.isOn) }
        store.toggle("a")
        store.toggle("a")
        #expect(received == [false, true, false])
        cancellable.cancel()
    }

    @Test func eventPublisherSendsEvents() async {
        let (store, server) = makeStore()
        var received: [String] = []
        let cancellable = store.eventPublisher.sink { received.append(describe($0)) }
        store.toggle("a")
        await waitUntil { server.callCount == 1 }
        server.succeed(0)
        await waitUntil { received == ["confirm a true"] }
        cancellable.cancel()
    }
}
