import Foundation
import Testing

@testable import ToggleSync

/// An engine wired to a scripted server and a manual clock. Items start as "a": false, known to
/// the server.
@MainActor
final class EngineHarness {
    let server = ScriptedServer()
    let clock = TestClock()
    let engine: ToggleEngine<String, Bool>
    private(set) var outcomes: [Fx] = []

    init(
        reconcile: ToggleEngine<String, Bool>.Reconcile? = nil,
        configure: (inout ToggleConfiguration) -> Void = { _ in }
    ) {
        var configuration = ToggleConfiguration()
        configuration.backoff = .constant(.seconds(1))
        configure(&configuration)
        let server = server
        engine = ToggleEngine(
            configuration: configuration,
            clock: clock,
            perform: { try await server.perform($0, $1) },
            reconcile: reconcile
        )
        engine.onOutcome = { [weak self] _, outcome in
            self?.outcomes.append(Fx(.notify(outcome)))
        }
        seed("a")
    }

    func seed(_ id: String, _ value: Bool = false) {
        engine.handle(.ingest(value, count: nil, stamp: IngestStamp(startedAt: engine.tick())), for: id)
    }

    func tap(_ value: Bool, _ id: String = "a") {
        engine.handle(.intent(value), for: id)
    }

    var state: ItemState<Bool>? { engine["a"] }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct ToggleEngineTests {
    @Test func sendsOffTheMainActorAndConfirms() async {
        let h = EngineHarness()
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        #expect(h.server[0].value == true)
        #expect(!h.server[0].onMainThread)

        h.server.succeed(0)
        await waitUntil { h.outcomes == [.confirm(true)] }
        #expect(h.state?.status == .synced)
        #expect(h.state?.confirmed == true)
    }

    @Test func tapsWhileInFlightSendNothingMore() async {
        let h = EngineHarness()
        h.tap(true)
        h.tap(false)
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        await letTasksRun()
        #expect(h.server.callCount == 1)

        h.server.succeed(0)
        await waitUntil { h.outcomes == [.confirm(true)] }
        await letTasksRun()
        #expect(h.server.callCount == 1)
    }

    @Test func followUpCarriesTheLatestChoice() async {
        let h = EngineHarness()
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        h.tap(false)
        h.server.succeed(0)
        await waitUntil { h.server.callCount == 2 }
        #expect(h.server[1].value == false)

        h.server.succeed(1)
        await waitUntil { h.outcomes == [.confirm(false)] }
    }

    @Test func itemsDoNotWaitForEachOther() async {
        let h = EngineHarness()
        h.seed("b")
        h.tap(true, "a")
        h.tap(true, "b")
        await waitUntil { h.server.callCount == 2 }
    }

    @Test func debounceSendsOnceAfterTheLastTap() async {
        let h = EngineHarness(configure: { $0.debounce = .milliseconds(300) })
        h.tap(true)
        await waitUntil { h.clock.sleeperCount == 1 }
        h.tap(false)
        h.tap(true)
        await waitUntil { h.clock.sleeperCount == 1 }
        await letTasksRun()
        #expect(h.server.callCount == 0)

        h.clock.advance(by: .milliseconds(300))
        await waitUntil { h.server.callCount == 1 }
        #expect(h.server[0].value == true)
    }

    @Test func transientFailureRetriesAfterBackoff() async {
        let h = EngineHarness()
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        h.server.fail(0, URLError(.notConnectedToInternet))
        await waitUntil { h.clock.sleeperCount == 1 }
        #expect(h.server.callCount == 1)

        h.clock.advance(by: .seconds(1))
        await waitUntil { h.server.callCount == 2 }
        #expect(h.state?.inFlight?.attempt == 2)
        h.server.succeed(1)
        await waitUntil { h.outcomes == [.confirm(true)] }
    }

    @Test func definiteFailureRollsBack() async {
        let h = EngineHarness()
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        h.server.fail(0, TestError.server)
        await waitUntil { h.outcomes == [.rollback(.server)] }
        #expect(h.state?.desired == false)
    }

    @Test func requestTimeoutMakesTheItemUncertainThenResends() async {
        let h = EngineHarness(configure: { $0.requestTimeout = .seconds(5) })
        h.tap(true)
        await waitUntil { h.server.callCount == 1 && h.clock.sleeperCount == 1 }
        h.clock.advance(by: .seconds(5))
        await waitUntil { h.outcomes == [.uncertain] }
        #expect(h.server[0].wasCancelled)
        #expect(h.state?.status == .uncertain)

        await waitUntil { h.clock.sleeperCount == 1 }
        h.clock.advance(by: .seconds(1))
        await waitUntil { h.server.callCount == 2 }
        h.server.succeed(1)
        await waitUntil { h.outcomes == [.uncertain, .confirm(true)] }
    }

    @Test func lateReplyFromATimedOutRequestIsIgnored() async {
        let h = EngineHarness(configure: { $0.requestTimeout = .seconds(5) })
        h.server.ignoresCancellation = true
        h.tap(true)
        await waitUntil { h.server.callCount == 1 && h.clock.sleeperCount == 1 }
        h.clock.advance(by: .seconds(5))
        await waitUntil { h.clock.sleeperCount == 1 }
        h.clock.advance(by: .seconds(1))
        await waitUntil { h.server.callCount == 2 }

        // Same generation as the retry, but not the current job.
        h.server.succeed(0, ToggleReply(value: false))
        await letTasksRun()
        #expect(h.outcomes == [.uncertain])
        #expect(h.state?.inFlight?.attempt == 2)

        h.server.succeed(1)
        await waitUntil { h.outcomes == [.uncertain, .confirm(true)] }
    }

    @Test func cancellingInFlightSendsTheNewChoiceAtOnce() async {
        let h = EngineHarness(configure: { $0.cancelsInFlight = true })
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        h.tap(false)
        await waitUntil { h.server.callCount == 2 }
        #expect(h.server[0].wasCancelled)
        #expect(h.server[1].value == false)
        h.server.succeed(1)
        await waitUntil { h.outcomes == [.confirm(false)] }
    }

    @Test func reconcileResolvesATimeout() async {
        let h = EngineHarness(reconcile: { _ in true })
        h.tap(true)
        await waitUntil { h.server.callCount == 1 }
        h.server.fail(0, URLError(.timedOut))
        await waitUntil { h.outcomes == [.uncertain, .confirm(true)] }
        #expect(h.server.callCount == 1)
        #expect(h.state?.confirmed == true)
    }

    @Test func eventsForUnknownItemsAreIgnored() {
        let h = EngineHarness()
        h.engine.handle(.retryFired, for: "missing")
        #expect(h.engine["missing"] == nil)
    }
}

@Suite struct FailureClassificationTests {
    @Test(arguments: [
        (URLError(.timedOut) as any Error, FailureKind.uncertain),
        (URLError(.networkConnectionLost), .uncertain),
        (RequestTimedOut(), .uncertain),
        (URLError(.notConnectedToInternet), .transient),
        (URLError(.cannotConnectToHost), .transient),
        (URLError(.badServerResponse), .definite),
        (TestError.server, .definite),
    ])
    func sortsErrors(error: any Error, kind: FailureKind) {
        #expect(FailureKind(classifying: error) == kind)
    }
}

@Suite struct BackoffTests {
    @Test func exponentialDoublesUpToTheCap() {
        let backoff = Backoff.exponential(base: .milliseconds(500), cap: .seconds(30), jitter: false)
        #expect(backoff.delay(2) == .milliseconds(500))
        #expect(backoff.delay(3) == .seconds(1))
        #expect(backoff.delay(4) == .seconds(2))
        #expect(backoff.delay(20) == .seconds(30))
        #expect(backoff.delay(10_000) == .seconds(30))
    }

    @Test func jitterStaysWithinTheUnjitteredDelay() {
        let backoff = Backoff.exponential(base: .seconds(1), cap: .seconds(4))
        for attempt in 2...10 {
            let delay = backoff.delay(attempt)
            #expect(delay >= .zero && delay <= .seconds(4))
        }
    }
}
