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
    typealias Perform = @Sendable (ID, Value) async throws -> Reply<Value>?
    typealias Reconcile = @Sendable (ID) async throws -> Value

    /// Called after an item's state changes.
    var onChange: ((ID) -> Void)?
    /// Called for confirmations, failures, rollbacks and uncertainty (FR-23).
    var onOutcome: ((ID, ItemOutcome<Value>) -> Void)?

    private(set) var items: [ID: ItemState<Value>] = [:]

    private let configuration: Configuration
    private let policy: ReducerPolicy
    private let clock: any Clock<Duration>
    private let perform: Perform
    private let reconcile: Reconcile?

    private var jobs: [JobKey: Job] = [:]
    private var nextToken = 0
    private var now: LogicalTime = 0

    init(
        configuration: Configuration = Configuration(),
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

    /// Advances the logical clock and returns the new time. Fetches call this when they start, so
    /// their data can be ordered against replies (FR-17).
    func tick() -> LogicalTime {
        now += 1
        return now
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
        let effects = state.reduce(event, policy: policy)
        // Stored before the effects run, so an `onOutcome` handler that toggles again sees it.
        items[id] = state
        onChange?(id)
        for effect in effects {
            run(effect, for: id)
        }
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

    // MARK: - Jobs

    private enum JobKind {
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

    /// What a job reports. Replies get their logical time when they arrive on the main actor.
    private enum JobResult: Sendable {
        case event(ItemEvent<Value>)
        case replied(generation: Int, Reply<Value>?)
        case reconciled(Value)
    }

    private func startRequest(generation: Int, value: Value, for id: ID) {
        let perform = perform
        let classify = configuration.classify
        startJob(.request, for: id) {
            do {
                return .replied(generation: generation, try await perform(id, value))
            } catch {
                return .event(.failed(generation: generation, error: error, kind: classify(error)))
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
                return .event(.reconcileFailed(error))
            }
        }
    }

    private func startTimer(_ kind: JobKind, for id: ID, after delay: Duration, then event: ItemEvent<Value>) {
        let clock = clock
        startJob(kind, for: id) {
            do {
                try await clock.sleep(for: delay)
                return .event(event)
            } catch {
                return nil
            }
        }
    }

    /// Starts `work` off the main actor as the only job of its kind for `id`, cancelling the one it
    /// replaces.
    private func startJob(_ kind: JobKind, for id: ID, _ work: @escaping @Sendable () async -> JobResult?) {
        let key = JobKey(id: id, kind: kind)
        jobs[key]?.task.cancel()
        nextToken += 1
        let token = nextToken
        let task = Task { [weak self] in
            let result = await work()
            self?.finishJob(key, token: token, result: result)
        }
        jobs[key] = Job(token: token, task: task)
    }

    private func finishJob(_ key: JobKey, token: Int, result: JobResult?) {
        guard jobs[key]?.token == token else { return }
        jobs[key] = nil
        // A request and its timeout race; whichever ends first cancels the other.
        switch key.kind {
        case .request: cancelJob(.timeout, for: key.id)
        case .timeout: cancelJob(.request, for: key.id)
        case .debounce, .retry, .reconcile: break
        }
        guard let result else { return }
        let event: ItemEvent<Value> =
            switch result {
            case .event(let event): event
            case .replied(let generation, let reply): .succeeded(generation: generation, reply: reply, at: tick())
            case .reconciled(let value): .reconciled(value, at: tick())
            }
        handle(event, for: key.id)
    }

    private func cancelJob(_ kind: JobKind, for id: ID) {
        jobs.removeValue(forKey: JobKey(id: id, kind: kind))?.task.cancel()
    }
}
