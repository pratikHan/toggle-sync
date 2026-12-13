# ``ToggleSync``

Correct optimistic likes, favorites and bookmarks, without writing the async state handling
again for every button.

## Overview

Optimistic toggles look simple and keep going wrong: rapid taps send requests that arrive out of
order, a slow reply flips the heart back, a timeout rolls back a like the server actually saved,
and the feed and the detail screen disagree.

ToggleSync tracks two values for every item: what the user last asked for, which the screen
shows, and what the server last confirmed. Taps are combined so at most one request per item is on
the network, replies to older taps can't change what the user sees, failures roll back or stay for
a retry, and a timeout is shown as uncertain instead of guessed.

```swift
let likes = ToggleSync<Post.ID>(name: "like") { id, liked in
    let response = try await api.setLike(postID: id, liked: liked)
    return ToggleReply(value: response.liked, count: response.likeCount)
}

let stamp = FetchStamp.now()
let posts = try await api.feed()
likes.ingest(posts.map { ($0.id, $0.isLiked, count: $0.likeCount) }, fetchedAt: stamp)

likes.toggle(post.id)   // The heart fills at once; the request follows.
```

Start with <doc:GettingStarted>. <doc:HowItWorks> explains the rules that keep the value right.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:HowItWorks>
- ``ToggleSync/ToggleSync``
- ``ToggleConfiguration``
- ``ToggleReply``

### Showing state

- <doc:ObservingChanges>
- ``ToggleState``
- ``ToggleSnapshot``
- ``ToggleStatus``
- ``ToggleEvent``

### Server data

- <doc:FreshData>
- ``FetchStamp``

### Failures and timeouts

- <doc:FailuresAndUncertainty>
- ``FailurePolicy``
- ``FailureKind``
- ``Backoff``
- ``RequestTimedOut``

### Memory, relaunch and testing

- <doc:MemoryAndRelaunch>
- <doc:Testing>
