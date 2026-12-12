# ToggleSync

[![CI](https://github.com/pratikHan/toggle-sync/actions/workflows/ci.yml/badge.svg)](https://github.com/pratikHan/toggle-sync/actions/workflows/ci.yml)

Correct optimistic likes, favorites and bookmarks for Swift apps, without writing the async state handling again for every button.

> 🚧 **Work in progress** — not ready for production use yet.

ToggleSync tracks a **desired** value (what the user last tapped) and a **confirmed** value (what the server acknowledged) for each item. It combines rapid taps into the fewest requests, ignores stale responses, and exposes pending or uncertain state, so your UI never flickers or ends up wrong.

## Planned features

- Instant optimistic UI with one source of truth per item, shared across screens
- Combines rapid taps: at most one request in flight per item, and the latest intent wins
- Out-of-order and stale responses can't flip the UI
- Failure policies (rollback or keep-and-retry), plus an explicit "uncertain" state for timeouts
- Optimistic counts that stay accurate ("124 likes")
- Safe merging of feed refreshes while a toggle is pending
- Support for SwiftUI, UIKit/Combine and `AsyncStream`
- Swift 6 concurrency, zero dependencies

## Requirements

iOS 17+, macOS 14+, tvOS 17+, watchOS 10+, visionOS 1+ · Swift 6

## Installation

Coming soon (Swift Package Manager).

## Development

```sh
swift build
swift test
swift format lint --strict --recursive Package.swift Sources Tests   # lint
swift format --in-place --recursive Package.swift Sources Tests      # auto-format
```

## License

MIT
