# Task I1: the interpreter's locals become `struct UpdateInterpreter`

## Goal

Spec section 2: "`UpdateInterpreter`: a struct holding what are locals of `finalStateWithUpdatesAndServerTime` today
(the mutable state, channel recovery requests, the hole set, `updatesDate`, server time). `apply(_:)` dispatches …".
This task does the first half: the locals become stored properties, the prologue becomes `init`, and the update
switch becomes `mutating func apply(_ update: Api.Update)` **unchanged, line for line, at the same indentation**.
Task I2 then moves each case body into a method in a family file. Splitting the two keeps this commit's glue (the
`init`, the interpreter loop, the two bindings) reviewable apart from the 1,100-line move.

Done by `move_I1.py`, a deterministic, self-checking script. The JSON entry `I1` carries no glue.

## Today

HEAD (9911eafe4a; b7defca0b7 touches only a test), `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`:

- `:148` `private func finalStateWithUpdatesAndServerTime(accountPeerId:postbox:network:state:updates:shouldPoll:missingUpdates:shouldResetChannels:updatesDate:serverTime:asyncResetChannels:)`
- `:149-182` the prologue: `var updatedState = state` (`:149`), `channelsToPoll` and the local `requestChannelPoll`
  (`:151-165`), the explicit-poll loop (`:167-173`), `let currentTime` (`:175`), `missingUpdatesFromChannels` (`:177`),
  `enum TypingDraftText` (`:179-182`);
- `:184` `for update in sortedUpdates(updates) {`, whose only statement is `:185-1298` `switch update {` (114 cases and
  `default: break`); `:1299` closes the loop;
- `:1301-1374` the channel recovery tail.

The tree this task runs on is the one after areas S (S2 and S3), O and R. When this plan was drafted, S1-S3, O1-O3
and R1-R5 were applied to a copy of TelegramCore from their JSON and scripts, then I1-I3; every step succeeded, the
scripts gave identical output on two copies, and every changed file passes `xcrun swiftc -parse`. On that tree the
function is:

```swift
private func finalStateWithUpdatesAndServerTime(...) -> Signal<AccountFinalState, NoError> {   // :148
    var updatedState = state                                                                 // :149
    
    var channelRecovery = ChannelRecoveryRequests()                                          // :151 (S2)
    
    if !updatedState.initialState.channelsToPollExplicitely.isEmpty {
        for peerId in updatedState.initialState.channelsToPollExplicitely {
            channelRecovery.requestPoll(peerId, ptsHint: nil)
        }
    }
    
    let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)  // :159
    
    enum TypingDraftText {                                                                   // :161
        case plain(Api.TextWithEntities)
        case rich(Api.RichMessage)
    }
    
    for update in sortedUpdates(updates) {                                                   // :166
        switch update {                                                                      // :167-1275
            ... (S2's channelRecovery.requestPoll / markGap / noteUnknownChannelState / isPollRequested in 7 cases)
        }
    }
    
    return finalStateWithChannelRecovery(accountPeerId: accountPeerId, postbox: postbox, network: network, state: updatedState, channelRecovery: channelRecovery, shouldPoll: shouldPoll, missingUpdates: missingUpdates, shouldResetChannels: shouldResetChannels, asyncResetChannels: asyncResetChannels)   // :1278 (S3)
}
```

**S edits this task assumes** (S2 and S3 as written in `tasks-S.json` / `move_S3.py`; the script finds everything by
structure and stops, writing nothing, if any assumption fails):
1. The prologue declares exactly `var updatedState = state`, one `var <name> = ChannelRecoveryRequests(...)`
   (named `channelRecovery` by S2; any name, an annotated `var <name>: ChannelRecoveryRequests = …`, or a `let` for
   a reference type are accepted), `let currentTime = …` and `enum TypingDraftText {…}`. `channelsToPoll`,
   `missingUpdatesFromChannels` and the local `requestChannelPoll` are gone (S2). Other prologue statements (the
   explicit-poll loop) move as they are.
