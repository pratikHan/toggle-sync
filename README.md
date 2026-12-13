# ToggleSync

[![CI](https://github.com/pratikHan/toggle-sync/actions/workflows/ci.yml/badge.svg)](https://github.com/pratikHan/toggle-sync/actions/workflows/ci.yml)

Correct optimistic likes, favorites and bookmarks for Swift apps, without writing the async state
handling again for every button.

ToggleSync tracks what the user last tapped and what the server last confirmed, for every item. It
combines rapid taps into the fewest requests, ignores stale replies and stale feed data, rolls back
or keeps failures, and shows timeouts as uncertain instead of guessing. Swift 6, zero dependencies.

> **Status: 0.1.0.** The API may still change before 1.0.

## Bugs this prevents

Each GIF is the included demo app on a deliberately bad network: a typical hand-written like button
(**Naive**) next to ToggleSync, with what the server really holds underneath each heart.

| Rapid taps | Stale feed refresh | Timeout |
|:---:|:---:|:---:|
| <img src="docs/images/rapid-taps.gif" width="260" alt="Four quick taps: the naive heart flickers and ends liked while the server says unliked; ToggleSync sends two requests and matches the server"> | <img src="docs/images/stale-refresh.gif" width="260" alt="A feed that started before a like lands late: the naive heart is undone, ToggleSync keeps the like"> | <img src="docs/images/timeout.gif" width="260" alt="A request times out: ToggleSync dims the heart, resends, and confirms it"> |
| Replies arrive out of order. The naive heart flickers and ends **wrong**. ToggleSync sends 2 requests for 4 taps and ends right. | A refresh that started before the like lands after it. The naive heart is **undone**. ToggleSync ignores the stale data. | The reply never comes. ToggleSync marks the like **uncertain**, resends it safely, and confirms it. |

Also handled: failures reported for taps the user already reversed, counts drifting after fast taps
("124 likes" off by one), and screens disagreeing about the same item.

## Quick start

```swift
import ToggleSync

// 1. Declare once, and share this instance across screens.
let likes = ToggleSync<Post.ID>(name: "like") { id, liked in
    // Set an ABSOLUTE value — never "flip" — so retries are safe.
    let response = try await api.setLike(postID: id, liked: liked)
    return ToggleReply(value: response.liked, count: response.likeCount)
}

// 2. Seed it from fetches. Stamp the start, so late data can't undo a newer like.
let stamp = FetchStamp.now()
let posts = try await api.feed()
likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)

// 3. Toggle. The heart changes at once; the request follows.
likes.toggle(post.id)
```

### SwiftUI

```swift
struct LikeButton: View {
    let state: ToggleState          // likes[post.id]
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Label("\(state.count ?? 0)", systemImage: state.isOn ? "heart.fill" : "heart")
        }
        .opacity(state.isUncertain ? 0.6 : 1)
        .accessibilityValue(state.accessibilityValue)
    }
}

LikeButton(state: likes[post.id]) { likes.toggle(post.id) }
```

Each item has its own `@Observable` state, so liking one post redraws one button, not the feed.
`likes.binding(for:)` gives a `Binding<Bool>` for controls such as `Toggle`.

### UIKit, Combine and events

```swift
for await snapshot in likes.updates(for: post.id) { heartButton.isSelected = snapshot.isOn }
likes.publisher(for: post.id).sink { snapshot in … }

for await event in likes.events {
    if case .didRollback(_, let error) = event { showToast(error) }
}
```

## How it works

- **At most one request per item.** Taps while it runs only change what's shown; when it finishes,
  at most one follow-up carries the latest choice. Taps that cancel out send nothing.
- **Replies never move the heart.** They update what the server is known to hold, not what the user
  chose, so a slow reply to an old tap can't flip it back.
- **Errors only for the latest tap.** A failure the user already reversed is never shown.
- **Absolute values** make combining taps, retries and resending after a timeout safe.
- **Timeouts are uncertain**, not failed: the store resends, or asks the server via an optional
  `reconcile` closure.
- **Counts** are the server's count adjusted by the user's pending choice, so they can't drift.

All the rules live in one pure function, covered by unit tests and by thousands of seeded random
simulations that check, after every event, that the server ends with the user's last choice and the
heart never changes by itself. Those simulations found two stale-data bugs before release.

## Configuration

```swift
ToggleSync<Post.ID>(
    name: "like",
    configuration: ToggleConfiguration(
        debounce: .milliseconds(300),    // wait for taps to settle before the first send
        onFailure: .keep,                // or .rollback (default)
        maxAttempts: 3,
        backoff: .exponential(),
        requestTimeout: .seconds(15),
        idleItemLimit: 1_000             // forget idle items nobody shows
    ),
    reconcile: { id in try await api.post(id).isLiked },
    perform: { id, liked in try await api.setLike(postID: id, liked: liked) }
)
```

## Demo

Open `Demo/ToggleSyncDemo.swiftpm` in Xcode or Swift Playgrounds and run it. Use the network
button to add latency, jitter, failures and timeouts, then tap both hearts quickly.

## Requirements

iOS 17+, macOS 14+, tvOS 17+, watchOS 10+, visionOS 1+ · Swift 6

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/pratikHan/toggle-sync.git", from: "0.1.0")
]
```

Then add `"ToggleSync"` to your target's dependencies.

## Documentation

The DocC catalog in `Sources/ToggleSync/ToggleSync.docc` covers getting started, how it works,
fresh data, failures and timeouts, observation, memory and relaunch, and testing. Build it with
**Product › Build Documentation** in Xcode.

## Development

```sh
swift build
swift test
TOGGLESYNC_RUNS=300000 swift test --filter PropertyTests   # longer random sweep
swift format lint --strict --recursive Package.swift Sources Tests
```

## License

MIT
