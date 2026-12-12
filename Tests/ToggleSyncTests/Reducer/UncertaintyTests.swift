import Testing

@testable import ToggleSync

@Suite struct UncertaintyTests {
    @Test func timeoutMarksUncertainAndResends() {
        var item = Item()
        _ = item.tap(true)
        #expect(item.fail(1, .uncertain, .timeout) == [.uncertain, .retry(attempt: 2)])
        #expect(item.state.status == .uncertain)
        #expect(item.state.confirmed == nil)
        #expect(item.state.desired == true)

        #expect(item.on(.retryFired) == [.send(gen: 1, true, attempt: 2)])
        #expect(item.state.status == .uncertain)
        #expect(item.ok(1) == [.confirm(true)])
        #expect(item.state.status == .synced)
    }

    @Test func reconcileConfirmsAnAppliedRequest() {
        var item = Item(policy: ReducerPolicy(reconciles: true))
        _ = item.tap(true)
        #expect(item.fail(1, .uncertain, .timeout) == [.uncertain, .reconcile])
        #expect(item.on(.reconciled(true, at: 20)) == [.confirm(true)])
        #expect(item.state.status == .synced)
    }

    @Test func reconcileThatFindsTheRequestMissingResends() {
        var item = Item(policy: ReducerPolicy(reconciles: true))
        _ = item.tap(true)
        _ = item.fail(1, .uncertain, .timeout)
        #expect(item.on(.reconciled(false, at: 20)) == [.send(gen: 1, true)])
        #expect(item.state.status == .pending)
    }

    @Test func failedReconcileFallsBackToResending() {
        var item = Item(policy: ReducerPolicy(reconciles: true))
        _ = item.tap(true)
        _ = item.fail(1, .uncertain, .timeout)
        #expect(item.on(.reconcileFailed(TestError.offline)) == [.retry(attempt: 2)])
        #expect(item.on(.retryFired) == [.send(gen: 1, true, attempt: 2)])
    }

    @Test func givesUpAfterMaxAttemptsAndStaysUncertain() {
        var item = Item(policy: ReducerPolicy(maxAttempts: 2))
        _ = item.tap(true)
        _ = item.fail(1, .uncertain, .timeout)
        _ = item.on(.retryFired)
        #expect(item.fail(1, .uncertain, .timeout) == [])
        #expect(item.state.status == .uncertain)
        #expect(item.state.desired == true)
        #expect(!item.state.isBusy)

        #expect(item.on(.retry) == [.send(gen: 1, true)])
    }

    @Test func timeoutOfAReversedChoiceIsSilentButResendsTheLatest() {
        var item = Item()
        _ = item.tap(true)
        _ = item.tap(false)
        #expect(item.fail(1, .uncertain, .timeout) == [.retry(attempt: 2)])
        #expect(item.state.status == .pending)
        // "true" may have landed, so "false" must be sent even though it was the last known value.
        #expect(item.on(.retryFired) == [.send(gen: 2, false, attempt: 2)])
    }

    @Test func tapAfterGivingUpSendsEvenTheLastKnownValue() {
        var item = Item(policy: ReducerPolicy(maxAttempts: 1))
        _ = item.tap(true)
        #expect(item.fail(1, .uncertain, .timeout) == [.uncertain])
        #expect(item.tap(false) == [.send(gen: 2, false)])
        #expect(item.state.status == .pending)
    }

    @Test func freshDataResolvesUncertainty() {
        var item = Item(policy: ReducerPolicy(maxAttempts: 1))
        _ = item.tap(true)
        _ = item.fail(1, .uncertain, .timeout)
        #expect(item.ingest(false, startedAt: 50) == [])
        #expect(item.state.desired == false)
        #expect(item.state.status == .synced)
    }
}
