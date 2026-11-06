# Task S3: extract the channel recovery tail into `Sync/SyncChannelRecovery.swift`

## Goal

The spec's file table gives `SyncChannelRecovery.swift` "after the switch: poll vs reset vs async reset, resolve
chain", to be extracted in stage 3 from the tail of `finalStateWithUpdatesAndServerTime`. Move that tail, verbatim,
into a top-level function `finalStateWithChannelRecovery(...)` beside `ChannelRecoveryRequests` (S2), and end the
interpreter with one call to it. A pure move by script; no behaviour change.

## Today (HEAD 9911eafe4a; after S2 the same lines are `UpdateInterpreter.swift:1278-1347`)

`State/Sync/UpdateInterpreter.swift:148` `private func finalStateWithUpdatesAndServerTime(...)`; its update loop ends
at `:1299`, and `:1301-1374` is the tail (`:1375` closes the function):

- `:1301` `var pollChannelSignals: [Signal<(AccountMutableState, Bool, Int32?), NoError>] = []`;
- `:1302-1342` nothing to recover / reset (async through `asyncResetChannels`, or `resetChannels` inline) / poll each
  channel on `updatedState.branch()` (`pollChannel`);
- `:1344-1374` `combineLatest(pollChannelSignals)`, the merge (a reset's single state, or every branch merged and
  `hadError` collected), then `resolveForumThreads` → `resolveAssociatedMessages` → `resolveAssociatedStories` →
  `resolveMissingPeerChatInfos` → `AccountFinalState(state:shouldPoll:incomplete:discard:)`.

The tail reads `accountPeerId`, `postbox`, `network`, `updatedState`, `channelRecovery` (after S2), `shouldPoll`,
`missingUpdates`, `shouldResetChannels`, `asyncResetChannels`, and nothing else of the function's scope (`updates`,
`updatesDate`, `serverTime`, `currentTime`, `TypingDraftText` are case-body only). Its callees are already internal
(`resetChannels`, `pollChannel` in ChannelPolling.swift; the `resolve*` functions in SyncResolve.swift), so nothing is
promoted.

## Design

```swift
// Sync/SyncChannelRecovery.swift, after ChannelRecoveryRequests
func finalStateWithChannelRecovery(accountPeerId: PeerId, postbox: Postbox, network: Network, state updatedState: AccountMutableState, channelRecovery: ChannelRecoveryRequests, shouldPoll: Bool, missingUpdates: Bool, shouldResetChannels: Bool, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?) -> Signal<AccountFinalState, NoError> {
    <the 70 tail lines, unchanged, same indentation>
}

// UpdateInterpreter.swift, the tail's place
    return finalStateWithChannelRecovery(accountPeerId: accountPeerId, postbox: postbox, network: network, state: updatedState, channelRecovery: channelRecovery, shouldPoll: shouldPoll, missingUpdates: missingUpdates, shouldResetChannels: shouldResetChannels, asyncResetChannels: asyncResetChannels)
```

The parameters carry the tail's own names (`state updatedState:`), and the tail sits at the same indentation in both
functions (the body level), so not one moved line changes. The external label `state` binds nothing inside, so a
tail line that still read the old function's `state` parameter would not compile rather than rebind (the script also
checks every `state` in the tail is a label or a local binding).

**Why behaviour is identical**

- *Same call point, no hop.* The function is called where the tail began, synchronously, inside the same
  `currentGlobalTime |> take(1) |> mapToSignal` invocation, after the switch. `asyncResetChannels(...)` is still
  invoked during that call, before the signal is returned; nothing is dispatched.
- *Captures.* Today the escaping `mapToSignal` closure captures the `var updatedState` by reference (a box); now it
  captures the `updatedState` parameter, a copy of the same struct value (`AccountMutableState` is a struct). Nothing
  writes `updatedState` after the switch (the tail only reads it and calls the non-mutating `branch()`), so the box
  and the copy hold the same value whenever the closure runs. `channelRecovery` is read only by the inline `map` of
  the async reset, before the call returns.
- *Same signal.* The returned `Signal` is built by the same expressions in the same order; `combineLatest` gets the
  same array (built from `channelRecovery.channelIds` exactly as before S3).
- *No name changes meaning.* The script refuses the move if the tail mentions a name of the old scope the new
  function does not receive (`updates`, `updatesDate`, `serverTime`, `currentTime`, `TypingDraftText`,
  `sortedUpdates`, and the pre-S2 names), so no identifier can silently bind to a global of the same name.
- `-warnings-as-errors`: every parameter is used (the script checks each appears in the tail), and the interpreter's
  `channelRecovery`, `shouldPoll`, `missingUpdates`, `shouldResetChannels`, `asyncResetChannels` stay used by the call.

