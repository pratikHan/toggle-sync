import Testing

@testable import ToggleSync

@Suite struct FailureTests {
    @Test func rollbackReturnsToTheServerValue() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.fail(1, .definite) == [.rollback(.server)])
        #expect(item.state.desired == false)
        #expect(item.state.status == .synced)
        #expect(item.state.error == nil)
    }

    @Test func keepLeavesTheChoiceMarkedFailed() {
        var item = Item(policy: ReducerPolicy(onFailure: .keep))
        _ = item.tap(true)
        #expect(item.fail(1, .definite) == [.fail(.server)])
        #expect(item.state.desired == true)
        #expect(item.state.status == .failed)
        #expect(item.state.error as? TestError == .server)
    }

    @Test func rollbackWithUnknownServerValueKeeps() {
        var item = Item(confirmed: nil)
        _ = item.tap(true)
        #expect(item.fail(1, .definite) == [.fail(.server)])
        #expect(item.state.desired == true)
        #expect(item.state.status == .failed)
    }

    @Test func failureOfAChoiceTheUserReversedIsSilent() {
        var item = Item()
        _ = item.tap(true)
        _ = item.tap(false)
        #expect(item.fail(1, .definite) == [])
        #expect(item.state.desired == false)
        #expect(item.state.status == .synced)
    }

    @Test func failureOfAnOldRequestSendsTheLatestChoice() {
        var item = Item()
        _ = item.tap(true)
        _ = item.tap(false)
        _ = item.tap(true)
        #expect(item.fail(1, .definite) == [.send(gen: 3, true)])
    }

    @Test func transientFailuresRetryThenCountAsDefinite() {
        var item = Item(policy: ReducerPolicy(maxAttempts: 3))
        _ = item.tap(true)
        #expect(item.fail(1, .transient, .offline) == [.retry(attempt: 2)])
        #expect(item.state.status == .pending)
        #expect(item.on(.retryFired) == [.send(gen: 1, true, attempt: 2)])
        #expect(item.fail(1, .transient, .offline) == [.retry(attempt: 3)])
        #expect(item.on(.retryFired) == [.send(gen: 1, true, attempt: 3)])
        #expect(item.fail(1, .transient, .offline) == [.rollback(.offline)])
    }

    @Test func tapsDuringABackoffWaitForIt() {
        var item = Item()
        _ = item.tap(true)
        _ = item.fail(1, .transient)
        #expect(item.tap(false) == [])
        #expect(item.on(.retryFired) == [])
        #expect(item.state.status == .synced)
    }

    @Test func userRetryResendsAFailedChoice() {
        var item = Item(policy: ReducerPolicy(onFailure: .keep))
        _ = item.tap(true)
        _ = item.fail(1, .definite)
        #expect(item.on(.retry) == [.send(gen: 1, true)])
        #expect(item.state.status == .pending)
        #expect(item.state.error == nil)
        #expect(item.ok(1) == [.confirm(true)])
    }

    @Test func userRetryDoesNothingUnlessFailedOrUncertain() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.on(.retry) == [])
    }

    @Test func refusalIsSilentWhenTheServerAlreadyHoldsTheChoice() {
        var item = Item()
        _ = item.tap(true)
        _ = item.ingest(true, startedAt: 50)
        #expect(item.fail(1, .definite) == [])
        #expect(item.state.desired == true)
        #expect(item.state.status == .synced)
    }

    @Test func newTapClearsAFailure() {
        var item = Item(policy: ReducerPolicy(onFailure: .keep))
        _ = item.tap(true)
        _ = item.fail(1, .definite)
        #expect(item.tap(false) == [])
        #expect(item.state.status == .synced)
        #expect(item.state.error == nil)
    }
}
