@testable import ToggleSync

/// A small, fast, seedable random generator, so every simulated run can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// What a simulated run may do. Picked at random from the seed.
struct SimulationSetup: CustomStringConvertible {
    var policy: ReducerPolicy
    /// Failures, timeouts and failed reconciles the network may inject. Zero is a healthy network.
    var faults: Int
    var taps: Int
    var fetches: Int
    /// The server sends versions with replies and fetches.
    var versioned: Bool
    /// The server sometimes replies with no body (FR-3).
    var emptyReplies: Bool

    init(healthy: Bool, using rng: inout SplitMix64) {
        policy = ReducerPolicy(
            debounces: Bool.random(using: &rng),
            onFailure: Bool.random(using: &rng) ? .rollback : .keep,
            maxAttempts: Int.random(in: 1...4, using: &rng),
            cancelsInFlight: Bool.random(using: &rng),
            reconciles: Bool.random(using: &rng)
        )
        faults = healthy ? 0 : Int.random(in: 0...6, using: &rng)
        taps = Int.random(in: 1...8, using: &rng)
        fetches = Int.random(in: 0...3, using: &rng)
        versioned = Bool.random(using: &rng)
        emptyReplies = Bool.random(using: &rng)
    }

    var description: String {
        """
        debounces: \(policy.debounces), onFailure: \(policy.onFailure), maxAttempts: \(policy.maxAttempts), \
        cancelsInFlight: \(policy.cancelsInFlight), reconciles: \(policy.reconciles), faults: \(faults), \
        taps: \(taps), fetches: \(fetches), versioned: \(versioned), emptyReplies: \(emptyReplies)
        """
    }
}

/// One item, one honest server, and a network that delivers things in a random order. Drives the
/// reducer directly, doing what the engine would do with each effect, and checks the rules after
/// every event.
///
/// Network model: a request that times out or is cancelled either reached the server before that
/// moment or never does. A request can't be applied after a newer one; without server help (such
/// as conditional writes), no client can guard against that.
struct Simulation {
    struct Request {
        var generation: Int
        var value: Bool
        var applied = false
    }

    struct Fetch {
        var startedAt: LogicalTime
        var snapshot: (value: Bool, count: Int, version: Int)?
    }

    enum Action: CustomStringConvertible {
        case tap(Bool)
        case fireDebounce
        case fireRetry
        case apply
        case reply
        case failDefinite
        case failTransient
        case timeout
        case answerReconcile
        case failReconcile
        case startFetch
        case readFetch(Int)
        case deliverFetch(Int)

        var description: String {
            switch self {
            case .tap(let value): "tap(\(value))"
            case .fireDebounce: "debounce fires"
            case .fireRetry: "retry timer fires"
            case .apply: "server applies request"
            case .reply: "reply arrives"
            case .failDefinite: "request fails (definite)"
            case .failTransient: "request fails (transient)"
            case .timeout: "request times out"
            case .answerReconcile: "reconcile answers"
            case .failReconcile: "reconcile fails"
            case .startFetch: "fetch starts"
            case .readFetch(let index): "server reads fetch \(index)"
            case .deliverFetch(let index): "fetch \(index) lands"
            }
        }
    }

    struct SimulatedError: Error {}

    let setup: SimulationSetup
    let healthy: Bool
    private var rng: SplitMix64

    private(set) var state = ItemState<Bool>(desired: false)
    private var now: LogicalTime = 0

    // The server. Other users' likes stay fixed, so the true count is easy to know.
    private var serverValue = false
    private var serverVersion = 0
    private let otherLikes = 10
    private var serverCount: Int { otherLikes + (serverValue ? 1 : 0) }

    // What the engine would be waiting on.
    private var request: Request?
    private var debounceGeneration: Int?
    private var retryPending = false
    private var reconcilePending = false
    private var fetches: [Fetch] = []

    private var tapsLeft: Int
    private var faultsLeft: Int
    private var fetchesLeft: Int
    private var lastTap = false

    private(set) var trace: [String] = []
    private(set) var violations: [String] = []

    init(seed: UInt64, healthy: Bool) {
        rng = SplitMix64(seed: seed)
        setup = SimulationSetup(healthy: healthy, using: &rng)
        self.healthy = healthy
        tapsLeft = setup.taps
        faultsLeft = setup.faults
        fetchesLeft = setup.fetches
        let stamp = IngestStamp(startedAt: tick(), version: setup.versioned ? serverVersion : nil)
        handle(.ingest(serverValue, count: serverCount, stamp: stamp), "seed from server")
    }

