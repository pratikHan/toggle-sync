import Foundation

/// Marks when a fetch started, so the data it brings back can't overwrite something newer (FR-17).
///
/// Take a stamp just before requesting a feed or a detail screen, and pass it to `ingest` with the
/// results. If a toggle was confirmed while the fetch was on its way, the fetch's older value is
/// ignored. One stamp works for every store:
///
/// ```swift
/// let stamp = FetchStamp.now()
/// let posts = try await api.feed()
/// likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
/// bookmarks.ingest(Dictionary(posts.map { ($0.id, $0.isBookmarked) }) { $1 }, fetchedAt: stamp)
/// ```
public struct FetchStamp: Sendable, Hashable, Comparable {
    let time: LogicalTime

    /// Marks the current moment. Safe to call from any thread.
    public static func now() -> FetchStamp {
        FetchStamp(time: LogicalClock.next())
    }

    /// Whether `lhs` was taken before `rhs`.
    public static func < (lhs: FetchStamp, rhs: FetchStamp) -> Bool {
        lhs.time < rhs.time
    }
}

/// The one logical clock shared by every store and fetch stamp, so a stamp from one store can be
/// compared with what another store learned.
enum LogicalClock {
    private final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var value: LogicalTime = 0
    }

    private static let counter = Counter()

    static func next() -> LogicalTime {
        counter.lock.withLock {
            counter.value += 1
            return counter.value
        }
    }
}
