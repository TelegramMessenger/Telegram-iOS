# Task D2: `finishPollCycle` is the only place isUpdating goes false

Spec: section 3 point 6 ("`isUpdating` changes through one `finishPollCycle()` called from today's three sites").
D2 runs after Q1, E1, E2 and D1. Its anchors are cut from that composition: the drafts of Q1/E1/E2 in this directory
(`tasks-Q.json`, `move_E1.py`, `move_E2.py`, `tasks-E.json`) applied in order to `c8f03248d4`, then D1. Two of D2's
three anchors are also `c8f03248d4` text. The third, `channelResetsEnded`, is E2's; see "Assumed earlier edits" for
its exact text and for what D2 becomes if E2 changes.

## Goal

isUpdating goes false in three places at `c8f03248d4`, and in two after E2. Make `finishPollCycle(events:)`, already
the end of every getDifference chain, the one place where that happens, so "where does the cycle end" has one answer
in the code.

## Today

### At `c8f03248d4` (`submodules/TelegramCore/Sources/State/AccountStateManager.swift`)

Every write of `currentIsUpdatingValue` (whose `didSet`, `:255-259`, publishes a change to `isUpdatingValue`), found
with `git grep -nP 'currentIsUpdatingValue = (true|false)'`:

| line | write | where | reached from |
| --- | --- | --- | --- |
| `:254` | `= true` (initial value) | declaration | — |
| `:832` | `= true` | the start of every pollDifference operation (`startFirstOperation`) | each poll of a chain, so it repeats within a cycle; `didSet` publishes only a change |
| `:775` | `= false` | `checkChannelOperationsCompletion`, the replay callback of the merged channel resets (after `deliverOn(self.queue)`) | `checkChannelOperationsCompletion` runs past its two guards only once `canComplete` is set, which only `finishPollCycle` (`:795`) does. It is called from `finishPollCycle` (`:798`) and from each async reset's completion in `addAsyncResetChannels` (`:717`). |
| `:786` | `= false` | `checkChannelOperationsCompletion`, when no reset came back with a state | the same; only reachable synchronously from `finishPollCycle`, since a reset's completion always stores a result first |
| `:803` | `= false` | `finishPollCycle`, with no pending channel-reset context | `handleResult`'s `.applied(_, isSlice: false)` (`:1023`) and `.authKeyDuplicated` (`:1030`) |

Each `false` site does the same three steps, in order:
1. queue the cycle's events if any;
2. `currentIsUpdatingValue = false`;
3. `significantStateUpdateCompletedPipe.putNext(Void())`.

### After E1 and E2 (the tree D2 runs on)

- E1 turns the three `significantStateUpdateCompletedPipe.putNext(Void())` into
  `eventHub.notifySignificantStateUpdateCompleted()`.
- E2 moves `checkChannelOperationsCompletion` and the context into `ChannelResetCoordinator`. The coordinator cannot
  write the Impl's isUpdating, so its two cycle ends call `cycleEnded(events, startsFirstOperation)`, and the Impl
  forwards that to a new `channelResetsEnded(events:startsFirstOperation:)`. That leaves two `false` writers:
  - `channelResetsEnded`: `if let events, !events.isEmpty { insertProcessEvents }`, `currentIsUpdatingValue = false`,
    `eventHub.notifySignificantStateUpdateCompleted()`, then `startFirstOperation()` when asked;
  - `finishPollCycle`'s branch for "the coordinator has no context":
    `if !self.channelResetCoordinator.endDifferenceChain(events: events) { …the same three steps… }`.
- The coordinator calls `cycleEnded` only after `self.currentChannelOperationsContext = nil`, in both of its ends
  (`ChannelResetCoordinator.swift`, the replay callback and the no-reset-state branch of
  `checkChannelOperationsCompletion`). `endDifferenceChain(events:)` returns false, and does nothing else, when
  there is no context.

