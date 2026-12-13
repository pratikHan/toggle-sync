#if canImport(Combine)
    import Combine

    extension ToggleSync {
        /// The item's state now and after every visible change, for Combine (FR-22).
        public func publisher(for id: ID) -> AnyPublisher<ToggleSnapshot, Never> {
            touch(id)
            if let subject = subjects[id] {
                return subject.eraseToAnyPublisher()
            }
            let subject = CurrentValueSubject<ToggleSnapshot, Never>(currentSnapshot(id))
            subjects[id] = subject
            return subject.eraseToAnyPublisher()
        }

        /// Confirmations, failures, rollbacks and lost contact, for Combine (FR-23).
        public var eventPublisher: AnyPublisher<ToggleEvent<ID>, Never> {
            eventSubject.eraseToAnyPublisher()
        }
    }
#endif
