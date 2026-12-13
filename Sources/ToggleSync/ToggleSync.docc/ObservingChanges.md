# Observing changes

Show toggles in SwiftUI or UIKit, and react to confirmations and failures.

## SwiftUI

``ToggleSync/ToggleSync/subscript(_:)`` returns the item's ``ToggleState``, an `@Observable`
object. Each item has its own, and a property only changes when its value does, so a view
redraws only for the item, and the properties, it reads.

Pass the state into the view that shows it, rather than looking it up inside `body`. While a view
holds it, the store knows the item is on screen and never forgets it (see
<doc:MemoryAndRelaunch>).

```swift
ForEach(posts) { post in
    LikeButton(state: likes[post.id]) { likes.toggle(post.id) }
}
```

For controls that take a binding, such as `Toggle`, use
``ToggleSync/ToggleSync/binding(for:)``:

```swift
Toggle("Notify me", isOn: subscriptions.binding(for: channel.id))
```

## UIKit and async code

``ToggleSync/ToggleSync/updates(for:)`` yields the item's ``ToggleSnapshot`` at once and after
every visible change:

```swift
task = Task {
    for await snapshot in likes.updates(for: post.id) {
        heartButton.isSelected = snapshot.isOn
        countLabel.text = snapshot.count.map(String.init)
    }
}
```

``ToggleSync/ToggleSync/changes`` yields the ID of every item that changes, such as to reload
rows. To read once, use ``ToggleSync/ToggleSync/isOn(_:)``,
``ToggleSync/ToggleSync/count(_:)`` or ``ToggleSync/ToggleSync/snapshot(_:)``.

## Combine

``ToggleSync/ToggleSync/publisher(for:)`` and ``ToggleSync/ToggleSync/eventPublisher`` offer the
same as `updates(for:)` and `events`.

## Events

``ToggleSync/ToggleSync/events`` sends a ``ToggleEvent`` when the server confirms the user's
choice, refuses it, or contact is lost. Every access returns a new stream, so several parts of
your app can listen:

```swift
for await event in likes.events {
    switch event {
    case .didConfirm: haptics.success()
    case .didRollback(_, let error): showToast(error)
    case .didFail, .becameUncertain: break
    }
}
```

Events are only sent for the user's latest choice.

## Accessibility

``ToggleState/accessibilityValue`` suggests a VoiceOver value such as "On, saving" or "On, not
confirmed". It is in English; to localize it, build your own from ``ToggleState/isOn`` and
``ToggleState/status``.