**Spec vs today.** The spec (2026-10-14) predates `finishPollCycle`, which the stage-7 fixes introduced. Its "three
sites" were the poll's completion and the two in `checkChannelOperationsCompletion`. The completion now calls
`finishPollCycle`, but the end itself still exists in two copies after E2, so D2 is still a real refactor, and a pure
one. The `= true` write is the cycle's start, not an end. The spec's sentence covers only the ends, and D2 leaves
it alone.

## Design

`channelResetsEnded` ends the cycle by calling `finishPollCycle`. The coordinator has already dropped its context, so
`finishPollCycle` takes its no-context branch: queue the events if any, isUpdating false,
significantStateUpdateCompleted. That branch is unchanged and becomes the only `currentIsUpdatingValue = false`.

```swift
private func channelResetsEnded(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {
    self.finishPollCycle(events: events ?? AccountFinalStateEvents())
    if startsFirstOperation {
        self.startFirstOperation()
    }
}
```

Docs:
- `channelResetsEnded`'s doc says the events end the cycle through `finishPollCycle`.
- `finishPollCycle`'s doc says it is the only place isUpdating goes false, and how a context's cycle ends there
  after all.
- `currentIsUpdatingValue` gains a two-line doc naming its writers.

**Why the effects are identical:**
- **Old `channelResetsEnded`:**
  1. `if let events = events, !events.isEmpty { insertProcessEvents(events) }`;
  2. `currentIsUpdatingValue = false`;
  3. `eventHub.notifySignificantStateUpdateCompleted()`;
  4. `if startsFirstOperation { startFirstOperation() }`.
