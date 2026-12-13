extension ItemState {
    /// Applies `event`, which happened at `now`, and returns the work it calls for. Pure and
    /// synchronous: no I/O, no clock, no concurrency, so every rule here can be tested with plain
    /// values.
    ///
    /// Rules:
    /// - Only user intents change `desired`, with two exceptions: a rollback, and a server that
    ///   answers the latest intent with a different value (it has decided, and resending would
    ///   loop forever).
    /// - At most one request is in flight. When it ends, if the server may not hold `desired`,
    ///   one follow-up carries the latest choice (FR-6, FR-11).
    /// - Every server answer updates `confirmed`, but only answers about the latest intent report
    ///   errors or uncertainty (FR-10, FR-13).
    /// - Results for a request that is no longer in flight (it was cancelled) are dropped: they
    ///   can't be ordered against newer answers.
    mutating func reduce(_ event: ItemEvent<Value>, at now: LogicalTime, policy: ReducerPolicy) -> [ItemEffect<Value>] {
        switch event {
        case .intent(let value):
            return intend(value, at: now, policy: policy)

        case .retry:
            guard status == .failed || status == .uncertain, !isBusy else { return [] }
            consecutiveFailures = 0
            error = nil
            status = .pending
            return advance()

        case .debounceFired(let generation):
            // A newer intent restarted the timer, or the taps cancelled out.
            guard isDebouncing, generation == self.generation else { return [] }
            isDebouncing = false
            return advance()

        case .retryFired:
            guard isRetryScheduled else { return [] }
            isRetryScheduled = false
            return advance()

        case .succeeded(let generation, let reply):
            return succeed(generation: generation, reply: reply, at: now)

        case .failed(let generation, let error, let kind):
            return fail(generation: generation, error: error, kind: kind, at: now, policy: policy)

        case .reconciled(let value):
            guard isReconciling else { return [] }
            isReconciling = false
            consecutiveFailures = 0
            learn(value, count: nil, version: nil, at: now)
            return settle()

        case .reconcileFailed:
            guard isReconciling else { return [] }
            isReconciling = false
            return retryOrGiveUp(policy: policy)

        case .ingest(let value, let count, let stamp):
            return ingest(value, count: count, stamp: stamp)
        }
    }

    private mutating func intend(_ value: Value, at now: LogicalTime, policy: ReducerPolicy) -> [ItemEffect<Value>] {
        generation += 1
        desired = value
        error = nil
        var effects: [ItemEffect<Value>] = []

        if policy.cancelsInFlight, let inFlight, inFlight.value != value {
            effects.append(.cancel(generation: inFlight.generation))
            self.inFlight = nil
            // The cancelled request may still have reached the server.
            forgetConfirmed(at: now)
        }
        if inFlight != nil || isRetryScheduled || isReconciling {
            // Whatever is under way reports back, and the latest choice is sent then (FR-6).
            status = .pending
            return effects
        }
        consecutiveFailures = 0
        guard needsSend else {
            // The taps cancelled out before anything was sent (FR-7).
            isDebouncing = false
            status = .synced
            return effects
        }
        status = .pending
        if policy.debounces {
            isDebouncing = true
            return effects + [.startDebounce(generation: generation)]
        }
        return effects + send()
    }

    private mutating func succeed(generation: Int, reply: ToggleReply<Value>?, at: LogicalTime) -> [ItemEffect<Value>] {
        guard let inFlight, inFlight.generation == generation else { return [] }
        self.inFlight = nil
        consecutiveFailures = 0

        let reply = reply ?? ToggleReply(value: inFlight.value)
        let isOlderThanKnown = reply.version.flatMap { version in confirmedVersion.map { version < $0 } } ?? false
        if !isOlderThanKnown {
            learn(reply.value, count: reply.count, version: reply.version, at: at)
        }
        if generation == self.generation, let confirmed, confirmed != inFlight.value {
            desired = confirmed
        }
        return settle()
    }

    private mutating func fail(
        generation: Int,
        error: any Error,
        kind: FailureKind,
        at now: LogicalTime,
        policy: ReducerPolicy
    ) -> [ItemEffect<Value>] {
        guard let inFlight, inFlight.generation == generation else { return [] }
        self.inFlight = nil
        let isLatest = generation == self.generation

        switch kind {
        case .definite:
            return refuse(error, isLatest: isLatest, policy: policy)

        case .transient:
            consecutiveFailures += 1
            guard consecutiveFailures < policy.maxAttempts else {
                return refuse(error, isLatest: isLatest, policy: policy)
            }
            isRetryScheduled = true
            return [.scheduleRetry(attempt: consecutiveFailures + 1)]

        case .uncertain:
            // The server may have applied the request, so what it holds is no longer known.
            forgetConfirmed(at: now)
            consecutiveFailures += 1
            let effects = isLatest ? becomeUncertain() : []
            if policy.reconciles {
                isReconciling = true
                return effects + [.reconcile]
            }
            // Resending is safe because the value is absolute (FR-2).
            return effects + retryOrGiveUp(policy: policy)
        }
    }

    /// The server definitely did not apply the request.
    private mutating func refuse(_ error: any Error, isLatest: Bool, policy: ReducerPolicy) -> [ItemEffect<Value>] {
        consecutiveFailures = 0
        // The user already changed their mind, so the error is not theirs to see (FR-13).
        guard isLatest else { return advance() }
        // Fresh data showed the server already holds the user's choice.
        guard needsSend else {
            status = .synced
            return []
        }
        if policy.onFailure == .rollback, let confirmed {
            desired = confirmed
            status = .synced
            return [.notify(.didRollback(error))]
        }
        status = .failed
        self.error = error
        return [.notify(.didFail(error))]
    }

    private mutating func ingest(_ value: Value, count: Int?, stamp: IngestStamp) -> [ItemEffect<Value>] {
        // Either signal is enough: a reply without a version can be newer than a fetch whose
        // version looks current.
        let isOlderVersion = stamp.version.flatMap { version in confirmedVersion.map { version < $0 } } ?? false
        let startedTooEarly = staleBefore.map { stamp.startedAt < $0 } ?? false
        guard !isOlderVersion, !startedTooEarly else { return [] }
        learn(value, count: count, version: stamp.version, at: stamp.startedAt)

        // While the user's choice is on its way, it stays on screen; the server's answer sorts it
        // out (FR-16).
        guard status != .pending, !isBusy else { return [] }
        desired = value
        status = .synced
        error = nil
        consecutiveFailures = 0
        return []
    }

    /// Records what the server holds.
    private mutating func learn(_ value: Value, count: Int?, version: Int?, at: LogicalTime) {
        confirmed = value
        if let count {
            self.count = CountSnapshot(serverCount: count, value: value)
        }
        if let version {
            confirmedVersion = version
        }
        staleBefore = max(staleBefore ?? at, at)
    }

    /// The server may now hold either value. Fetches that started before now can't say which.
    private mutating func forgetConfirmed(at now: LogicalTime) {
        confirmed = nil
        staleBefore = max(staleBefore ?? now, now)
    }

    /// After the server answered: done if it holds the user's choice, otherwise send it.
    private mutating func settle() -> [ItemEffect<Value>] {
        guard needsSend else {
            status = .synced
            error = nil
            return [.notify(.didConfirm(desired))]
        }
        status = .pending
        return advance()
    }

    /// Once nothing is under way: send the latest choice if the server may not hold it.
    private mutating func advance() -> [ItemEffect<Value>] {
        guard !isBusy else { return [] }
        guard needsSend else {
            status = .synced
            error = nil
            return []
        }
        return send()
    }

    private mutating func send() -> [ItemEffect<Value>] {
        let attempt = consecutiveFailures + 1
        inFlight = InFlight(generation: generation, value: desired, attempt: attempt)
        return [.send(generation: generation, value: desired, attempt: attempt)]
    }

    private mutating func retryOrGiveUp(policy: ReducerPolicy) -> [ItemEffect<Value>] {
        guard consecutiveFailures < policy.maxAttempts else {
            // Out of attempts: keep the user's choice on screen, marked uncertain, until they retry
            // or fresh data arrives.
            return becomeUncertain()
        }
        isRetryScheduled = true
        return [.scheduleRetry(attempt: consecutiveFailures + 1)]
    }

    private mutating func becomeUncertain() -> [ItemEffect<Value>] {
        guard status != .uncertain else { return [] }
        status = .uncertain
        return [.notify(.becameUncertain)]
    }
}