2. The loop is still `for update in sortedUpdates(updates) {` holding only `switch update {`.
3. The tail (S3's one `return`) reads `updatedState` and the recovery local and writes neither.
4. `ChannelRecoveryRequests` is internal (S2 declares it in `SyncChannelRecovery.swift`).

The case bodies are moved as opaque text: S2's edits inside them (and S1's, if any) are carried whatever they are.
On plain HEAD the script stops at `:151` ("unexpected declaration in the prologue … `var channelsToPoll`").

## Design

```swift
private func finalStateWithUpdatesAndServerTime(<signature unchanged>) -> Signal<AccountFinalState, NoError> {
    var interpreter = UpdateInterpreter(accountPeerId: accountPeerId, state: state, updatesDate: updatesDate, serverTime: serverTime)
    for update in sortedUpdates(updates) {
        interpreter.apply(update)
    }
    let updatedState = interpreter.updatedState
    let channelRecovery = interpreter.channelRecovery
    
    return finalStateWithChannelRecovery(... unchanged ...)
}

/// One batch of updates (a pushed batch, or the other updates of a difference) interpreted into
/// `updatedState` and `channelRecovery`, one update at a time, in `sortedUpdates` order. Its stored
/// properties were the locals of `finalStateWithUpdatesAndServerTime`, which builds one, applies every
/// update and hands the two results on. Synchronous: no signal, no queue.
struct UpdateInterpreter {
    let accountPeerId: PeerId
    /// The state the batch started from. `updateChannelTooLong` decides whether to skip by this
    /// state's channel pts, not by `updatedState`'s, which earlier updates of the batch may have advanced.
    let state: AccountMutableState
    /// The date of the pushed batch's first dated group; nil when no group has one, and for a difference.
    let updatesDate: Int32?
    let serverTime: Int32
    /// Taken once, before the first update.
    let currentTime: Int32
    var updatedState: AccountMutableState
    var channelRecovery: ChannelRecoveryRequests

    enum TypingDraftText {            // verbatim from the prologue
        case plain(Api.TextWithEntities)
        case rich(Api.RichMessage)
    }

    init(accountPeerId: PeerId, state: AccountMutableState, updatesDate: Int32?, serverTime: Int32) {
        self.accountPeerId = accountPeerId
        self.state = state
        self.updatesDate = updatesDate
        self.serverTime = serverTime

        self.updatedState = state
    
        self.channelRecovery = ChannelRecoveryRequests()
    
        if !updatedState.initialState.channelsToPollExplicitely.isEmpty {
            for peerId in updatedState.initialState.channelsToPollExplicitely {
                channelRecovery.requestPoll(peerId, ptsHint: nil)
            }
        }
    
        self.currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
    }

    /// Interprets one update. This is the switch that was the update loop of
    /// `finalStateWithUpdatesAndServerTime`, case for case; `default` ignores the updates not handled here.
    mutating func apply(_ update: Api.Update) {
        switch update {
            <the 114 cases and default, byte-identical, same indentation>
        }
    }
}
```

The struct goes after the function, at the end of the file. What the struct holds, against the spec's list: "the
mutable state" is `updatedState`; "channel recovery requests" and "the hole set" are both `channelRecovery` (S2 folded
`missingUpdatesFromChannels` into `ChannelRecoveryRequests.markGap`); `updatesDate` and `serverTime` as named; plus the
three other things the case bodies read: `accountPeerId`, `currentTime` and `state` (see below).

