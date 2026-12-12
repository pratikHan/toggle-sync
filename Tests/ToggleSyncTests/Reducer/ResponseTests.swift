import Testing

@testable import ToggleSync

@Suite struct ResponseTests {
    @Test func latestReplyConfirms() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.ok(1, true) == [.confirm(true)])
        #expect(item.state.confirmed == true)
        #expect(item.state.status == .synced)
        #expect(item.state.inFlight == nil)
    }

    @Test func emptyReplyMeansTheRequestedValueWasApplied() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.ok(1) == [.confirm(true)])
        #expect(item.state.confirmed == true)
    }

    @Test func oldReplyUpdatesConfirmedButNeverDesired() {
        var item = Item()
        _ = item.tap(true)
        _ = item.tap(false)
        #expect(item.ok(1, true) == [.send(gen: 2, false)])
        #expect(item.state.confirmed == true)
        #expect(item.state.desired == false)
        #expect(item.state.status == .pending)
    }

    @Test func serverThatAnswersWithADifferentValueIsFollowed() {
        var item = Item()
        _ = item.tap(true)
        // Resending would get the same answer forever.
        #expect(item.ok(1, false) == [.confirm(false)])
        #expect(item.state.desired == false)
        #expect(item.state.status == .synced)
    }

    @Test func resultsForARequestNotInFlightAreIgnored() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.ok(7, true) == [])
        #expect(item.fail(7, .definite) == [])
        #expect(item.state.inFlight?.generation == 1)
        #expect(item.state.confirmed == false)
    }

    @Test func replyOlderThanFetchedDataKeepsTheFetchedValue() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ingest(true, startedAt: 5, version: 9)
        #expect(item.ok(1, false, version: 8) == [.confirm(true)])
        #expect(item.state.confirmed == true)
        #expect(item.state.confirmedVersion == 9)
    }

    @Test func successResetsTheFailureCount() {
        var item = Item()
        _ = item.tap(true)
        _ = item.fail(1, .transient)
        #expect(item.on(.retryFired) == [.send(gen: 1, true, attempt: 2)])
        #expect(item.ok(1) == [.confirm(true)])
        #expect(item.state.consecutiveFailures == 0)
    }
}