    /// Runs until nothing is left to happen, then checks the end state.
    mutating func run(maxSteps: Int = 2_000) {
        for _ in 0..<maxSteps {
            let actions = possibleActions()
            guard !actions.isEmpty, violations.isEmpty else {
                checkSettled()
                return
            }
            perform(actions[Int.random(in: 0..<actions.count, using: &rng)])
        }
        violations.append("did not settle within \(maxSteps) steps")
    }

    private mutating func tick() -> LogicalTime {
        now += 1
        return now
    }

    private mutating func coin() -> Bool {
        Bool.random(using: &rng)
    }

    private mutating func possibleActions() -> [Action] {
        var actions: [Action] = []
        if tapsLeft > 0 { actions.append(.tap(coin())) }
        if debounceGeneration != nil { actions.append(.fireDebounce) }
        if retryPending { actions.append(.fireRetry) }
        if let request {
            if request.applied {
                actions.append(.reply)
            } else {
                actions.append(.apply)
                if faultsLeft > 0 { actions += [.failDefinite, .failTransient] }
            }
            if faultsLeft > 0 { actions.append(.timeout) }
        }
        if reconcilePending {
            actions.append(.answerReconcile)
            if faultsLeft > 0 { actions.append(.failReconcile) }
        }
        if fetchesLeft > 0 { actions.append(.startFetch) }
        for (index, fetch) in fetches.enumerated() {
            actions.append(fetch.snapshot == nil ? .readFetch(index) : .deliverFetch(index))
        }
        return actions
    }

    private mutating func perform(_ action: Action) {
        switch action {
        case .tap(let value):
            tapsLeft -= 1
            lastTap = value
            handle(.intent(value), action)

        case .fireDebounce:
            guard let generation = debounceGeneration else { return }
            debounceGeneration = nil
            handle(.debounceFired(generation: generation), action)

        case .fireRetry:
            retryPending = false
            handle(.retryFired, action)

        case .apply:
            applyRequest()
            trace.append("\(action)")

        case .reply:
            guard let sent = request else { return }
            request = nil
            let reply =
                setup.emptyReplies && coin()
                ? nil
                : ToggleReply(value: serverValue, count: serverCount, version: setup.versioned ? serverVersion : nil)
            handle(.succeeded(generation: sent.generation, reply: reply), action)

        case .failDefinite, .failTransient:
            guard let sent = request else { return }
            request = nil
            faultsLeft -= 1
            let kind: FailureKind = if case .failDefinite = action { .definite } else { .transient }
            handle(.failed(generation: sent.generation, error: SimulatedError(), kind: kind), action)

        case .timeout:
            guard let sent = request else { return }
            faultsLeft -= 1
            settleFate()
            handle(.failed(generation: sent.generation, error: SimulatedError(), kind: .uncertain), action)

        case .answerReconcile:
            reconcilePending = false
            handle(.reconciled(serverValue), action)

        case .failReconcile:
            reconcilePending = false
            faultsLeft -= 1
            handle(.reconcileFailed(SimulatedError()), action)

        case .startFetch:
            fetchesLeft -= 1
            fetches.append(Fetch(startedAt: tick()))
            trace.append("\(action) at t\(now)")

        case .readFetch(let index):
            fetches[index].snapshot = (serverValue, serverCount, serverVersion)
            trace.append("\(action): \(serverValue)")

        case .deliverFetch(let index):
            let fetch = fetches.remove(at: index)
            guard let snapshot = fetch.snapshot else { return }
            let stamp = IngestStamp(startedAt: fetch.startedAt, version: setup.versioned ? snapshot.version : nil)
            handle(.ingest(snapshot.value, count: snapshot.count, stamp: stamp), "fetch lands: \(snapshot.value)")
        }
    }

    private mutating func applyRequest() {
        guard let sent = request, !sent.applied else { return }
        serverValue = sent.value
        serverVersion += 1
        request?.applied = true
    }

    /// A request we stop waiting for either already reached the server or never will.
    private mutating func settleFate() {
        if coin() { applyRequest() }
        request = nil
    }

