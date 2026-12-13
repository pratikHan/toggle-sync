# Getting started

Declare a toggle once, seed it from your fetches, and show it on every screen.

## Declare one store per kind of toggle

Create a ``ToggleSync/ToggleSync`` for each kind of toggle, such as likes or bookmarks, and share
that one instance everywhere, for example from your dependency container. Every screen then shows
the same value for the same item.

```swift
let likes = ToggleSync<Post.ID>(name: "like") { id, liked in
    let response = try await api.setLike(postID: id, liked: liked)
    return ToggleReply(value: response.liked, count: response.likeCount)
}
```

The closure is `perform`. It runs off the main actor and must **set an absolute value**:
"liked = true", never "flip the like". An absolute request can be repeated safely, which lets the
store combine taps, retry, and resend after a timeout without ever undoing the user's choice.

If the response has nothing useful in it, return nothing; success then means the value was set:

```swift
let bookmarks = ToggleSync<Post.ID>(name: "bookmark") { id, saved in
    try await api.setBookmark(postID: id, saved: saved)
}
```

## Seed it from your fetches

Tell the store what the server said whenever a feed or detail screen loads. Take a
``FetchStamp`` just before the request goes out, so data that was already on its way when a like
was confirmed can't undo it:

```swift
let stamp = FetchStamp.now()
let posts = try await api.feed()
likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)
```

See <doc:FreshData> for counts, versions and single items.

## Toggle

```swift
likes.toggle(post.id)
likes.set(post.id, to: true)
```

The new value shows at once. Tapping again while a request is on its way doesn't send another
request; when the first one finishes, at most one more is sent, carrying the latest choice.

## Show it

In SwiftUI, pass the item's ``ToggleState`` into the view that shows it:

```swift
struct LikeButton: View {
    let state: ToggleState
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

Only that button redraws when that post changes. For UIKit, Combine and events, see
<doc:ObservingChanges>.

## React to failures

```swift
for await event in likes.events {
    if case .didRollback(_, let error) = event {
        showToast("Couldn't save your like: \(error.localizedDescription)")
    }
}
```

By default a refused like goes back to the server's value. See <doc:FailuresAndUncertainty> to
keep it on screen with a retry instead, and for how timeouts are handled.
