# State sync refactor: design

Date: 2026-10-14. Branch: `refactor/state-sync` (worktree `.claude/worktrees/state-sync`), based on
`171825ce49`. Input: [`docs/state-sync-audit-2026-10.md`](../../state-sync-audit-2026-10.md), the map
and the 45 verified issues (ids G*, Q*, C*, R*, D* below refer to it).

## Intent

**Said by the owner:** map and understand how account state synchronization works, starting from
getDifference; it very likely contains issues; refactor it so it is more understandable. A later,
separate task will optimize state sync.

**Decided with the owner (2026-10-14):**
1. Behaviour-preserving refactor first; then the clear-cut bugs as separate commits on this branch,
   each pinned by a test. Design-level changes stay for the optimization task.
2. Verification by an end-to-end harness that runs the real `AccountStateManager` against a scripted
   server and a real Postbox, with characterization tests written before any code moves.
3. Approach A, staged extraction: every step provably equivalent under the harness.
4. Swift concurrency is out of scope (shared packages target macOS 10.13; no transpiler). Stages are
   shaped so that async versions can be added later without restructuring.

**Decided with the owner (2026-10-15), after stages 0-2 landed:** the bug fixes (stage 7) move
ahead of stages 3-6, and their scope grows by the two defects found while executing stages 0-2:
Q13 (`pollDifference` result loss wedging the operation queue, including the notification
extension's variant) and Q12 (the async channel reset's events stall an idle queue). The harness
already pins each bug, so a fix flips its pin; stages 3-6 then restructure code whose behaviour is
the fixed one, and remain behaviour-preserving relative to it.

**Success criteria:**
- A reader can follow one update batch and one getDifference cycle from ingress to dispatched
  events through named stages, typed outcomes and short files, without reconstructing implicit
  state from tuples, flags or array positions.
- Every load-bearing rule that does not show up as a build error is stated in code (types,
  asserts) or in `docs/state-sync.md`.
- The harness exists, characterizes current behaviour, and gives the optimization task a request
  count baseline.
- `TelegramCoreTests` and the full `Make.py build` are green at the end of every stage; the public
  API of `AccountStateManager` and every persisted encoding are unchanged.

**Non-goals:** changing sync behaviour during the refactor stages; the gap-wait redesign (Q5);
performance work; async/await; Telegram-Mac-specific changes beyond keeping TelegramCore building.

## Constraints

- TelegramCore is shared with Telegram-Mac: no UIKit/Display, macOS 10.13 in `Package.swift`,
  public API changes in place (CLAUDE.md, Postbox refactor rules 7 and 10).
- Persisted encodings stay byte-identical (`AuthorizedAccountState`, `ChannelState`).
- `Queue.async` and `deliverOn` run inline when already on the target queue
  (`SwiftSignalKit/Source/Queue.swift:60-66`). The ordering of a `differenceSlice` continuation
  before mid-poll update groups depends on it. No refactor step may introduce a real dispatch where
  an inline call happens today.
- Dictionary iteration order feeds branch-merge order in channel recovery; container types that
  determine it are preserved.
- Avoid the Swift 6.4 miscompile shape (`[weak x]` local closure that also captures a `var`,
  CLAUDE.md).

## 1. Harness (`submodules/TelegramCore/Tests/StateSync/`)

- **`ScriptedServer`**: a fake `NetworkEngine` / `NetworkEngineSession` /
  `NetworkEngineRequestService`.
  - Records every request in order: function name (from the request metadata) and, where a test
    needs it, decoded arguments.
  - Answers from a per-test script: an `Api` value delivered as `NetworkEngineResponse.result`, or
    an `MTRpcError`. An answer can be held and released later, to control what happens mid-request.
  - Delivers pushes through the real `NetworkEngineUpdateSink` (`networkSessionDidReceive`,
    `networkSessionDidReset`), the same path MtProtoKit and the Rust engine use.
- **`Network.makeForTesting(engine:…)`**: an internal factory building a real `MTContext` that never
  connects, with the fake engine's session as the main session. Production change, behaviour-free.
- **Gap-wait timeout** (2.0 s, `AccountStateManager.swift:1084`) becomes a named internal `static var`
  (`AccountStateManager.gapWaitTimeout`, default 2.0, not a constant) that tests can scale down. Production value unchanged.
