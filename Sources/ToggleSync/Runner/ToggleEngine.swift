/// Holds every item's state, feeds events through the reducer, and carries out the effects it
/// returns: requests, timers and reconcile lookups.
///
/// State lives on the main actor so a tap shows at once (FR-5). `perform` and `reconcile` run off
/// the main actor, and their results come back here as events.
///
/// Each piece of async work is a job with a token. A job's result is used only if it is still the
/// current job of its kind for that item, so a request that was cancelled or timed out can't be
/// mistaken for the retry that replaced it, even though both carry the same generation.
@MainActor
final class ToggleEngine<ID: Hashable & Sendable, Value: Equatable & Sendable> {
    typealias Perform = @Sendable (ID, Value) async throws -> ToggleReply<Value>?
    typealias Reconcile = @Sendable (ID) async throws -> Value

    /// Called after a change the UI can see: the value, the count, the status or the error. Changes
    /// to bookkeeping alone, such as a newer server value while a tap is on its way, are not
    /// reported, so views don't redraw for nothing.
    var onChange: ((ID) -> Void)?
    /// Called for confirmations, failures, rollbacks and uncertainty (FR-23).
    var onOutcome: ((ID, ItemOutcome<Value>) -> Void)?

    private(set) var items: [ID: ItemState<Value>] = [:]

    private let configuration: ToggleConfiguration
    private let policy: ReducerPolicy
    private let clock: any Clock<Duration>
    private let perform: Perform
    private let reconcile: Reconcile?

    private var jobs: [JobKey: Job] = [:]
    private var nextToken = 0

    init(
        configuration: ToggleConfiguration = ToggleConfiguration(),
        clock: any Clock<Duration> = ContinuousClock(),
        perform: @escaping Perform,
        reconcile: Reconcile? = nil
    ) {
        self.configuration = configuration
        self.policy = configuration.reducerPolicy(reconciles: reconcile != nil)
        self.clock = clock
        self.perform = perform
        self.reconcile = reconcile
    }

    subscript(id: ID) -> ItemState<Value>? {
        items[id]
    }

    /// Advances the logical clock and returns the new time. Every event gets a time, and fetches
    /// take one when they start, so their data can be ordered against what the item learned (FR-17).
    func tick() -> LogicalTime {
        LogicalClock.next()
    }

    /// Applies `event` to the item, creating it for an intent or an ingest, then runs the effects.
    func handle(_ event: ItemEvent<Value>, for id: ID) {
        var state: ItemState<Value>
        if let existing = items[id] {
            state = existing
        } else {
            switch event {
            case .intent(let value), .ingest(let value, _, _):
                state = ItemState(desired: value)
            default:
                return
            }
        }
        let visibleBefore = items[id].map(VisibleState.init)
        let effects = state.reduce(event, at: tick(), policy: policy)
        // Stored before the effects run, so an `onOutcome` handler that toggles again sees it.
        items[id] = state
        if visibleBefore != VisibleState(state) {
            onChange?(id)
        }
        for effect in effects {
            run(effect, for: id)
        }
    }

    /// Drops an idle item and any timers it left behind, such as a debounce whose taps cancelled
    /// out. Does nothing while the item is busy.
    func forget(_ id: ID) {
        guard items[id]?.isBusy != true else { return }
        items[id] = nil
        for kind in JobKind.allCases {
            cancelJob(kind, for: id)
        }
    }

    /// Async work under way for `id`, for tests.
    func jobCount(for id: ID) -> Int {
        jobs.keys.filter { $0.id == id }.count
    }

    private func run(_ effect: ItemEffect<Value>, for id: ID) {
        switch effect {
        case .send(let generation, let value, _):
            startRequest(generation: generation, value: value, for: id)
        case .startDebounce(let generation):
            startTimer(.debounce, for: id, after: configuration.debounce, then: .debounceFired(generation: generation))
        case .scheduleRetry(let attempt):
            startTimer(.retry, for: id, after: configuration.backoff.delay(attempt), then: .retryFired)
        case .cancel:
            cancelJob(.request, for: id)
            cancelJob(.timeout, for: id)
        case .reconcile:
            startReconcile(for: id)
        case .notify(let outcome):
            onOutcome?(id, outcome)
        }
    }

    /// The parts of an item the UI shows.
    private struct VisibleState: Equatable {
        var desired: Value
        var count: CountSnapshot<Value>?
        var status: ToggleStatus
        var hasError: Bool

        init(_ state: ItemState<Value>) {
            desired = state.desired
            count = state.count
            status = state.status
            hasError = state.error != nil
        }
    }

    // MARK: - Jobs

    private enum JobKind: CaseIterable {
        case request
        case timeout
        case debounce
        case retry
        case reconcile
    }

    private struct JobKey: Hashable {
        var id: ID
        var kind: JobKind
    }

    private struct Job {
        var token: Int
        var task: Task<Void, Never>
    }

    private func startRequest(generation: Int, value: Value, for id: ID) {
        let perform = perform
        let classify = configuration.classify
        startJob(.request, for: id) {
            do {
                return .succeeded(generation: generation, reply: try await perform(id, value))
            } catch {
                return .failed(generation: generation, error: error, kind: classify(error))
            }
        }
        if let timeout = configuration.requestTimeout {
            let event = ItemEvent<Value>.failed(generation: generation, error: RequestTimedOut(), kind: .uncertain)
            startTimer(.timeout, for: id, after: timeout, then: event)
        }
    }

    private func startReconcile(for id: ID) {
        guard let reconcile else { return }
        startJob(.reconcile, for: id) {
            do {
                return .reconciled(try await reconcile(id))
            } catch {
                return .reconcileFailed(error)
            }
        }
    }

    private func startTimer(_ kind: JobKind, for id: ID, after delay: Duration, then event: ItemEvent<Value>) {
        let clock = clock
        startJob(kind, for: id) {
            do {
                try await clock.sleep(for: delay)
                return event
            } catch {
                return nil
            }
        }
    }

    /// Starts `work` off the main actor as the only job of its kind for `id`, cancelling the one it
    /// replaces.
    private func startJob(_ kind: JobKind, for id: ID, _ work: @escaping @Sendable () async -> ItemEvent<Value>?) {
        let key = JobKey(id: id, kind: kind)
        jobs[key]?.task.cancel()
        nextToken += 1
        let token = nextToken
        let task = Task { [weak self] in
            let event = await work()
            self?.finishJob(key, token: token, event: event)
        }
        jobs[key] = Job(token: token, task: task)
    }

    private func finishJob(_ key: JobKey, token: Int, event: ItemEvent<Value>?) {
        guard jobs[key]?.token == token else { return }
        jobs[key] = nil
        // A request and its timeout race; whichever ends first cancels the other.
        switch key.kind {
        case .request: cancelJob(.timeout, for: key.id)
        case .timeout: cancelJob(.request, for: key.id)
        case .debounce, .retry, .reconcile: break
        }
        guard let event else { return }
        handle(event, for: key.id)
    }

    private func cancelJob(_ kind: JobKind, for id: ID) {
        jobs.removeValue(forKey: JobKey(id: id, kind: kind))?.task.cancel()
    }
}
