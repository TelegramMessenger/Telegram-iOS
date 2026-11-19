# N1: `AccountStateManager.Impl`, and what its runners will read, become internal

Area N, task 1 of 2. Runs after Q1, E, D and Q2 (last area in plan order). Done by `move_N1.py` (a
deterministic, self-checking script; it changes access modifiers only). The JSON entry in `tasks-N.json` carries no
edits, only `"moveScript": "move_N1.py"`. The script imports the shared reader `n_impl_switch.py` beside it (also used
by `move_N2.py`).

## Goal

N2 moves every case body of `startFirstOperation()`'s switch into a runner method in an `extension
AccountStateManager.Impl` in its own file (spec 3.2). An extension in another file sees neither a `private` class nor
its `private`/`fileprivate` members. N1 makes exactly that visible, and nothing more:

- `Impl` itself;
- every Impl member a case body reads;
- the types those declarations need in order to be internal.

No declaration becomes `public`.

## Today (c8f03248d4, `submodules/TelegramCore/Sources/State/AccountStateManager.swift`)

- `:173` `private final class Impl {`, nested in `public final class AccountStateManager` (`:130`).
- `:820-1397` `private func startFirstOperation()`. The switch is at `:829-1396`, with seven cases: `.pollDifference`
  `:830`, `.collectUpdateGroups` `:1052`, `.processUpdateGroups` `:1072`, `.custom` `:1131`, `.processEvents`
  `:1146`, `.pollCompletion` `:1331`, `.replayAsynchronouslyBuiltFinalState` `:1365`.
- Impl's members are mostly `private`, and the pipes the outer class reads are `fileprivate`. 33 member lines are
  spelled `public` (`public let postbox`, `public var isUpdating`, `public func reset()`, …). They are public in name
  only: a member of a private class is private in effect.
- File-scope private types the bodies' members name:
  - `:7` `private enum AccountStateManagerOperationContent`;
  - `:17` `private final class AccountStateManagerOperation`;
  - `:26` `private enum AccountStateManagerAddOperationPosition`;
  - `:31` `private typealias SignalKitTimer = SwiftSignalKit.Timer`, the type of `:226`
    `private var operationTimer: SignalKitTimer?`.
- Eight other TelegramCore files declare their own `private typealias SignalKitTimer = SwiftSignalKit.Timer`
  (`git grep -c "typealias SignalKitTimer" -- submodules/TelegramCore/Sources` lists nine files with this one):
  `MacOS/NotificationAutolockReportManager.swift`, `Network/MultipartFetch.swift`,
  `Network/MultiplexedRequestManager.swift`, `Network/MultipartUpload.swift`, and in `State/`
  `PeerInputActivityManager.swift`, `ManagedPeerTimestampAttributeOperations.swift`,
  `ManagedAutoremoveMessageOperations.swift`, `ManagedAccountPresence.swift`.

## Design

What `move_N1.py` computes, by structure (brace depth and declaration shapes, never line numbers), on whatever tree it
runs on:

1. **`Impl`:** `private final class Impl {` becomes `final class Impl {`. Nested in a public class with no modifier,
   it is internal.
2. **The members the runners read:** every Impl member a case body reads, in any of these forms:
   - `self.x`, `self?.x`, `strongSelf.x`, or `<alias>.x` for any name a body binds to `self` (`guard let self = self`);
   - a bare identifier. This is over-approximated: a local named like a member (`let queue = self.queue`) also
     counts. That can only widen a member the body names anyway, and never misses one read without `self.`.

   Names a body takes from its case pattern, and prologue bindings N2 passes as parameters, are not member reads. On
   the declaration line, a `private ` or `fileprivate ` modifier is removed. A member with no modifier is internal
   already. A member spelled `public` is left alone: inside an internal class it is internal in effect, and the stage
   gate's public-declaration diff compares lines.
3. **Everything Impl now exposes:** once Impl is internal, every Impl member without `private`/`fileprivate` becomes
   internal in effect, whether a runner reads it or not. So do the members of every type made internal here. The
   script scans each such declaration (a `func`/`init` signature across its lines; a property's line) together with:
   - the operation enum's payload types the runners take as parameters;
   - the prologue parameter types;
   - every type a body names.

   A **private type** found this way loses `private`/`fileprivate`, and the scan continues through its members. First
   the script checks that no other file under `Sources` declares the same name, since an internal type would collide
   with it.
4. **A private typealias** found the same way is spelled out in that declaration:
   `private var operationTimer: SignalKitTimer?` → `var operationTimer: SwiftSignalKit.Timer?`. The typealias itself
   cannot become internal: each of the eight other files' `private typealias SignalKitTimer` would then be an invalid
   redeclaration (measured on a toy: `error: invalid redeclaration of 'MyTimer'`). It cannot stay either, because an
   internal property spelled with a private typealias does not compile ("property must be declared fileprivate because
   its type uses a private type", measured the same way). N2 then moves the typealias declaration into the runner file
   whose body builds the timer.

**The result at c8f03248d4** (`move_N1.py --dry-run` prints this list with its reasons): 49 declaration lines change.
- `Impl` (`:173`).
- The three types, made internal transitively: `AccountStateManagerOperationContent` (`:7`, through
  `replaceOperations(with:)`'s parameter), `AccountStateManagerOperation` (`:17`, named by the processEvents body and
  the type of `operations`) and `AccountStateManagerAddOperationPosition` (`:26`, `addOperation`'s parameter).
- 45 members:
  - storage and helpers: `queue`, `callSessionManager`, `peerInputActivityManager`, `operations` (the accessor; the
    backing `operations_` stays private), `operationTimer` (also spelled out), `consecutiveResetCount`,
    `accountResetDisposable`, `differenceChainLog`, `removePossiblyDeliveredMessagesUniqueIds`, `getNextId()`,
    `currentIsUpdatingValue`, `replayer`;
  - the pipes and disposables: `notificationMessagesPipe`, `reactionNotificationsPipe`, `displayAlertsPipe`,
    `dismissBotWebViewsPipe`, `joinChatWebViewDecisionsPipe`, `externallyUpdatedPeerIdsPipe`,
    `authorizationListUpdatesPipe`, `threadReadStateUpdatesPipe`, `groupCallParticipantUpdatesPipe`,
    `groupCallMessageUpdatesPipe`, `deletedMessagesPipe`, `storyUpdatesPipe`, `walletTransferUpdatesPipe`,
    `walletTonConnectUpdatesPipe`, `walletStateUpdatesPipe`, `sentScheduledMessageIdsPipe`, `appliedQtsPromise`,
    `reportMessageDeliveryDisposable`, `updateEmojiGameInfoDisposable`;
  - the queue methods: `replaceOperations(with:)`, `addOperation(_:position:)`, `addAsyncResetChannels(peers:)`,
    `finishPollCycle(events:)`, `removeFinishedPoll()`, `startFirstOperation()`, `insertProcessEvents(_:)`,
    `postponePollCompletionOperation(messageIds:subscribers:)`;
  - the notifiers: `notifyUpdatedWebpages`, `notifyUpdatedStarsBalance`, `notifyUpdatedTonBalance`,
    `notifyUpdatedStarsRevenueStatus`, `notifyUpdatedStarGiftAuctionState`, `notifyUpdatedStarGiftAuctionMyState`.

  The diff's removed words are 44 × `private` and 5 × `fileprivate`, plus `SignalKitTimer?` → `SwiftSignalKit.Timer?`.
  Read by the runners and left as they are, since they are `public` or internal already: `postbox`, `network`,
  `accountPeerId`, `updateConfigRequested`, `isPremiumUpdated`.

**On the composed tree the list is shorter.** E moves the pipes into `AccountStateEventHub`, and Q1 moves the three
operation types to `Sync/StateOperationQueue.swift` as internal types. Measured on a partial composition of the drafts
present when this page was written, Q1 → move_E1 → N1: 20 lines (`Impl` plus 19 members: `operations` is now a
`StateOperationQueue`, `eventHub` is internal already, and the types need nothing). The page is about the rule, and the
script prints the list it applies.

**Behaviour.** Access control changes no codegen of the code that is there:
- same dispatch, same storage, same calls;
- the `public`/`open` lines are untouched (74 in the file, before and after);
- no member gains `@objc`, `dynamic`, or a modifier of any other kind.

Widening adds no overload and no new visibility from outside the module (Impl stays internal), and nothing outside
`AccountStateManager.swift` refers to `Impl` until N2. `-warnings-as-errors`: making a declaration internal raises no
warning. A module typecheck with the build's own flags, `-warnings-as-errors` included, passes after N1 (see
Verified).

**Earlier edits this task assumes (by structure, not text).**
- Impl is still `final class Impl {` directly inside `AccountStateManager`, with `private`, `fileprivate` or no
  modifier. The script refuses to run if Impl is no longer private, so it never runs twice.
- `startFirstOperation()` is still an Impl method holding one top-level `switch … {` with nothing after it. Q1's
  prologue (`guard let operation = self.operations.startHead() else { return }` in the latest Q1 draft, an earlier
  one bound `content`) is fine: the prologue is read, not assumed.
- The operation enum is declared somewhere under `Sources/State` (Q1 moves it to `Sync/StateOperationQueue.swift`).
- The bodies reach E's hub/coordinator and D's `fetchAndApplyDifference` through `self.`-members; any that is still
  private is widened like the rest.

The script found and applied its list on c8f03248d4, on Q1, on move_E1, on D1+D2, on Q1 → move_E1, and on a simulated
post-Q2 tree (spec names, collect split into `batchUpdates`/`gapWait`). See task-N2's Verified.

## Edits

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_N1.py . --dry-run   # prints the list, writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_N1.py .             # prints OK: wrote …
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . N1 --check   # 0 replacements (moveScript only)
```

Before writing anything, the script checks:
- every `self.x` a body reads is an Impl member;
- each changed line equals the old one with one `private `/`fileprivate ` removed (plus the listed typealias
  spelling);
- no line gains `public`/`open`;
- no line is added or removed;
- the braces balance.

## Tests

None added: this is an access-control change with no behaviour, and the harness is the check.

## Expected count

Unchanged from the task before it: 506 at c8f03248d4, plus the unit tests Q1, E, D and Q2 add.

## Equivalence checks

1. `git grep -nP '^\s*private final class Impl \{' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   gives one hit (`:173`) before and none after.
2. `git grep -cP '(?<![\w.])(public|open)\s' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` gives
   74 before and 74 after.
3. `git diff --word-diff=porcelain HEAD -- submodules/TelegramCore/Sources/State/AccountStateManager.swift | grep -E '^[-+][^-+]' | sort | uniq -c`
   shows only `-private` and `-fileprivate` words, plus one `-SignalKitTimer?` / `+SwiftSignalKit.Timer?` pair. At
   c8f03248d4 alone that is 44, 5 and 1 + 1, measured with `git diff --no-index` on scratch copies.
4. `git diff --numstat` gives `N N` for that one file only (49 49 at c8f03248d4 alone): changed lines, no line added
   or removed.
5. Every widened member is read by a case body. The script prints the reader cases next to each line; spot-check
   three.
6. `git grep -nP '(class|struct|enum|typealias)\s+(AccountStateManagerOperationContent|AccountStateManagerOperation|AccountStateManagerAddOperationPosition)\b' -- submodules/TelegramCore/Sources`
   (only if the types are still in this file): one declaration each, in `AccountStateManager.swift` or wherever Q1 put
   them. That is the redeclaration check the script also runs.

## Commit message

```
TelegramCore: AccountStateManager.Impl is internal, with what its runners read

Stage 4 moves each operation kind's runner into an extension of Impl in a file of its own
(AccountStateManager+<Kind>.swift), which cannot see a private class or its private members.
This makes Impl internal, and with it the members the switch's case bodies read and the types
their declarations name. operationTimer spells out SwiftSignalKit.Timer: the file's private
SignalKitTimer typealias cannot become internal, because eight other TelegramCore files declare
their own. Access modifiers only; no declaration becomes public, nothing moves.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16, against c8f03248d4)

The scripts were run on scratch copies of `submodules/TelegramCore`; no build or test run was made.
- `move_N1.py --dry-run` and the real run succeed. A second run refuses ("Impl is not private").
- `xcrun swiftc -parse` passes on the changed file.
- A module typecheck of all `Sources` (738 files) passes after N1, exit 0. It ran against bazel's prebuilt dependency
  modules with the flags of `TelegramCore.swiftmodule-0.params`, `-warnings-as-errors` included, writing nothing under
  bazel-out. This is the stage-3 checker's `typecheck.py`, copied to `scratchpad/s4-plan/N/check/`.
- Negative control: on the N1 + N2 tree, putting `operationTimer` back to `private` fails the typecheck with
  `'operationTimer' is inaccessible due to 'private' protection level` in three runner files.