- **Fixture**: a temp on-disk Postbox opened with TelegramCore's seed configuration and a temp
  `AccountManager`; helpers seed `AuthorizedAccountState`, peers, `ChannelState`, stored messages,
  chat-list inclusion. The real `AccountStateManager` is built with stubbed `AccountAuxiliaryMethods`
  and `reset()` is called.
- **Observation**: request log, `isUpdating` timeline, every event pipe, Postbox reads (state,
  channel state, messages, holes, read states).
- **Characterization tests** assert today's behaviour exactly, including known bugs, each tagged with
  its issue id. A fix commit flips its own assertion. Flows:
  1. launch poll: empty difference; difference with messages; two-slice chain (events delivered once
     at the end);
  2. no inner state: getState bootstrap, then getDifference;
  3. differenceTooLong: getState + getDialogs + getPinnedDialogs; `isUpdating` stays true (Q1);
  4. pushed in-order batch: applied, events dispatched, no requests;
  5. common pts hole: in-order prefix applied; after the gap wait, getDifference; a date-group update
     merged during the wait is dropped (Q5);
  6. qts duplicate classified as a hole (G2);
  7. `.reset` group in a batch: replay committed, only alerts dispatched (Q4);
  8. channel pts gap: getChannelDifference, replayed with verification;
  9. channel with unknown state and a stored message: no poll, update dropped (G1);
  10. `updateChannelTooLong` inside a difference: one getPeerDialogs per channel, unverified replay
      after the difference ends (C1 shape);
  11. view poll (`keepPollingChannel`): reply target requested and then dropped (C2);
  12. notification-extension poll (`standalonePollDifference`): slice, final, `date: Int32.max`;
  13. `pollStateUpdateCompletion`: `help.test` sent only when the queue is idle;
  14. slice continuation runs before update groups pushed mid-poll (ordering contract);
  15. `addUpdates` before `reset()` is dropped (Q8).
  Q3 (`preconditionFailure` in the extension) would kill the test process; its test arrives with
  its fix.

## 2. File layout and typed seams

`AccountStateManagementUtils.swift` (6,440 lines) moves into `Sources/State/Sync/` (both build
systems glob `Sources/**`); first as a pure move, then edited:

| File | From (lines at 171825ce49) | Contents |
| --- | --- | --- |
| `SyncSnapshot.swift` | 1-579 | `initialStateWithPeerIds`, both front ends and their extractors |
| `SyncSequencing.swift` | 581-706 | common-box gap checks (`finalStateWithUpdateGroups`) |
| `SyncDifference.swift` | 708-783 | `finalStateWithDifference` |
| `UpdateInterpreter*.swift` | 785-2076 | `sortedUpdates` and the update switch |
| `SyncChannelRecovery.swift` | 2077-2151 | after the switch: poll vs reset vs async reset, resolve chain; extracted in stage 3 (today the tail of `finalStateWithUpdatesAndServerTime` in `UpdateInterpreter.swift`) |
| `SyncResolve.swift` | 2153-3150 | `resolveForumThreads` (3 variants), stories, associated messages, missing chat infos |
| `ChannelPolling.swift` | 3152-3774 | `pollChannelOnce`, `standalonePollChannelOnce`, `keepPollingChannel`, `resetChannels`, `pollChannel` |
| `StateReplay*.swift` | 3776-6440 | verification, operation batching, `replayFinalState` (section 4); `reactionGeneratedEvent` moved to `StateReplay.swift` (its only caller) |

**`UpdateInterpreter`**: a struct holding what are locals of `finalStateWithUpdatesAndServerTime`
today (the mutable state, channel recovery requests, the hole set, `updatesDate`, server time).
`apply(_:)` dispatches to per-family methods in extensions (messages, read states, peers and
settings, calls, stories, payments, …). Case bodies move verbatim; case order is preserved.

**Typed seams**, each encoding the rules as fixed in stage 7 (2026-10-15):
1. `SequenceSpan { end, count }` with `classify(local:) -> .alreadyApplied | .apply | .gap`. The skip
   rules (G2 fixed): pts, qts and seq all skip when `local >= end`; the `updatesCombined` span has
   `count = seq - seqStart + 1`, so an in-order container applies instead of reading as a hole.