    // MARK: - Running the reducer like the engine does

    private mutating func handle(_ event: ItemEvent<Bool>, _ label: some CustomStringConvertible) {
        let before = state
        let effects = state.reduce(event, at: tick(), policy: setup.policy)
        var outcomes: [ItemOutcome<Bool>] = []

        for effect in effects {
            switch effect {
            case .send(let generation, let value, _):
                if request != nil {
                    violations.append("sent generation \(generation) while another request was in flight")
                }
                request = Request(generation: generation, value: value)
            case .startDebounce(let generation):
                debounceGeneration = generation
            case .scheduleRetry:
                retryPending = true
            case .cancel(let generation):
                if request?.generation == generation { settleFate() }
            case .reconcile:
                reconcilePending = true
            case .notify(let outcome):
                outcomes.append(outcome)
            }
        }

        trace.append("\(label) → \(summary(effects))")
        check(event, before: before, outcomes: outcomes)
    }

    private func summary(_ effects: [ItemEffect<Bool>]) -> String {
        let s = state
        let confirmed = s.confirmed.map(String.init) ?? "?"
        return "D=\(s.desired) C=\(confirmed) server=\(serverValue) g=\(s.generation) \(s.status) "
            + "count=\(s.displayCount.map(String.init) ?? "-") fx=\(effects.map(Fx.init))"
    }

    // MARK: - The rules

    private mutating func check(_ event: ItemEvent<Bool>, before: ItemState<Bool>, outcomes: [ItemOutcome<Bool>]) {
        func fail(_ message: String) { violations.append(message) }

        // R2: the shown value changes only because of the user, a rollback, or fresh data about an
        // item that was failed or uncertain (never on a healthy network).
        if state.desired != before.desired {
            let isIntent = if case .intent = event { true } else { false }
            let isIngest = if case .ingest = event { true } else { false }
            let isRollback = outcomes.contains { if case .didRollback = $0 { true } else { false } }
            let ingestMayChange = !healthy && (before.status == .failed || before.status == .uncertain)
            if !(isIntent || isRollback || (isIngest && ingestMayChange)) {
                fail("flicker: desired changed \(before.desired) → \(state.desired) without a user action")
            }
        }

        // R3: errors only about the latest intent; confirmations only when true.
        for outcome in outcomes {
            switch outcome {
            case .didFail, .didRollback:
                guard case .failed(let generation, _, _) = event, generation == before.generation else {
                    fail("error reported for something other than the latest intent: \(outcome)")
                    continue
                }
            case .becameUncertain:
                if state.status != .uncertain { fail("reported uncertain while status is \(state.status)") }
            case .didConfirm(let value):
                if value != state.desired || value != serverValue {
                    fail("confirmed \(value), but desired=\(state.desired) server=\(serverValue)")
                }
            }
        }

        // R5: the engine and the reducer agree on what's in flight.
        if state.inFlight?.generation != request?.generation {
            let reducerSays = String(describing: state.inFlight?.generation)
            fail("reducer has generation \(reducerSays) in flight, network has \(String(describing: request))")
        }

        // Pending must always be waiting on something, or it would be stuck forever.
        if state.status == .pending && !state.isBusy {
            fail("pending with nothing under way")
        }

        // With nothing on the network, what we believe the server holds must be true.
        if request == nil, let confirmed = state.confirmed, confirmed != serverValue {
            fail("confirmed=\(confirmed) but the server holds \(serverValue)")
        }

        // R7: the shown count always matches the shown value.
        if let count = state.displayCount, count != otherLikes + (state.desired ? 1 : 0) {
            fail("count \(count) doesn't match desired=\(state.desired)")
        }
    }

    private mutating func checkSettled() {
        guard violations.isEmpty else { return }
        if state.isBusy || state.status == .pending {
            violations.append("settled while still busy or pending: \(state.status)")
        }
        // R1: "synced" is never a lie.
        if state.status == .synced && state.desired != serverValue {
            violations.append("synced, but desired=\(state.desired) server=\(serverValue)")
        }
        // R1 on a healthy network: the server ends with the user's last choice.
        if healthy && (state.status != .synced || serverValue != lastTap) {
            violations.append("healthy network ended \(state.status) with server=\(serverValue), last tap=\(lastTap)")
        }
    }
}
