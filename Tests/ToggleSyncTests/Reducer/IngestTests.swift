import Testing

@testable import ToggleSync

@Suite struct IngestTests {
    @Test func idleItemTakesTheFetchedValue() {
        var item = Item()
        #expect(item.ingest(true, startedAt: 1) == [])
        #expect(item.state.desired == true)
        #expect(item.state.confirmed == true)
        #expect(item.state.status == .synced)
    }

    @Test func pendingItemKeepsTheUserChoice() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ingest(false, startedAt: 11)
        #expect(item.state.desired == true)
        #expect(item.state.confirmed == false)
        #expect(item.state.status == .pending)
        #expect(item.ok(1) == [.confirm(true)])
    }

    @Test func fetchStartedBeforeAConfirmationIsIgnored() {
        var item = Item()
        let fetchStart: LogicalTime = 5
        _ = item.tap(true)
        _ = item.ok(1)
        #expect(item.ingest(false, startedAt: fetchStart) == [])
        #expect(item.state.desired == true)
        #expect(item.state.confirmed == true)
    }

    @Test func fetchStartedAfterAConfirmationApplies() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ok(1)
        _ = item.ingest(false, startedAt: item.now + 1)
        #expect(item.state.desired == false)
    }

    @Test func versionsWinOverStartTimes() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ok(1, true, version: 4)

        // Started earlier, but the server says it's newer.
        _ = item.ingest(false, startedAt: 5, version: 5)
        #expect(item.state.desired == false)

        // Started later, but the server says it's older.
        _ = item.ingest(true, startedAt: 99, version: 3)
        #expect(item.state.desired == false)
    }

    @Test func fetchedDataReplacesAFailedChoice() {
        var item = Item(policy: ReducerPolicy(onFailure: .keep))
        _ = item.tap(true)
        _ = item.fail(1, .definite)
        _ = item.ingest(false, startedAt: 50)
        #expect(item.state.desired == false)
        #expect(item.state.status == .synced)
        #expect(item.state.error == nil)
    }

    @Test func fetchDuringABackoffLeavesTheChoiceToTheRetry() {
        var item = Item()
        _ = item.tap(true)
        _ = item.fail(1, .transient)
        _ = item.ingest(true, startedAt: 50)
        #expect(item.state.status == .pending)
        // The server already has it, so the retry has nothing to send.
        #expect(item.on(.retryFired) == [])
        #expect(item.state.status == .synced)
    }
}

@Suite struct CountTests {
    @Test func countFollowsRapidTapsWithoutDrifting() {
        var item = Item()
        _ = item.ingest(false, count: 124, startedAt: 1)
        #expect(item.state.displayCount == 124)
        _ = item.tap(true)
        #expect(item.state.displayCount == 125)
        _ = item.tap(false)
        #expect(item.state.displayCount == 124)
        _ = item.tap(true)
        #expect(item.state.displayCount == 125)
        _ = item.ok(1, true, count: 125)
        #expect(item.state.displayCount == 125)
    }

    @Test func replyWithoutACountKeepsTheCountRight() {
        var item = Item()
        _ = item.ingest(false, count: 124, startedAt: 1)
        _ = item.tap(true)
        _ = item.ok(1)
        #expect(item.state.displayCount == 125)
    }

    @Test func rollbackRestoresTheCount() {
        var item = Item()
        _ = item.ingest(false, count: 124, startedAt: 1)
        _ = item.tap(true)
        _ = item.fail(1, .definite)
        #expect(item.state.displayCount == 124)
    }

    @Test func countNeverGoesNegative() {
        var item = Item()
        _ = item.ingest(true, count: 0, startedAt: 1)
        _ = item.tap(false)
        #expect(item.state.displayCount == 0)
    }

    @Test func noCountUntilTheServerSendsOne() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.state.displayCount == nil)
    }
}
