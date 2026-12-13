# Testing your toggles

Test code that uses a store without a network or real waiting.

## Control the server

`perform` is a plain closure, so a test can supply one that records calls, answers at once, or
fails:

```swift
let likes = ToggleSync<String>(name: "like") { id, liked in
    if id == "broken" { throw URLError(.badServerResponse) }
    return ToggleReply(value: liked, count: 10)
}
```

## Control time

Debounce, backoff and request timeouts wait on the store's `clock`, which can be any Swift
`Clock` with `Duration`. Pass a test clock that only moves when the test says so:

```swift
let clock = TestClock()   // Your own, or one from a library such as swift-clocks.
let likes = ToggleSync<String>(
    name: "like",
    configuration: ToggleConfiguration(debounce: .milliseconds(300)),
    clock: clock
) { id, liked in ... }

likes.toggle("a")
clock.advance(by: .milliseconds(300))   // The request goes out now.
```

## Observe the results

Read ``ToggleSync/ToggleSync/snapshot(_:)`` after the work settles, or listen to
``ToggleSync/ToggleSync/events`` for confirmations and failures. Store APIs are on the main actor,
so mark tests `@MainActor`.
