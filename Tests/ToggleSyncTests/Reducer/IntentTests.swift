import Testing

@testable import ToggleSync

@Suite struct IntentTests {
    @Test func firstTapSendsAtOnce() {
        var item = Item()
        #expect(item.tap(true) == [.send(gen: 1, true)])
        #expect(item.state.desired == true)
        #expect(item.state.status == .pending)
        #expect(item.state.inFlight == InFlight(generation: 1, value: true, attempt: 1))
    }

    @Test func unknownServerValueAlwaysSends() {
        var item = Item(confirmed: nil)
        #expect(item.tap(false) == [.send(gen: 1, false)])
    }

    @Test func tapsWhileInFlightWaitForTheReply() {
        var item = Item()
        #expect(item.tap(true) == [.send(gen: 1, true)])
        #expect(item.tap(false) == [])
        #expect(item.tap(true) == [])
        #expect(item.state.generation == 3)
        #expect(item.state.status == .pending)

        // Three taps, one request: the server already holds the latest choice.
        #expect(item.ok(1) == [.confirm(true)])
        #expect(item.state.status == .synced)
    }

    @Test func followUpCarriesTheLatestChoice() {
        var item = Item()
        _ = item.tap(true)
        _ = item.tap(false)
        #expect(item.ok(1) == [.send(gen: 2, false)])
        #expect(item.state.desired == false)
        #expect(item.ok(2) == [.confirm(false)])
    }

    @Test func tapsThatCancelOutBeforeSendingSendNothing() {
        var item = Item(policy: ReducerPolicy(debounces: true))
        #expect(item.tap(true) == [.debounce(gen: 1)])
        #expect(item.tap(false) == [])
        #expect(item.state.status == .synced)
        #expect(item.on(.debounceFired(generation: 1)) == [])
    }

    @Test func debounceRestartsOnEveryTapAndSendsTheLatest() {
        var item = Item(policy: ReducerPolicy(debounces: true))
        _ = item.tap(true)
        _ = item.tap(false)
        #expect(item.tap(true) == [.debounce(gen: 3)])
        #expect(item.on(.debounceFired(generation: 1)) == [])
        #expect(item.on(.debounceFired(generation: 3)) == [.send(gen: 3, true)])
    }

    @Test func debounceOnlyDelaysTheFirstSend() {
        var item = Item(policy: ReducerPolicy(debounces: true))
        _ = item.tap(true)
        _ = item.on(.debounceFired(generation: 1))
        _ = item.tap(false)
        #expect(item.ok(1) == [.send(gen: 2, false)])
    }

    @Test func cancellingMakesTheServerValueUnknown() {
        var item = Item(policy: ReducerPolicy(cancelsInFlight: true))
        _ = item.tap(true)
        #expect(item.tap(false) == [.cancel(gen: 1), .send(gen: 2, false)])
        // The cancelled request may have landed, so "false" must be sent even though it was the
        // last known server value.
        #expect(item.state.confirmed == nil)
        #expect(item.ok(1) == [])
        #expect(item.ok(2) == [.confirm(false)])
    }

    @Test func repeatingTheSameChoiceKeepsTheRequest() {
        var item = Item(policy: ReducerPolicy(cancelsInFlight: true))
        _ = item.tap(true)
        #expect(item.tap(true) == [])
        #expect(item.state.inFlight?.generation == 1)
    }
}