**Spec note.** The spec's line range (2077-2151 at 171825ce49) is `:1301-1374` at HEAD; the tail has since gained
G1's dedup and S2's `channelRecovery`, and its `AccountFinalState` init no longer has the `missingUpdatesFromChannels`
argument the spec's seam 4 mentions. The spec does not name the function; `finalStateWithChannelRecovery` follows the
`finalStateWith*` family.

## Edits

1. Run the move script (it refuses to run before S2):
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_S3.py . --dry-run
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_S3.py .     # prints OK
   ```
   `move_S3.py` cuts `UpdateInterpreter.swift` from the anchor `    var pollChannelSignals: ...` to the line before the
   function's closing `}` (checking the function body has no column-0 line and that the block ends with the resolve
   chain's `    }`), appends to `SyncChannelRecovery.swift` a blank line, a six-line doc comment, the signature, the
   block and `}`, and puts the one `return` line in its place. It verifies before writing: the line multiset of both
   files plus the added lines (doc, signature, `}`, call) equals the multiset after; the block occurs exactly once,
   contiguously, in the target; the anchor is gone from the source; the new name is declared nowhere in TelegramCore;
   the name checks above. On any failure it writes nothing.
2. Apply the glue (`tasks-S.json` entry `S3`, `"moveScript": "move_S3.py"`): one replacement in
   `SyncChannelRecovery.swift`, `ChannelRecoveryRequests`'s doc now names `finalStateWithChannelRecovery (below)` as
   the code that recovers the channels.
   ```sh
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S3 --check
   python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . S3 --prod
   ```
3. Review the move as a move:
   ```sh
   git diff -M --color-moved=dimmed-zebra --stat
   git diff --color-moved=dimmed-zebra -- submodules/TelegramCore/Sources/State/Sync/
   ```
   Every moved line shows as moved; the only new lines are the doc comment, the signature, the closing brace, the call
   and the glue's doc edit.

## Tests

None added: the move has no logic of its own. The channel suite drives every branch of the moved code
(ChannelSyncCharacterizationTests unless named):
- push-path polls and their merge: `testChannelPtsGapPollsChannelDifference`,
  `testUpdateForChannelWithoutStatePollsChannelDifference`, `testDeleteForChannelWithoutStatePollsChannelDifference`,
  ChannelPollSiteTests (every poll site and the dedup);
- the difference path's asynchronous reset with its pts hint: `testChannelTooLongInDifferenceResetsChannelAfterTheDifference`,
  `testUpdateForChannelWithoutStateInDifferenceResetsChannel`, `testPinnedForumTopicsForBotUserInDifferenceDoesNotResetIt`;
- the inline reset (`ios_disable_parallel_channel_reset_v2`): `testSynchronousChannelResetRequestsReplyTargetOnce`;
- the resolve chain runs at the end of every interpreted batch, so every push and difference test in the harness
  passes through the moved code; the reply-target tests (`testChannelResetStoresFetchedReplyTarget`,
  `testSynchronousChannelResetRequestsReplyTargetOnce`) check what it resolves after a reset.

```sh
git grep -nw -e channelsToPoll -e missingUpdatesFromChannels -e requestChannelPoll -- submodules/TelegramCore/Sources   # still no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0 tests. TelegramCoreTests stays 502 (493 at 9911eafe4a, +5 S1, +4 S2).

## Equivalence checks

1. The moved block is byte-identical to `UpdateInterpreter.swift:1278-1347` after S2 (`--color-moved` shows no
   changed line inside it).
2. The signature's parameter names match the tail's identifiers, `state updatedState:` included, and the call passes
   the interpreter's own values (`state: updatedState`, not the `state` parameter).
3. Nothing between the end of the switch and the call: the blank line above the anchor stays, then `return ...`.
4. The new function is internal (no `private`): the call crosses files.
5. No other file referenced the tail's locals; `finalStateWithUpdatesAndServerTime` still ends with `}` right after
   the call.

## Commit message

```
TelegramCore: move the channel recovery tail to SyncChannelRecovery.swift

The code after finalStateWithUpdatesAndServerTime's update switch
(poll the channels a batch could not apply, or reset them inline or
asynchronously, merge the branches, then resolve forum threads,
associated messages and stories, and missing chat infos) moves
verbatim into finalStateWithChannelRecovery(...) beside
ChannelRecoveryRequests, as the spec's file layout planned. The
interpreter ends with one call to it. Done by move_S3.py, which checks
the moved lines are identical and that the tail uses no name of the
old scope it is not given.

No behaviour change: same call point, no queue hop; the escaping
closure now captures the state as a parameter instead of a var nothing
writes after the switch.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
