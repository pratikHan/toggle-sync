# How it works

The rules that keep an optimistic toggle right, whatever order things happen in.

## Two values per item

For every item the store keeps:

- **desired**: what the user last asked for. The screen shows this.
- **confirmed**: what the server last said, or unknown.
- **generation**: a number that goes up with every tap. Each request carries the generation that
  caused it.

When the two values agree and nothing is on its way, the item is ``ToggleStatus/synced``.

## One request at a time

At most one request per item is on the network. Taps made while it runs only change *desired*.
When the request finishes, the store compares what the server now holds with what the user wants:

- the same: done, nothing more is sent;
- different: one more request is sent, with the latest choice.

So like, unlike, like in quick succession sends one request: by the time it finishes, the server
already holds the latest choice. However many taps land while a request is on its way, they add at
most one more. Taps that cancel out before anything is sent send nothing.

## Replies never move the heart

A reply updates *confirmed*, because it is what the server holds, but it never changes
*desired*. A slow reply to an older tap therefore can't flip the heart back, and only replies about
the latest tap can report an error or uncertainty. The two deliberate exceptions are a rollback
after the server refuses the latest choice, and a server that answers the latest request with a
different value: it has decided, and resending would loop forever.

## Absolute values

Requests say "set liked to true", never "toggle". Sending one twice has the same effect as once,
which is what makes combining taps, retrying, and resending after a timeout safe.

## Counts

A count is stored together with the value the server counted it with. The count shown is that
count, plus one or minus one if the user's choice differs. It can't drift however fast the user
taps, and it stays right when a reply carries a value but no count.

## Pure rules, tested hard

All of these rules live in one pure, synchronous function that takes the item's state and an
event and returns the new state and the work to do. Besides unit tests for every transition, a
seeded simulation runs thousands of random tap sequences against a network that delays, reorders,
fails and times out, and checks after every event that the server ends with the user's last choice,
the heart never changes by itself, and errors are only reported for the latest tap.
