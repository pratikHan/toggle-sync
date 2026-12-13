# Memory and relaunch

How the store stays small in an endless feed, and how to keep unconfirmed taps across launches.

## Forgetting idle items

Once a store tracks more than ``ToggleConfiguration/idleItemLimit`` items (1,000 by default), it
forgets the least recently used ones, down to 90% of the limit. It only forgets an item that is
synced with nothing on its way, and that nothing outside the store follows: no view holds its
``ToggleState``, and no stream or Combine subscriber is attached.

A forgotten item is new to the store again: it reads as off until it is ingested again. Set
`idleItemLimit` to `nil` to keep every item.

SwiftUI offers no way to ask whether a view still watches an object, so the store relies on the
view holding it. Pass ``ToggleState`` into the view that shows it, as a property, and the item
stays while that view is on screen.

## Keeping taps across launches

``ToggleSync/ToggleSync/unconfirmedChoices`` lists every choice the server hasn't confirmed:
pending, failed or uncertain. Save it when the app moves to the background, and set each entry
again on the next launch, after seeding the store:

```swift
// Moving to the background
saveToDisk(likes.unconfirmedChoices)

// Next launch
for (id, liked) in loadFromDisk() {
    likes.set(id, to: liked)
}
```

Resending is safe because the values are absolute. For delivery that must survive days offline or
a reboot mid-request, have `perform` hand the request to a durable queue such as Outbox.
