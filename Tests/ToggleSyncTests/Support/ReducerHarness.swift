@testable import ToggleSync

enum TestError: Error, Equatable {
    case server
    case offline
    case timeout
    case other
}

/// An `Equatable` mirror of ``ItemEffect`` so tests can compare whole effect lists.
enum Fx: Equatable {
    case send(gen: Int, Bool, attempt: Int = 1)
    case debounce(gen: Int)
    case retry(attempt: Int)
    case cancel(gen: Int)
    case reconcile
    case confirm(Bool)
    case fail(TestError)
    case rollback(TestError)
    case uncertain

    init(_ effect: ItemEffect<Bool>) {
        func test(_ error: any Error) -> TestError { error as? TestError ?? .other }
        switch effect {
        case .send(let generation, let value, let attempt): self = .send(gen: generation, value, attempt: attempt)
        case .startDebounce(let generation): self = .debounce(gen: generation)
        case .scheduleRetry(let attempt): self = .retry(attempt: attempt)
        case .cancel(let generation): self = .cancel(gen: generation)
        case .reconcile: self = .reconcile
        case .notify(.didConfirm(let value)): self = .confirm(value)
        case .notify(.didFail(let error)): self = .fail(test(error))
        case .notify(.didRollback(let error)): self = .rollback(test(error))
        case .notify(.becameUncertain): self = .uncertain
        }
    }
}

/// One item plus a policy, with short names for every event.
struct Item {
    var state: ItemState<Bool>
    var policy: ReducerPolicy
    /// Stands in for the store's logical clock.
    var now: LogicalTime = 10

    init(desired: Bool = false, confirmed: Bool? = false, policy: ReducerPolicy = ReducerPolicy()) {
        state = ItemState(desired: desired, confirmed: confirmed)
        self.policy = policy
    }

    /// Applies `event` one tick after the previous one.
    mutating func on(_ event: ItemEvent<Bool>) -> [Fx] {
        now += 1
        return state.reduce(event, at: now, policy: policy).map(Fx.init)
    }

    mutating func tap(_ value: Bool) -> [Fx] { on(.intent(value)) }

    mutating func ok(_ generation: Int, _ value: Bool? = nil, count: Int? = nil, version: Int? = nil) -> [Fx] {
        let reply = value.map { ToggleReply(value: $0, count: count, version: version) }
        return on(.succeeded(generation: generation, reply: reply))
    }

    mutating func fail(_ generation: Int, _ kind: FailureKind, _ error: TestError = .server) -> [Fx] {
        on(.failed(generation: generation, error: error, kind: kind))
    }

    mutating func ingest(_ value: Bool, count: Int? = nil, startedAt: LogicalTime, version: Int? = nil) -> [Fx] {
        on(.ingest(value, count: count, stamp: IngestStamp(startedAt: startedAt, version: version)))
    }
}
