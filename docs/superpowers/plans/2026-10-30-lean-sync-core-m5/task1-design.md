# M5 Task 1: the history machine — design notes

The machine follows M4's chat-list machine (`SyncCore/ChatList/`): its own object, its own tokens, and content as
handles the host fills.

## Boundary (`SyncCore/History/Boundary.lean`)

- **`Key`** `{ peer, thread : Option Nat, space : Nat }`: `ManagedMessageHistoryHoles`' `LocationKey`. The host encodes
  the space (`.everywhere`, a tag, a custom tag).
- **`Direction`**: `range start end` or `around anchor`, as Postbox's `MessageHistoryViewRelativeHoleDirection`.
- **`Shape`**: the request kind's facts that the rows read.
  - `aroundInfers`: direct, no thread, `.everywhere`, Cloud; `aroundHoleFillRange` applies.
  - `sparseAround`: a thread, sublist or custom tag; the `count/2 - 1` rule closes all.
  - `implicit`: live location; always closes `1...max-1`.
  - `reconciles`: `historyFillReconciles`; a confirmation runs.
- **`Entry`** `{ key, direction, count, shape }`, and **`Source`**: `view | thread | preload`.
- **`Bounds`** `{ offsetId, addOffset : Int, limit, maxId, minId, lo, hi }`, from `bounds : Direction → count → Bounds`,
  which is `getHistory`'s rule for every kind (H-e):
  - upward: `max_id` is `end + 1`;
  - downward: `min_id` is 0 at 1;
  - around: `min_id` is 0 and `max_id` is the maximum.
  `#guard`s pin today's `getHistory` numbers.
- **`Answer H`**:
  - `page content ids total offsetIdOffset inexact`;
  - `notModified`, which today closes `lo...hi` like an empty answer;
  - `failed err`;
  - `unavailable`: the request cannot be built (H-a's `.never()` cases); definite.
- **`closedBy : Entry → Bounds → Answer → (lo, hi)`**: today's rules.
  - An empty answer or `implicit` closes `lo...hi`.
  - An around answer with `aroundInfers` closes `aroundHoleFillRange`.
  - Otherwise the fetched span plus the anchor, or all of `lo...hi` under `sparseAround` when
    `ids.length ≤ count/2 - 1`.
  - A range closes from its start to the farthest returned id.
- **The confirmation**: inputs `candidates token (ids : List Nat)`, then `confirmed token (gone : List Nat)` or a
  failure. `confirmPlan : edge → cands → limit → (batch, lo, hi)` is `historyFillConfirmationPlan` (at most 200,
  nearest the edge, ties to the lower id, the cut just before the nearest left-over on each side).
- **`Plan H`** `{ entry, content : H, closed : (lo, hi), confirmation : Option (List Nat) }`.
- **Effects**:
  - `send token entry bounds`;
  - `readCandidates token entry (lo, hi) ids`, where the host reads the stored ids of the closed range that the answer
    leaves out, at most `200 + 1 + ids` nearest the edge;
  - `confirm token batch`;
  - `commit token plan`;
  - `startTimer token millis`;
  - `cancel token`.

## Rows (`SyncCore/History/Step.lean`)

- **State.**
  - `wanted : List (Source × Entry)`.
  - Per key, at most one `running`, one of:
    - `request t e failures`
    - `reading t e answer`
    - `confirming t e plan`
    - `committing t e`
  - `paused : List (Entry × Option Token)`: an entry's 20 s pause, keyed by the whole entry as today.
  - `waiting`: backoffs per entry.
  - `nextToken`.
- **Start.** For each key without a running fill, the best wanted entry starts: views first, then threads, then the
  preloader, and not paused or backing off. The preloader's running fills are at most 3. `start` runs after every row
  that frees a key or a preload slot.
- **An answer.**
  - `unavailable` (H-a) and `failed` back off with the account's curve. A definite error waits `retryDelay` like a
    transient one: we never abandon history loading.
  - A `page` or `notModified` with `reconciles` reads candidates first; otherwise it commits.
  - The candidates plan the confirmation: an empty batch commits at once, otherwise `confirm` runs.
  - A confirmation failure backs off (H-c), and the hole is not closed.
- **A commit's end** pauses its entry for 20 s (`startTimer`). Its key is free, and the next start runs.
- **`unwanted`**:
  - With no wants left for the key, a running request or confirmation is cancelled (H-b); a running commit ends on its
    own.
  - It drops the entry's pause and backoff.

## Host guard (Task 6, recorded here for the proofs)

A commit closes only ids that were in one of the key's holes when its request was sent. The host reads the key's holes
over `lo...hi` in the send's transaction and keeps them with the request's content. A hole added mid-flight over ids
that weren't in a hole survives the commit (H-d).

An account reset in between (M4's `chatListResetEpoch`, generalised to `resetEpoch`) makes the commit close nothing; the
messages still go through the filters. The model's world carries the same rule (Task 2).
