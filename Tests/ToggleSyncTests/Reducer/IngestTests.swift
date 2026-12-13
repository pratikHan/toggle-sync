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

    @Test func fetchIsStaleIfEitherItsVersionOrItsStartSaysSo() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ok(1, true, version: 4)

        // Started after the reply, but the server says it's older.
        _ = item.ingest(false, startedAt: item.now + 1, version: 3)
        #expect(item.state.desired == true)

        // Newer version, but started before the reply.
        _ = item.ingest(false, startedAt: 5, version: 5)
        #expect(item.state.desired == true)

        _ = item.ingest(false, startedAt: item.now + 1, version: 5)
        #expect(item.state.desired == false)
    }

    @Test func replyWithoutAVersionStillMakesEarlierFetchesStale() {
        var item = Item()
        _ = item.ingest(false, startedAt: 1, version: 0)
        let fetchStart = item.now + 1
        _ = item.tap(true)
        _ = item.ok(1)
        // Version 0 looks current, but the fetch started before the reply.
        _ = item.ingest(false, startedAt: fetchStart, version: 0)
        #expect(item.state.desired == true)
    }

    @Test func fetchStartedBeforeATimeoutIsStale() {
        var item = Item(policy: ReducerPolicy(maxAttempts: 1))
        let fetchStart = item.now + 1
        _ = item.tap(true)
        _ = item.fail(1, .uncertain, .timeout)
        // The request may have landed after this fetch read the server.
        _ = item.ingest(false, startedAt: fetchStart)
        #expect(item.state.desired == true)
        #expect(item.state.status == .uncertain)
    }

    @Test func fetchStartedBeforeACancelIsStale() {
        var item = Item(policy: ReducerPolicy(cancelsInFlight: true))
        let fetchStart = item.now + 1
        _ = item.tap(true)
        _ = item.tap(false)
        _ = item.ingest(true, startedAt: fetchStart)
        #expect(item.state.confirmed == nil)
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
