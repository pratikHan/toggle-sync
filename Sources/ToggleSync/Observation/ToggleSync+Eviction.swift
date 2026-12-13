#if canImport(Combine)
    import Combine
#endif

extension ToggleSync {
    /// Every choice the server hasn't confirmed yet: pending, failed or uncertain (FR-25).
    ///
    /// A hook for keeping taps across launches. Save it when the app moves to the background, and
    /// on the next launch call ``set(_:to:)`` for each entry. Resending is safe because the values
    /// are absolute. For delivery that survives being offline for days, send through a durable
    /// queue such as Outbox from `perform`.
    public var unconfirmedChoices: [ID: Bool] {
        engine.items.compactMapValues { $0.status == .synced ? nil : $0.desired }
    }

    /// Items the store tracks, for tests.
    var trackedCount: Int { lastUsed.count }

    func touch(_ id: ID) {
        useCount += 1
        lastUsed[id] = useCount
        useLog.append((useCount, id))
        if useLog.count > 2 * lastUsed.count + 64 {
            dropStaleUses()
        }
    }

    /// Keeps only each item's latest use, in order. Linear, and no sorting.
    private func dropStaleUses() {
        useLog.removeAll { lastUsed[$0.id] != $0.order }
    }

    func touchIfKnown(_ id: ID) {
        if lastUsed[id] != nil {
            touch(id)
        }
    }

    /// Once the store tracks more than `idleItemLimit` items, forgets the least recently used idle
    /// ones (FR-24). It goes down to 90% of the limit, so the scan runs once per tenth of the limit
    /// rather than on every new item.
    func evictIfNeeded() {
        guard let limit = idleItemLimit, lastUsed.count > limit, lastUsed.count >= evictionPausedBelow else {
            return
        }
        let excess = lastUsed.count - (limit - limit / 10)
        var forgotten = 0
        // Oldest use first; an entry whose item was used again since is skipped.
        for (order, id) in useLog {
            guard forgotten < excess else { break }
            if lastUsed[id] == order, canForget(id) {
                forget(id)
                forgotten += 1
            }
        }
        dropStaleUses()
        // Everything else is busy or on screen. Scanning again before the store grows by a tenth
        // would find the same, and growing the wait with the store keeps the cost per item small.
        evictionPausedBelow = forgotten < excess ? lastUsed.count + max(1, lastUsed.count / 10) : 0
    }

    /// Whether the item is idle and nothing outside the store follows it.
    private func canForget(_ id: ID) -> Bool {
        if let item = engine[id], item.isBusy || item.status != .synced {
            return false
        }
        if itemSubscribers[id] != nil {
            return false
        }
        // A view holding the state shows the item; the store's own reference doesn't count.
        if var state = states.removeValue(forKey: id) {
            let onlyHeldHere = isKnownUniquelyReferenced(&state)
            states[id] = state
            if !onlyHeldHere { return false }
        }
        #if canImport(Combine)
            // Subscriptions hold the subject, so a unique reference means no one is subscribed.
            if var subject = subjects.removeValue(forKey: id) {
                let onlyHeldHere = isKnownUniquelyReferenced(&subject)
                subjects[id] = subject
                if !onlyHeldHere { return false }
            }
        #endif
        return true
    }

    private func forget(_ id: ID) {
        engine.forget(id)
        states[id] = nil
        lastUsed[id] = nil
        #if canImport(Combine)
            subjects[id] = nil
        #endif
    }
}
