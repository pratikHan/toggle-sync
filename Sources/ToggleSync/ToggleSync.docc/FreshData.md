# Fresh data from the server

Feed server values in without letting old data overwrite newer knowledge.

## Ingest what fetches bring back

Call ``ToggleSync/ToggleSync/ingest(_:isOn:count:version:fetchedAt:)`` for one item, or pass a
dictionary or a list of `(id, isOn, count)` for a whole page:

```swift
likes.ingest(post.id, isOn: post.isLiked, count: post.likeCount, fetchedAt: stamp)
likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
bookmarks.ingest(Dictionary(posts.map { ($0.id, $0.isBookmarked) }) { $1 }, fetchedAt: stamp)
```

The server's value is always noted. It is also shown, unless the user's own choice is on its way:
then the user's choice stays on screen and the request in flight settles it.

## Stamp the start of each fetch

A fetch can start before a like and land after the like was confirmed. Its data is older than
what the store knows, and applying it would undo the like. Take a ``FetchStamp`` just before the
request goes out and pass it with the results:

```swift
let stamp = FetchStamp.now()
let posts = try await api.feed()
likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
```

Data from a fetch that started before the item last heard from the server is ignored. The same
applies after a timeout or a cancelled request: from that moment the server may hold either value,
so only fetches that started later can say which.

One stamp works for every store, so a single feed request can seed likes and bookmarks alike.
Without a stamp, data counts as fetched just now. That is fine for a fetch that can't overlap a
tap, and wrong for one that can.

## Versions

If your API returns a version or timestamp that increases with every change, pass it as `version`
and in ``ToggleReply/version``. A fetch is ignored if either its version is older than one the
item has seen, or it started too early.

## Counts

Pass the server's count with each value. The store shows that count, adjusted by one while the
user's choice differs from the value it was counted with. Read it with
``ToggleSync/ToggleSync/count(_:)`` or ``ToggleState/count``.