**How each local maps.** Function parameters the switch reads (`accountPeerId`, `state`, `updatesDate`, `serverTime`)
become `let` members initialised from the `init` parameters of the same names. Prologue locals become members and
their declarations become member initialisations, in place, in the same order: `var updatedState = state` →
`self.updatedState = state`; `var channelRecovery = ChannelRecoveryRequests()` → `self.channelRecovery =
ChannelRecoveryRequests()`; `let currentTime = X` → `self.currentTime = X`. Every other prologue line (the explicit-poll
loop, blank lines) moves into `init` unchanged except for four more spaces of indentation; `enum TypingDraftText`
becomes a nested type, verbatim. Inside `init` and `apply`, `updatedState`, `channelRecovery`, `currentTime`, `state`,
… are the members through implicit `self`, so no moved line changes.

**Why behaviour is identical.**
- *Same calls, same order, same thread.* `init` runs the prologue's statements in the prologue's order at the same
  point (the start of `finalStateWithUpdatesAndServerTime`, inside the same `currentGlobalTime |> take(1) |>
  mapToSignal` invocation); `apply` runs the same switch for each update of the same `sortedUpdates(updates)` loop;
  the tail runs after the loop as before. The struct is a local value: no signal, no queue, no `Queue.async`/
  `deliverOn` is added or removed anywhere.
