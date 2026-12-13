# Changelog

All notable changes to this project are documented here. The project follows
[Semantic Versioning](https://semver.org); before 1.0, minor versions may include breaking changes.

## [0.1.0] - 2026-12-13

First release.

### Added

- `ToggleSync<ID>` store, one per kind of toggle and shared across screens: `toggle`, `set(_:to:)`,
  `retry`, single and bulk `ingest`, `isOn`, `count`, `snapshot`.
- At most one request per item; taps during it are combined into one follow-up carrying the latest
  choice; taps that cancel out send nothing; optional debounce and cancel-in-flight.
- Replies never change the shown value; errors and uncertainty are reported only for the latest tap.
- Failure policies: rollback (default) or keep with `retry`; transient errors retried with
  exponential backoff and jitter; `URLError`-aware error classification, replaceable.
- Timeouts shown as uncertain, settled by an optional `reconcile` closure or by resending; optional
  request timeout.
- `FetchStamp` and server versions so stale fetch data can't overwrite newer knowledge; one stamp
  works for every store.
- Counts that stay right through rapid taps and replies without a count.
- SwiftUI: per-item `@Observable` `ToggleState`, `binding(for:)`, `accessibilityValue`.
- UIKit and Combine: `updates(for:)`, `changes`, `publisher(for:)`; events (`didConfirm`, `didFail`,
  `didRollback`, `becameUncertain`) as `events` and `eventPublisher`.
- Bounded memory: idle items nobody shows are forgotten past `idleItemLimit`.
- `unconfirmedChoices` for keeping taps across launches.
- DocC documentation and a demo app with a network chaos panel.
