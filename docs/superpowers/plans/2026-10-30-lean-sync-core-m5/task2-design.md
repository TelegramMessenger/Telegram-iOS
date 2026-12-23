# M5 Task 2: history in the world — design notes

The world is composed beside `CWorld`, as M4 did for the chat list: `HWorld` adds `HistoryWorld`. The M3 world's steps
touch it only at a kill and a launch, which take the history machine with the app's core.

## The history world (`Model/HistoryWorld.lean`)

- **Server.** Chats, each with the ids the server has (`server : List Nat`), and `nextId`, so a new message's id is
  above every id so far.
- **Store.** Per chat:
  - `stored : List Nat`;
  - `holes : List (Nat × Nat)`, inclusive ranges; a fresh login has `(1, topId)`.
  The world keeps `deleted`, every deletion the store has heard of (D2's record; the age rule makes "since the request"
  the record's span), and `gaps`, an epoch counted at every gap.
- **Environment steps** (not quiescent):
  - `newMessage chat`: the server and the store both get it (the account's sync delivers it).
  - `delete chat id`: a delivered deletion; it leaves the server and the store and is recorded.
  - `gap chat lo hi`: a missed stretch, as `differenceTooLong` or a channel too-long answer. The server deletes some
    ids in `[lo, hi]` that the store does not hear of, and the store gets a hole over `[lo, hi]`; `gaps` moves.
  - `viewOn chat`, `viewOff chat`.
- **The machine** runs at content `Token`, as M4's world: the host's `want` feeds a viewed chat's first hole
  (`.range hi lo` downward from its top hole, the view's `firstHole()` shape).
- **Answers.** `getHistory` over the server's ids with the request's `Bounds`:
  - upward, the `limit` lowest in the range;
  - downward, the `limit` highest below `offsetId` and above `minId`;
  - around, half the limit at or above the anchor and the rest below.
  The page records the `gaps` epoch it was sent under.
- **Confirmation.** Some chats confirm (`reconciles`). Their candidates are the stored ids of the closed range the page
  leaves out, and a candidate is confirmed gone when the server no longer has it.
- **The commit (the host's guard).** If `gaps` moved since the request was sent, it stores the page (minus `deleted`)
  and closes nothing (H-d). Otherwise it stores the page minus `deleted`, deletes the confirmed-gone ids, and removes
  `closed` from the holes.

## The claims (Task 3)

- `AgreesH`: for every chat and every id outside its holes, `id ∈ stored ↔ id ∈ server`. This is M3's `Agrees` for
  history.
- `guard_needed`: a counterexample run in the tests. Without the epoch, a page from before a gap reveals a ghost.

## Liveness (Task 4)

A viewed chat reaches no holes, by M4's chosen-run shape: drain, then fill from quiet.

The measure is the number of server ids inside holes, then the number of holes:
- a non-empty page stores at least one server id in a hole and closes it;
- an empty page closes a whole hole.

To be checked empirically on random sessions before proving, as the memory notes advise.