2. `ChannelRecoveryRequests` replaces `channelsToPoll: [PeerId: Int32?]` and the local
   `missingUpdatesFromChannels`: `requestPoll(_:ptsHint:)` (the two working sites), `markGap(_:)`,
   and `noteUnknownChannelState(_:)`, which now inserts the poll request for a channel with unknown
   state (G1 fixed: the seven sites no longer delete the key). It wraps the same dictionary and set.
3. `DifferenceOutcome` (`.applied(isSlice:)`, `.tooLong`, `.authKeyDuplicated`,
   `.stateChangedMeanwhile`, `.replayRejected`, `.bootstrappedState`) replaces the
   `(difference, finalStatte, skipBecauseOfError, resetState)` tuple; the completion becomes one
   `switch` reproducing each current branch.
4. `AccountFinalState` loses the always-empty `missingUpdatesFromChannels`; a computed `followUp`
   (`.discard`, `.apply`, `.applyThenAwaitGap`, `.applyThenPoll(alertsOnly:)`) drives
   `processUpdateGroups` with today's mapping.
5. `ReplayPolicy` (`.verified`, `.verifiedKeepingStoredDate`, `.unverifiedChannelReset`) replaces the
   `skipVerification` and `ignoreDate` booleans; one `applyReplay(_:policy:)` helper replaces the six
   copies of transaction + deleted-ids bookkeeping + slow-replay log.
6. `ChannelPollOutcome` replaces `pollChannel`'s `(AccountMutableState, Bool, Int32?)`.
7. `AccountFinalStateEvents.union` keeps its current merge rules; its memberwise init loses the
   default values so an omitted field is a compile error.

## 3. Operation queue and its collaborators

1. **`StateOperationQueue`**: a plain data structure owning the operations array and the placement
   rules (add first/last, insert dispatch, replace-with-poll, merge update groups, postpone barrier).
   Unit-tested directly. Operation kinds are renamed: `fetchDifference`, `batchUpdates(groups)`
   (today's collect with timeout 0), `gapWait` (today's collect with timeout 2.0, no payload; groups
   arriving while it is last are absorbed and dropped, exactly as now, which makes Q5 visible),
   `processBatch`, `stateBarrier`, `dispatchEvents`, `replayPrebuilt`, `custom`. Completions keep the
   pop-head-then-check rule, including its assert-only mismatch handling.
2. **One runner per operation kind**, each in an `AccountStateManager+<Kind>.swift` extension,
   finishing through one place. Queue hops stay only at ingress (`addUpdateGroups`, `addUpdates`,
   `reset`, `addReplayAsynchronouslyBuiltFinalState`, `addCustomOperation`, the async-reset
   callback). Internal helpers that are always called on the queue become synchronous with
   `assert(queue.isCurrent())`; each conversion is backed by harness ordering test 14.
3. **`fetchAndApplyDifference(policy:)`** serves both `pollDifference` and
   `standalonePollDifference`. `DifferencePolicy` names each difference:

   | | `.mainApp` | `.notificationExtension` |
   | --- | --- | --- |
   | state source | transaction + `invalidatedChannels` + app config flag | `stateView` read once (`take(1)`) |
   | `date` sent / replay | stored date / `.verified` | `Int32.max` / `.verifiedKeepingStoredDate` |
   | channel resets | async (sync when `ios_disable_parallel_channel_reset_v2`) | inline |
   | `differenceTooLong` | account reset | done, nothing written; the app resets (Q3 fixed) |
   | events | dispatched | dropped |
   | missing inner state | `getState` bootstrap | done |

