/// The open `AsyncStream`s for one feed of values. An `AsyncStream` has a single consumer, so
/// each subscriber gets its own stream and every value is sent to all of them.
struct Subscribers<Element: Sendable> {
    private var continuations: [Int: AsyncStream<Element>.Continuation] = [:]
    private var nextToken = 0

    var count: Int { continuations.count }
    var isEmpty: Bool { continuations.isEmpty }

    /// Adds `continuation` and returns the token that removes it.
    mutating func add(_ continuation: AsyncStream<Element>.Continuation) -> Int {
        nextToken += 1
        continuations[nextToken] = continuation
        return nextToken
    }

    mutating func remove(_ token: Int) {
        continuations[token] = nil
    }

    func yield(_ element: Element) {
        for continuation in continuations.values {
            continuation.yield(element)
        }
    }
}
