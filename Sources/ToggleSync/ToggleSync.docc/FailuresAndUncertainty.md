# Failures and timeouts

What happens when the server says no, the network drops, or a request never comes back.

## Three kinds of failure

Every error `perform` throws is sorted into a ``FailureKind`` by
``ToggleConfiguration/classify``:

| Kind | Example | What the store does |
|------|---------|---------------------|
| ``FailureKind/definite`` | HTTP 400 or 500, or an error before sending | Applies the ``FailurePolicy`` |
| ``FailureKind/transient`` | No connection before sending | Retries after a backoff, then treats it as definite |
| ``FailureKind/uncertain`` | Timeout, or connection lost after sending | Marks the item uncertain and finds out |

The default classifier understands `URLError`. Anything else is definite, so if you want to retry
a 503, provide your own:

```swift
var configuration = ToggleConfiguration()
configuration.classify = { error in
    if let error = error as? APIError, error.status == 503 { return .transient }
    return FailureKind(classifying: error)
}
```

## Rollback or keep

With ``FailurePolicy/rollback``, the default, a refused choice goes back to the server's value and
``ToggleEvent/didRollback(_:error:)`` is sent, so you can show a toast. With
``FailurePolicy/keep``, the choice stays on screen as ``ToggleStatus/failed`` and
``ToggleEvent/didFail(_:error:)`` is sent; offer a retry with
``ToggleSync/ToggleSync/retry(_:)``.

Either way, a failure is only reported if it is about the user's latest choice. If the user
already tapped again, the failed request is quietly replaced by one with the new choice.

## Timeouts are uncertain, not failed

When a request times out, the server may or may not have applied it. Rolling back would be a
guess, and often a wrong one. The item becomes ``ToggleStatus/uncertain`` and
``ToggleEvent/becameUncertain(_:)`` is sent. Then:

- with a `reconcile` closure, the store asks the server for the item's value and settles on it;
- without one, it sends the user's choice again after a backoff, which is safe because the value
  is absolute.

```swift
let likes = ToggleSync<Post.ID>(
    name: "like",
    configuration: ToggleConfiguration(requestTimeout: .seconds(15)),
    reconcile: { id in try await api.post(id).isLiked },
    perform: { id, liked in try await api.setLike(postID: id, liked: liked) }
)
```

If every attempt fails, the item stays uncertain until the user taps, calls
``ToggleSync/ToggleSync/retry(_:)``, or fresh data arrives. Showing an uncertain value dimmed
tells the user it isn't confirmed without taking their choice away.

## Retries

``ToggleConfiguration/maxAttempts`` counts the first try; the default is 3.
``ToggleConfiguration/backoff`` decides the wait before each retry: exponential with full jitter by
default, or ``Backoff/constant(_:)``.

## Cancelling the request in flight

By default a request in flight is allowed to finish, and the latest choice follows it. Set
``ToggleConfiguration/cancelsInFlight`` only for APIs where cancelling is harmless: a cancelled
request may still reach the server, so the store treats the server's value as unknown and sends
the new choice at once.