4. **`AccountStateEventHub`** owns the ~25 pipes and subscriber contexts and the body of
   `processEvents` (synchronous fan-out first, then the notification-building transaction, in
   today's order). `AccountStateManager`'s public accessors forward to it unchanged.
5. **`ChannelResetCoordinator`** owns the context, `addAsyncResetChannels` and
   `checkChannelOperationsCompletion`; today's flags are named `differenceChainEnded` and
   `allChannelsDone`; `associatedDifferenceId` is deleted; Q9 and C1 stay as documented gaps until
   fixed.
6. **`isUpdating`** changes through one `finishPollCycle()` called from today's three sites.

## 4. `replayFinalState`

1. **`ReplayContext`** holds the transaction, account ids and every accumulator that is a local
   today, each with a one-line note of its reader (persisted, event, or consulted by a later case).
2. **Phases**, in today's order:
   - `verify` returns `ReplayRejection?` (missing peer / account state changed / channel pts
     changed), logged; callers treat a rejection exactly as today's `nil`.
   - `prepare` returns `ReplayPrepass` (previous-state hole lower bounds, incoming ids not yet stored,
     read maxima, wallet ids).
   - `applyContentOperations`: the loop and switch, case bodies moved verbatim into per-family
     methods (`StateReplay+Messages.swift`, `+ReadStates`, `+Peers`, `+Threads`, `+Stories`,
     `+Settings`, `+Calls`, `+Wallet`, …).
   - `applyStateAdvance`: operations are partitioned up front into content and a typed
     `StateAdvance` (account `State`, per-channel pts / `invalidatedPts` / `synchronizedUntil`, last
     value wins, today's emission order), applied after all content as now.
   - `finalize`: today's post-loop steps as named steps, with the fire-and-forget side effects started
     inside the transaction grouped and labelled.
   - `buildResult`: `AccountReplayedFinalState`.
3. `optimizedOperations` becomes `batchContentAndDeferStateOperations`; `verifyTransaction`'s three
   checks become named predicates.
4. A `StoreMessage(updating:attributes:tags:)` helper replaces full `StoreMessage` rebuilds only
   where the rebuilt fields are identical; differing sites stay and get a comment.

## 5. Order, verification, documentation, fixes

**Stages** (each one or more commits; harness green after each):
0. Harness, characterization tests, `Network.makeForTesting`, gap-wait constant.
1. Delete the audit's safe dead code (section 10), keeping the public/persisted items
   (`pollStateUpdateCompletion`'s `[MessageId]`, `reactionNotifications`, `InvalidatedChannel.pts`)
   and the `UpdateAttachMenuBots` op (an `AddMessages` batching barrier).
2. Mechanical split into `State/Sync/` (moves only, checked by a script comparing moved line sets
   and by `git diff --color-moved`).
3. Typed seams (section 2), one commit per seam; the `UpdateInterpreter` conversion.
4. Queue, runners, difference policy, event hub, reset coordinator (section 3).
5. Replay phases (section 4).
6. `docs/state-sync.md` (living map, invariants, cost model; the audit stays as a dated record) and a
   short CLAUDE.md section with the load-bearing rules and a pointer.
7. Bug fixes, one commit each, each flipping its characterization assertion:
   G1, C2, C3, Q3, Q4, Q1, Q2, Q11, G2, R1, R2, R6, C11, G4, plus Q13 and Q12 (added 2026-10-15).
   Executed right after stage 2 (owner decision of 2026-10-15), before stages 3-6.
   Left for the optimization task: Q5, R3, C1, C4, C5, C6, C7, C9, C10, G3, G5, G6, G7, G8, G10, Q6,
   Q7, R4, R5, R7, R8, D4.

**Verification:**
- Every commit: `Make.py test --target //submodules/TelegramCore:TelegramCoreTests` (harness + the
  314 existing tests).
- End of each stage: full `Make.py build --continueOnError`; and `swift build` of TelegramCore's
  SwiftPM package on macOS as the available proxy for Telegram-Mac (its baseline result is recorded
  first; if it does not build at baseline, that is reported, not skipped silently).
- After each stage: an equivalence-review workflow (at most five agents, each owning a slice of the
  diff) hunting for behaviour changes: queue hops and ordering, Signal semantics, optional-valued
  dictionary writes, iteration order, error paths. Findings are verified before acting.
- Implementation is sequential; workflows are used for review, not for parallel edits.

**Risks:** hidden ordering dependencies (harness ordering tests, reviewers); order-dependent branch
merges (containers preserved); the Swift 6.4 miscompile shape; merge conflicts with master, which
touched these files on 2026-10-13/14 (the split happens early; master's changes to these files are
re-checked before the split and before handing over).

Nothing is pushed or merged to master without the owner's go-ahead.