- *`state` is the batch's starting state.* `.updateChannelTooLong` reads `state.channelStates[peerId]` (`:190` at
  HEAD): the function's parameter, not `updatedState`. The member `state` holds that parameter, so the read is
  unchanged. Reading `updatedState` instead would differ whenever a pts update of the same channel precedes the
  `updateChannelTooLong` in the batch (`sortedUpdates` puts pts-less updates after a channel's pts updates). Kept as
  is; see "open issues" in the summary.
- *`currentTime` is sampled once*, in `init`, at the point the prologue sampled it, before the first update; it is
  a stored `let`, never a computed property.
- *Values, not boxes.* `updatedState` and `channelRecovery` are structs. The tail used to read the function's `var`s
  after the loop (and S3's call copies them into parameters); now it reads `let` copies of the interpreter's final
  members, made after the last `apply`. Nothing writes either after the loop, so the values are the same.
  `ChannelRecoveryRequests` keeps its `[PeerId: Int32?]` and `Set<PeerId>`: the same insertions in the same order on
  the same (copied-on-write) storage, so `channelIds`' iteration order, which orders the branch merge in
  `finalStateWithChannelRecovery`, is unchanged.
- *Copy cost.* `var interpreter`'s `updatedState` shares storage with the caller's `state` exactly as the old
  `var updatedState = state` did; the first mutation copies once, as before.
- *Swift semantics checked by the script, invisible to `swiftc -parse`:* no closure in the switch or the prologue
  reads a stored property (`apply` is `mutating`; `updatePeer`/`updateCachedPeerData` take `@escaping` closures, and
  an escaping closure capturing `self` there is a SIL error); no `continue` in the switch targeted the update loop
  (it would no longer compile); no labelled `break`/`continue` exists. A scratch type-check confirmed the `init`
  pattern (initialising some stored properties, then mutating `self.channelRecovery` through implicit `self` before
  `self.currentTime` is set) compiles under `-warnings-as-errors`.
- *`-warnings-as-errors`.* `var interpreter` is mutated; both `let` bindings are read by the tail (the script emits a
  binding only for a name the tail reads, and `var` only if the tail writes it); no new unused value.

## Edits

1. Run the move (it refuses to run before S2/S3, and refuses a second run):
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I1.py . --dry-run
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_I1.py .
   ```
   It prints the switch's label count (115 with `default`), the members it found, the tail bindings, the multiset
   accounting and the `init` body it generated, then `wrote …/UpdateInterpreter.swift`.

   What it checks before writing anything: the structure above (one function, one loop, the switch as the loop's
   only statement, at 8 spaces); the prologue declares exactly the assumed locals; the switch and the prologue read no
   parameter other than `accountPeerId`, `state`, `updatesDate`, `serverTime` (`postbox`, `network`, `updates`,
   `shouldPoll`, `missingUpdates`, `shouldResetChannels`, `asyncResetChannels` stay the function's); the closure,
   `continue` and label checks above; the tail reads no prologue local but the two it gets bound; the multiset of
   non-blank lines (compared stripped) is identical before and after once the generated lines and the three
   rewritten declarations are accounted for; the switch, the enum and the tail each occur verbatim and contiguously
   exactly once in the output; the new `apply`'s switch has the same labels in the same order (found at the same
   brace depth, 3); the output's braces balance.
2. JSON glue: none (`tasks-I.json` entry `I1` is empty; `apply_task.py . I1 --prod` writes nothing).
3. Review it as a move:
   ```sh
   git diff --stat
   git diff --color-moved=dimmed-zebra -- submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift
   ```
   The switch shows as unchanged context; the diff is the prologue → `init`, the loop body → `interpreter.apply`, the
   two bindings, and the struct's head.

## Tests

None added. The harness is the equivalence check: every push, difference and channel test runs a batch through
`apply`. The ones closest to the moved glue: `ChannelPollSiteTests` (every poll site, the explicit-poll dedup that
`init` now runs), `ChannelSyncCharacterizationTests` (channel gaps, unknown-state polls, the difference path's
resets), `PushCharacterizationTests` / `PushOrderingPinTests` (typing via `updatesDate`/`serverTime`, own-presence
events), `DifferenceCharacterizationTests`.

```sh
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0. TelegramCoreTests stays at the count after area R's last task: 506 if no other round lands (493 at 9911eafe4a,
+5 S1, +4 S2, +1 O3, +2 R2, +1 R5), 0 failures.

## Equivalence checks

1. `apply`'s switch is byte-identical to the old loop's switch (the script checks; in the diff it is context).
2. `init`'s body is the prologue minus `enum TypingDraftText`, in the same order, with exactly three lines changed
   (`var updatedState`, `var channelRecovery`, `let currentTime` → `self.… =`), the rest re-indented by 4 spaces.
3. Each member's type is its local's: `AccountMutableState`, `ChannelRecoveryRequests`, `Int32`; and each parameter
   member's type is the function parameter's (`PeerId`, `AccountMutableState`, `Int32?`, `Int32`).
4. `state` (member) is the function's `state` parameter, never `updatedState`:
   `grep -nE '(^|[^A-Za-z])state\.' …/UpdateInterpreter.swift` shows, in the switch, only the one
   `updateChannelTooLong` read (`state.channelStates[peerId]`).
5. No `Queue`, `deliverOn`, `Signal` or closure is added; `interpreter` is a local `var` used synchronously.
6. The tail is byte-identical and still the function's last statement; it reads the two `let`s, bound after the
   loop.
7. The function's signature, its callers (`finalStateWithUpdates`) and `sortedUpdates` are untouched.
8. `UpdateInterpreter` and its members are internal; nothing public changes (`AccountStateManager`'s API untouched).
9. Autoclosures the brace-based closure check cannot see are non-escaping: `Logger.log(_ tag: String, _ what:
   @autoclosure () -> String)` (`Utils/Log.swift:284`; every `@autoclosure` in TelegramCore and Postbox is
   non-escaping, as are `??`'s and `&&`'s), so the log lines that read `updatedState` inside the `mutating` `apply`
   are legal.

## Commit message

```
TelegramCore: UpdateInterpreter holds the update switch's locals

finalStateWithUpdatesAndServerTime's locals become the stored
properties of a struct, as the stage-3 spec planned: the state the
batch started from, the state being built, the channel recovery
requests, updatesDate, serverTime, currentTime and the account peer
id. Its init runs what the prologue ran, in the same order (three
declarations become member initialisations), and apply(_:) holds the
update switch unchanged, line for line. The function builds one
interpreter, applies every update in sortedUpdates order and hands
updatedState and channelRecovery to finalStateWithChannelRecovery as
before. Done by move_I1.py, which checks the moved lines, the labels
and that no closure in the switch captures the struct.

No behaviour change: same calls in the same order on the same queue;
updateChannelTooLong still reads the batch's starting state.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