- **New `channelResetsEnded`:** `finishPollCycle(events: e)` with `e = events ?? AccountFinalStateEvents()`.
  1. `finishPollCycle` evaluates `self.channelResetCoordinator.endDifferenceChain(events: e)`. The coordinator
     already exists: `cycleEnded` is called only by it. Its context is nil, because it set
     `currentChannelOperationsContext = nil` right before calling `cycleEnded`, and only a synchronous call through
     the Impl's `[weak self]` closure runs in between. So `endDifferenceChain` returns false with no side effect.
  2. The no-context branch runs `if !e.isEmpty { insertProcessEvents(e) }`. For `events == nil`, `e` is
     `AccountFinalStateEvents()`, whose `isEmpty` is true (seam 7's explicit `init()`), so nothing is inserted, as in
     old step 1. For non-nil events it inserts exactly when the old code did.
  3. Then `currentIsUpdatingValue = false` and `notifySignificantStateUpdateCompleted()`, as in old steps 2 and 3.
  4. `if startsFirstOperation { startFirstOperation() }` is unchanged.
- **Re-entry.**
  - The coordinator's no-reset-state end is reached synchronously from `finishPollCycle`. The call chain is
    `finishPollCycle` → `endDifferenceChain` (context present) → `checkChannelOperationsCompletion` → context = nil
    → `cycleEnded(events, false)` → `channelResetsEnded` → the inner `finishPollCycle` (no context: the three steps)
    → return.
  - The coordinator then returns true, and the outer `finishPollCycle` skips its branch (`!true`). The effects and
    their order are the same as E2's inline steps.
  - The recursion is one level deep. Exclusivity holds:
    - `channelResetCoordinator` is a `lazy var` of type `ChannelResetCoordinator`, a `final class`
      (`final class ChannelResetCoordinator {`, E2).
    - The outer `finishPollCycle` read the property, which returned the stored reference and ended that access,
      and is now inside `endDifferenceChain` on that instance.
    - The inner read in the nested `finishPollCycle` returns the same reference again, so no access to the Impl's
      storage overlaps.
- **The replay end** (`cycleEnded(mergedEvents or nil, true)`, from the reset replay's `start(next:)` after
  `deliverOn(self.queue)`): `channelResetsEnded` → `finishPollCycle` (no context) → the three steps →
  `startFirstOperation()`. The same as before.
- **Hops.** None added or removed: `finishPollCycle` is a direct call, on the queue, as `channelResetsEnded` already
  is. No `queue.async` is converted.
- **Unreachable arm.** The `nil` events case (the reset replay returned nothing) looks unreachable today.
  `.unverifiedChannelReset` skips `verifyTransaction`, and that is the only function-scope `return nil` of
  `replayFinalState` found by reading (`StateReplay.swift:337-343`; the other `return nil`s checked are inside
  closures). The arm is preserved either way.
- **Unchanged known gaps.**
  - Q9's AUTH_KEY_DUPLICATED half: with a pending context, `finishPollCycle` hands the events to the coordinator,
    whose resets retry on a dead key, so isUpdating stays true. Same as before.
  - The Q9 window: a cycle that starts while a reset replay is in flight joins the same context, and the replay
    end still clears it and ends the cycle. Pinned by `EventDeliveryOrderTests`, whose test checks that isUpdating
    stays `[true]` while the reset is pending and becomes `[true, false]` once.

## Edits

`tasks-D.json`, entry `D2` (`prod` only, all in `AccountStateManager.swift`):
1. Insert a doc comment above `private var currentIsUpdatingValue = true {`. The anchor is that line, which is the
   same in `c8f03248d4` and after E2.
2. `channelResetsEnded`: the last four lines of its doc and the first lines of its body, through
   `if startsFirstOperation {` (E2's text), become the new doc lines and `self.finishPollCycle(events: events ?? AccountFinalStateEvents())`.
3. `finishPollCycle`'s doc. Its two lines are the same in `c8f03248d4` and after E2.

Run: `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . D2 --check`, then `--prod`.

## Tests

None new. The harness pins every end the change touches through `isUpdating.values` and
`significantUpdates.values.count`:
- The plain end (`finishPollCycle` without a context): `DifferenceCharacterizationTests` flows 1a-1c, 2, 3, Q2 and
  Q11 (`[true, false]`, one significant update).
- The replay end (`channelResetsEnded(…, true)`):
  - `ChannelSyncCharacterizationTests`: `testUpdateForChannelWithoutStateInDifferenceResetsChannel`,
    `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and `testChannelResetStoresFetchedReplyTarget`;
  - `EventDeliveryOrderTests`, the Q9-window test: `[true]` while the reset is pending, then `[true, false]` and one
    significant update.
- The no-reset-state end (`channelResetsEnded(…, false)`) has no harness test.
  - Reaching it needs an async reset requested for channels none of which has a peer: `finalStateWithChannelRecovery`
    then calls `asyncResetChannels([])`. The difference that produces this is refused first by the replay's
    missing-peer check.
  - E2's `ChannelResetCoordinatorTests.testAContextWithoutResetsEndsTheCycleWhenTheChainEnds` covers the
    coordinator's side: `cycleEnded(events, false)` inside `endDifferenceChain`, with the context gone afterwards.
    The Impl side is a one-line change, checked by reading.

## Expected count

Unchanged by D2: the count after D1. With the drafts as composed that is **524**: D1's +2, plus Q1's and E's counts
as their drafts give them (+12, +2, +2; theirs to confirm), plus whatever the stage-3 fix round adds.

## Equivalence checks

Counts (`git grep -cP '<pattern>' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`), each checked
on the tree before D2 (`c8f03248d4` + Q1 + E1 + E2 + D1) and after it:

| pattern | before | after |
| --- | --- | --- |
| `currentIsUpdatingValue = false` | 2 | 1 (`finishPollCycle`) |
| `currentIsUpdatingValue = (true\|false)` | 4 | 3 (declaration, poll start, `finishPollCycle`) |
| `notifySignificantStateUpdateCompleted\(\)` | 2 | 1 (`finishPollCycle`) |
| `insertProcessEvents\(` | 6 | 5 (`channelResetsEnded`'s goes) |
| `finishPollCycle\(events:` | 3 | 4 (`channelResetsEnded` calls it) |
| `channelResetsEnded\(` | 2 | 2 |
| `^\s*\|> deliverOn\(` | 7 | 7 |
| `queue\.async \{` | 11 | 11 |

Over all of `Sources`:
`git grep -nP 'currentIsUpdatingValue = (true|false)|notifySignificantStateUpdateCompleted\(\)' -- submodules/TelegramCore/Sources`
lists, after D2:
- the declaration;
- `finishPollCycle`'s two lines;
- the poll start;
- `func notifySignificantStateUpdateCompleted()` in `AccountStateEventHub.swift`.

Before D2 it also lists `channelResetsEnded`'s two lines.

Read line by line:
1. `channelResetsEnded`'s signature and its `if startsFirstOperation { self.startFirstOperation() }` are unchanged.
2. `finishPollCycle`'s body is byte-identical (`git diff` shows only its doc lines).
3. In `ChannelResetCoordinator.swift` (untouched by D2), both `cycleEnded(` calls come after
   `currentChannelOperationsContext = nil`, and `endDifferenceChain` returns false without a context.
4. The pollDifference start (`self.currentIsUpdatingValue = true`) is untouched.

Verified on a scratch copy of `c8f03248d4` + Q1 + E1 + E2 + D1 (the drafts' own scripts and JSON, in order):
- `apply_task.py D2 --check/--prod` succeeded, and refuses a second run;
- `swiftc -parse` passes;
- TelegramCore's `Sources` typecheck with the target's flags (`-warnings-as-errors`) and pass `-emit-sil -wmo`;
- `Tests` typecheck against the emitted module, with only the three pre-existing warnings;
- `AccountStateManager.swift`'s 74 `public`/`open` lines are unchanged.

Not built or run.

## Commit message

```
TelegramCore: finishPollCycle is the only place isUpdating goes false

A getDifference cycle ended in two copies of the same three steps (queue
the events, isUpdating false, significantStateUpdateCompleted): in
finishPollCycle when no channel reset is pending, and in channelResetsEnded
when the pending resets of ChannelResetCoordinator are done. The coordinator
drops its context before it calls back, so channelResetsEnded now ends the
cycle through finishPollCycle, whose no-context branch is the one place
isUpdating goes false (spec 3.6).

Behaviour-preserving: the same events (none after a refused reset replay,
which .unverifiedChannelReset makes unreachable), the same order of
effects, no hop added; the poll start's isUpdating = true is untouched.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Assumed earlier edits (E1, E2; Q1 and D1 touch none of D2's lines)

D2's second replacement anchors on E2's `channelResetsEnded`, as `move_E2.py` emits it (`IMPL_RESETS_ENDED`):

```swift
        /// The end of a poll cycle whose difference chain ended into pending channel resets
        /// (`ChannelResetCoordinator.cycleEnded`), after the coordinator dropped its context: `events` (the cycle's,
        /// with the resets' replay merged in; nil when the replay returned nothing) are queued, isUpdating clears and
        /// significantStateUpdateCompleted fires. After an asynchronous replay nothing else starts the queue, which
        /// may be idle (Q12), so `startFirstOperation` is true; a context with nothing to replay ends inside
        /// `finishPollCycle`, whose caller starts the queue.
        private func channelResetsEnded(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {
            if let events = events, !events.isEmpty {
                self.insertProcessEvents(events)
            }
            self.currentIsUpdatingValue = false
            self.eventHub.notifySignificantStateUpdateCompleted()
            if startsFirstOperation {
                self.startFirstOperation()
            }
        }
```

The replacement's `old` is that function from its doc's third line through `if startsFirstOperation {`. D2 also
relies on two properties of E2's coordinator:
- it calls `cycleEnded` only after clearing its context;
- `endDifferenceChain(events:)` returns false, with no side effect, when there is no context.

E1's `eventHub.notifySignificantStateUpdateCompleted()` spelling appears only in the deleted lines.

If E2 changes, D2 is defined by content: wherever the Impl ends a cycle for the coordinator, once the coordinator's
context is gone, it calls `finishPollCycle(events:)` with the events it used to insert, or
`AccountFinalStateEvents()` for none, and keeps its own `startFirstOperation()` step. Afterwards the `Sources`-wide
grep above must list only `finishPollCycle`'s writer.

Without E2, on `c8f03248d4` itself, the same rule applies to the two ends inside `checkChannelOperationsCompletion`:
`:767-776` and `:781-787`, each after `currentChannelOperationsContext = nil`. That variant was also drafted and
checked (it typechecks).
