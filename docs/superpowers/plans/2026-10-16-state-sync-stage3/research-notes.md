# State sync stage 3: cross-area research notes

Written by the cross-area checker on 2026-10-16, after the four areas drafted their tasks. The binding text is
in the spec (`docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, section 2 and Constraints) and on
each task page. These notes record how the four areas fit together, what was checked and how, and what is left to
review or decide.

## Baseline

- The areas drafted at `9911eafe4a`. The worktree is now at **`836a92dd3c`**, after three more commits
  (`b7defca0b7`, `9720d6cc2e`, `836a92dd3c`). Between them they touch `Holes.swift`,
  `HistoryFillReconciliation.swift`, `Postbox.swift`, five test files and docs. They touch **none** of the files
  this plan edits, so every "Today" file:line citation on the pages still holds at `836a92dd3c`.
- TelegramCoreTests count: **493** at both commits. `git diff 9911eafe4a HEAD -- submodules/TelegramCore/Tests`
  adds and removes no `func test…`. The worktree's latest run
  (`bazel-testlogs/…/TelegramCoreTests/test.log`, 05:53, after `836a92dd3c`) reads
  `Executed 493 tests, with 0 failures`. A static count of `func test[A-Z0-9_]…()` gives 493 as well.

## Order of tasks (one commit each)

| # | Task | How to apply | New tests | Count after |
| --- | --- | --- | --- | --- |
| 1 | S1 SequenceSpan | `apply_task.py S1 --tests`, `--prod` | `SequenceSpanTests` (5) | 498 |
| 2 | S2 ChannelRecoveryRequests | `apply_task.py S2` | `ChannelRecoveryRequestsTests` (4) | 502 |
| 3 | S3 recovery tail → `SyncChannelRecovery.swift` | `move_S3.py`, then `apply_task.py S3 --prod` (doc glue) | — | 502 |
| 4 | O1 DifferenceOutcome (pollDifference) | `apply_task.py O1` | — | 502 |
| 5 | O2 DifferenceOutcome (standalonePollDifference) | `apply_task.py O2` | — | 502 |
| 6 | O3 AccountFinalState.followUp | `apply_task.py O3` | `AccountFinalStateFollowUpTests` (1) | 503 |
| 7 | R1 ReplayPolicy | `apply_task.py R1` | — | 503 |
| 8 | R2 FinalStateReplayer.applyReplay | `apply_task.py R2` | `FinalStateReplayerTests` (2) | 505 |
| 9 | R3 ChannelPollOutcome | `apply_task.py R3` | — | 505 |
| 10 | R4 branch init loses three params | `apply_task.py R4` | — | 505 |
| 11 | R5 holes map → `Set`, `HoleFromPreviousState` goes | `apply_task.py R5` | `HolesFromPreviousStateTests` (1) | 506 |
| 12 | I1 `struct UpdateInterpreter` | `move_I1.py` (JSON entry empty) | — | 506 |
| 13 | I2 one method per case, 11 family files | `move_I2.py` (JSON entry empty) | — | 506 |
| 14 | I3 events init loses defaults | `move_I3.py`, then `apply_task.py I3 --tests`, `--prod` | — (helper only) | 506 |

Each JSON step is `--check`, then `--tests`, then `--prod`. Each move script is `--dry-run`, then the real run.
The scripts refuse to run out of order or twice. A test-only round landing in between adds its own count. It
cannot move an anchor unless it edits one of the files listed under "Files touched" below.

## Per-area summary

**S (seams 1, 2, and the recovery tail).**
- S1 adds `SequenceSpan { end, count; classify(local:afterHole:) }` in `Sync/SyncSequencing.swift`. The pts, qts and seq
  ranges become that type, and the three common-box loops switch on `classify`. The "after a hole" rule stays at
  the call sites: they pass `afterHole: !afterHole.isEmpty`, and a span not yet applied after a hole is `.gap`.
- S2 adds `ChannelRecoveryRequests` (new `Sync/SyncChannelRecovery.swift`). It wraps the same
  `[PeerId: Int32?]` and `Set<PeerId>`.
- S3 moves the tail of `finalStateWithUpdatesAndServerTime` verbatim into
  `finalStateWithChannelRecovery(…)` in that file.

**O (seams 3, 4).**
- O1 replaces pollDifference's 4-tuple with `DifferenceOutcome`, handled by one switch with no default. The
  slice and the tooLong arms continue the chain. The final apply and AUTH_KEY_DUPLICATED end it through
  `finishPollCycle`, which is still the only end. The arm for `.stateChangedMeanwhile`, `.replayRejected` and
  `.noInnerState` is the only one that polls again without ending the cycle.
- O2 makes `standalonePollDifference` produce the same type, and its unused tuple elements go.
- O3 adds `AccountFinalState.followUp`, checked in the order discard, shouldPoll, incomplete, and
  `processUpdateGroups` switches on it.

**R (seams 5, 6 and the folded follow-ups).**
- R1: `ReplayPolicy` replaces `skipVerification`/`ignoreDate`.
- R2: `FinalStateReplayer.applyReplay` (in `Sync/StateReplayPolicy.swift`) is the one replay call. It is
  used by all six sites and runs inside the caller's transaction.
- R3: `ChannelPollOutcome` replaces `(AccountMutableState, Bool, Int32?)`.
- R4: `branch()`'s initializer drops the three lists it always passed empty.
- R5: `namespacesWithHolesFromPreviousState` becomes `[PeerId: Set<MessageId.Namespace>]`, and
  `HoleFromPreviousState` is deleted.

**I (the interpreter struct, seam 7).**
- I1: the prologue's locals and the four parameters the switch reads become `struct UpdateInterpreter`. `init`
  is the prologue, and `apply(_:)` is the switch, byte-identical.
- I2: each case body becomes one `mutating` method, in 11 `UpdateInterpreter+<Family>.swift` files, behind a
  one-level dispatcher. G4's `break` becomes `return`.
- I3: the `AccountFinalStateEvents` memberwise init loses its defaults. An explicit `init()` keeps the empty
  construction, and a test-target `testing(…)` serves the six partial test constructions.

## Spec deviations (the code moved on since 2026-10-14)

Each page states these too. Collected here per seam:

- **Seam 1.**
  - The field and helper names are kept (`ptsRange`, `qtsRange`, `seqRange`, `apiUpdatePtsRange`, …); only their
    type changes. This is why `UpdateGroup.swift` and `UpdateMessageService.swift` are edited.
  - The seven channel-pts checks inside the case bodies are not converted. They compute `local + count == end`
    and stay verbatim for I's move.
- **Seam 2.**
  - `noteUnknownChannelState` is used at the five sites about an unknown state.
  - `updatePinnedForumTopics` and the `updateWebPage` pts hole stay `requestPoll(_, ptsHint: nil)`. They behave
    identically and the name is the only difference.
  - Extra members the tail and `updateChannelTooLong` need: `isEmpty`, `channelIds`, `isPollRequested`,
    `ptsHint(for:)`.
  - The type lives in `SyncChannelRecovery.swift`.
- **Seam 3.**
  - `.tooLong(replyPts:)` continues the cycle. The backoff (RB), the held reset disposable (B2), the chain log
    (LOG) and the per-poll limit (LIM) are kept.
  - The spec's `.bootstrappedState` is named `.noInnerState`.
  - `.applied` is a single case with `isSlice: Bool`.
- **Seam 4.**
  - `missingUpdatesFromChannels` was already removed in stage 1 (`39bff2a972`).
  - `.applyThenPoll` has no `alertsOnly:`, since Q4 (`a3c26f327d`) queues all of the batch's events.
  - `.discard` still polls.
- **Seam 5.**
  - `applyReplay` takes the caller's transaction. The six transaction boundaries stay where they are.
  - It is two commits (R1 policy, R2 helper).
  - Log-only differences, for the owner to accept (see "Remaining").
- **Seam 6.** Three cases, not a two-field struct. The synchronous reset rides the list as
  `.applied(_, timeout: nil)`.
- **Seam 7.** `AccountFinalStateEvents()` survives as an explicit `init()`. The spec names neither that nor the
  test helper.
- **UpdateInterpreter.**
  - The struct also holds `accountPeerId`, `currentTime` and the batch's starting `state`
    (`updateChannelTooLong` reads it).
  - The hole set is part of `channelRecovery`.
  - The spec's "per-family methods" is implemented as one method per case, grouped by family.
- **Folded follow-ups** (followups.md):
  - DifferenceOutcome (O1).
  - standalonePollDifference's tuple (O2).
  - The R2 init params (R4).
  - HoleFromPreviousState (R5).
  - The ghost-tail confirm shape of the reset and the chat-list fill is untouched: no task edits `Holes.swift`,
    the reset or the chat-list fill.

## Composition result

Everything below was run on a fresh copy of the worktree's `submodules/TelegramCore` at `836a92dd3c`. The
scripts are under `scratchpad/s3-plan/check/` and are listed at the end.

1. **Applies cleanly, in plan order.** `compose.sh` ran every step on the page's terms: each JSON entry
   `--check`, `--tests`, `--prod`, and each move script `--dry-run` then the real run. All 14 tasks succeeded.
   There was **no anchor collision and no fix was needed**. The scripts printed what their pages expect:
   - move_S3: `70 tail lines (66 non-blank) … OK`.
   - move_I1: `115 case labels`, `1245 → 1276 significant lines (33 generated, 3 rewritten)`.
   - move_I2: `114 cases + default, 11 families, 1272 significant lines`, plus the two G4 rewrites.
   - move_I3: `35 fields`, `rewritten: 6 in 2 file(s)`.
2. **Parse.** `xcrun swiftc -parse` passed on all 30 changed or new Swift files: 22 under Sources, 8 under Tests.
3. **Module typecheck (stronger than the areas could run).** This is a typecheck against the prebuilt dependency
   modules, **not a build**. It writes nothing under bazel-out (module cache in scratch) and uses the flags from
   bazel's own `TelegramCore.swiftmodule-0.params`, including `-warnings-as-errors`.
   - Base and composed `Sources/**` both typecheck: exit 0, 724 and 738 files.
   - The composed `Sources/**` passes `-emit-sil -wmo` with `-warnings-as-errors`, so the SIL mandatory
     diagnostics are clean too: definite initialization of I1's `init` and I3's delegating `init()`, unreachable
     code, missing returns.
   - The composed module was emitted to scratch, and the composed `Tests/**` typechecks against it (exit 0) and
     passes `-emit-sil` (exit 0). The only warnings are three pre-existing ones in `StateSyncFixture.swift`,
     `ResetBackoffTeardownTests.swift` and `MultipartUploadTests.swift`, none in a new file. The test target has no
     `-warnings-as-errors`.
   - Negative control: one unused `let` inserted into the composed `StateReplayPolicy.swift` fails the typecheck
     with `error: initialization of immutable value … was never used`. The harness therefore does enforce
     `-warnings-as-errors`.
4. **Per commit.** Every intermediate snapshot (after S1, S2, …, I2; I3 is the final tree) was checked the same
   way: Sources SIL with `-warnings-as-errors`, module emitted, Tests typecheck. Results:
   **all 13 snapshots pass all three steps (exit 0)**. Each commit therefore compiles under
   `-warnings-as-errors` on its own: no unused `let` is left after R2 removes the per-site constants, R1 leaves no
   orphaned boolean, and the tests compile after S1, S2, O3, R2 and R5, and after I3 (the final tree).
   Per-snapshot test counts (static): 498, 502, 502, 502, 502, 503, 503, 505, 505, 505, 506, 506, 506, 506.
5. **What none of this proves:** linking and running. `run-make.sh test` at each commit remains the equivalence
   check, together with the counts above.

## Interface table

| Producer | Interface | Consumer | Checked |
| --- | --- | --- | --- |
| S2 | `struct ChannelRecoveryRequests` (internal): `isEmpty`, `channelIds: Set<PeerId>`, `isPollRequested(_:)`, `ptsHint(for:)`, `@discardableResult mutating requestPoll(_:ptsHint:) -> Bool`, `@discardableResult mutating noteUnknownChannelState(_:) -> Bool`, `mutating markGap(_:) -> Bool` | the S3 tail; I1 (the prologue local `var channelRecovery = ChannelRecoveryRequests()` becomes a stored `var`); I2 (moved bodies call the mutators through `self` inside `mutating` methods) | composed; typecheck and SIL clean |
| S3 | `func finalStateWithChannelRecovery(accountPeerId:postbox:network:state:channelRecovery:shouldPoll:missingUpdates:shouldResetChannels:asyncResetChannels:)` in `SyncChannelRecovery.swift` | R3 (its seven tail anchors are in this file, each once); I1 (the tail call is kept verbatim, fed by two `let` bindings after the loop) | composed |
| O1/O2 | `enum DifferenceOutcome` with `.applied(AccountReplayedFinalState, isSlice:)`, `.tooLong(replyPts:)`, `.authKeyDuplicated`, `.stateChangedMeanwhile`, `.replayRejected`, `.noInnerState`; the replay calls sit inside the `.applied`/`.replayRejected` returns | R1 (`policy:` argument), R2 (`replayer.applyReplay(…)`) at sites 2 and 6 | composed. Order: O first, R rewrites the replay calls inside O's returns. Site 6 carries `.verifiedKeepingStoredDate` |
| O3 | `AccountFinalState.FollowUp` and `followUp`; `processUpdateGroups` reads `followUp == .discard` | R2 site 3 (its anchor is O3's `if finalState.followUp == .discard`) | composed |
| R1/R2 | `ReplayPolicy`, `FinalStateReplayer`, `Impl.replayer` (private computed) | the six sites | `replayFinalState(` occurs only in its definition and in the helper (7 → 2) |
| R3 | `enum ChannelPollOutcome` with `.applied(_, timeout:)`, `.channelUnavailable`, `.noInputChannel`, plus `state` and `timeout` | the S3 tail (`[Signal<ChannelPollOutcome, NoError>]`), `pollChannelOnce`, `standalonePollChannelOnce` | composed; I does not touch the tail |
| R4 | `AccountMutableState.init(initialState:…, branchOperationIndex:)` without the three lists | `branch()` (the only caller); R5's signature anchor | composed in the order R4 → R5 |
| I1 | `struct UpdateInterpreter`, `init(accountPeerId:state:updatesDate:serverTime:)`, `mutating apply(_:)`, `apply`'s doc (`APPLY_DOC_OLD`) | I2 | composed |
| I3 | `AccountFinalStateEvents.init()` (explicit), memberwise init without defaults | the five `AccountFinalStateEvents()` sites in `AccountStateManager.swift`, which O and R leave textually unchanged; the test helper | composed; tests typecheck |

## Equivalence read of the composed tree

- **Dispatches and hops.** Counts over every changed Sources file are identical between base and root, with
  comments stripped: `deliverOn(` 14, `queue.async` 20, `.async {` 20, `Queue.` 2, `.start(` 61,
  `postbox.transaction` 16, `.transaction {` 18, `mapToSignal` 37, `|> delay` 4, `runOn(` 1,
  `combineLatest(` 4, `afterCommit` 1, `DispatchQueue` 0.
  - The per-file moves explain every per-file difference: the tail's 4 `mapToSignal` moved to
    `SyncChannelRecovery.swift`.
  - `finalStateWithChannelRecovery`, `UpdateInterpreter.init` and `apply` are synchronous calls in place of
    inline code.
  - O1's `handleResult` is still reached only through the existing `queue.async` in `signal.start(next:)`.
- **Iteration order.**
  - `channelIds` is the old expression, `Set(polls.keys).union(gaps)`, over the same container types, and both
    tail loops iterate it.
  - The branch merge iterates `states`, an array in signal order, as before.
  - R5 changes only the inner per-peer container, from a dictionary of namespaces to a `Set` of namespaces. The
    order was arbitrary before and is arbitrary now. The loop body only appends one `MessageId` per
    (peer, namespace) to `holesFromPreviousStateMessageIds`, and each id is for a distinct peer and namespace.
    The outer dictionary is unchanged.
  - Sorts keep their comparators (`.0` → `.end`).
- **Optional-valued dictionary writes.** Every write to `polls` is `updateValue(_:forKey:)` behind
  `if case .none`. Old `channelsToPoll[peerId] = channelPts` (an `Int32?` into an `Int32??` subscript) and
  `= Optional<Int32>.none` both inserted, so the behaviour is the same. `ptsHint(for:)` flattens `Int32??` exactly
  as the old `if let maybePts` did.
- **Error paths.**
  - `.channelUnavailable` is exactly the old `success == false` (CHANNEL_PRIVATE/INVALID), and it alone sets
    `hadError`.
  - `.noInputChannel` keeps `success == true` with timeout nil.
  - AUTH_KEY_DUPLICATED keeps both behaviours: the cycle ends in the app, and the extension reports done.
  - A refused replay polls in `processUpdateGroups` (`(_, false)`) and restarts in pollDifference, as before.
  - `followUp` checks `discard` first, so the two pre-replay guards (`!= .discard` / `== .discard`) equal the old
    `!discard` / `discard` for every flag combination, `discard && shouldPoll` included.
- **G4.** In `applyDialogPinned` the `return` replaces a `break` that sat directly in the case's `if/else`, with no
  inner loop or switch around it. Both leave only this update.
- **Public API.** No `public`/`open` declaration line was added or removed in any changed Sources file (75
  before, 75 after). `AccountStateManager.swift`'s 74 public lines are identical and in the same order. Every new
  type and member is internal. `AccountMutableState`, `AccountFinalState`, `AccountFinalStateEvents` and
  `AccountReplayedFinalState` are internal, so O3, R4, R5 and I3 change no public surface. No persisted
  encoding is touched (`HoleFromPreviousState` had no coding).
- **Swift 6.4 shape.** No new `[weak`/`[unowned` capture list. The three changed lines carrying one only change a
  type (`Signal<DifferenceOutcome, NoError>`, `(DifferenceOutcome) -> Void`). `handleResult` existed before and
  escapes.
- **TelegramCore rules.** No UIKit or Display import, no `@available`, no `#if os`, and nothing
  availability-gated. Every new Sources file that uses `Api` imports it as `internal import TelegramApi`.
  TelegramCore is exempt from `PostboxImportCheck`.
- **Logs.** `Logger.shared.log` count goes from 45 to 41 over the changed files, all of it R2:
  - the five slow-replay logs at sites 2 to 6 become the helper's one;
  - site 1, the async channel reset, gains it;
  - at sites 3, 5 and 6 the timed window no longer includes the deleted-ids bookkeeping, and the log now comes
    before the bookkeeping.

  No other log text, argument or condition changes. S2 reorders "log, then insert" to "insert, then log" at the
  gap sites, and the log does not read the set.

## Equivalence risks per task (what each reviewer should look at hardest)

"(verified)" marks a point the checker read on the composed tree and found to hold, as described in "Equivalence
read". The reviewer can confirm those quickly and spend the time on the rest: S1's trap, R2's log changes, I2's
moved bodies (no test drives most of them one by one) and the unpinned paths in Remaining 4.

- **S1**: `classify(local:afterHole:)` never evaluates `end - count` once a hole was seen, exactly as the old
  `H && B` short-circuit (controller ruling, 2026-10-16; see Remaining 1). The sort comparators and the three log
  strings are byte-identical (verified).
- **S2** (verified): every `requestPoll` hint argument is `nil` except `updateChannelTooLong`'s outer
  `channelPts`; nothing assigns through `polls`' subscript (`updateValue` behind `if case .none`);
  `isPollRequested` is tested before the pts-skip.
- **S3** (verified by move_S3's multiset check and by reading): the moved block is byte-identical, and
  `state: updatedState` is passed, not the `state` parameter.
- **O1** (verified):
  - `removeFinishedPoll()` zeroes `consecutiveResetCount` before `removeFirst()`, as the old else did.
  - The `.applied(_, isSlice: false)` arm logs `endPts` from the replayed state.
  - The restart arm uses `currentEvents`, not a union.
  - `isSlice` comes from the same non-optional `difference`.
- **O2** (verified): the final `Bool` is false only for an applied slice; `.tooLong` is still done (Q3).
- **O3** (verified): `followUp` checks `discard` first. Neither `.apply` nor `.applyThenAwaitGap` acts without a
  replayed state.
- **R1** (verified): site 1 `.unverifiedChannelReset`, site 6 `.verifiedKeepingStoredDate`, the other four
  `.verified`.
- **R2**:
  - Verified: every transaction boundary and every read of `removePossiblyDeliveredMessagesUniqueIds` is
    unchanged; site 1 still calls `setState(withInvalidatedChannels([]))` before the replay, in the same
    closure; site 3's discard check still comes first.
  - **Open**: the log-only differences (Remaining 2).
- **R3** (verified): `hadError` only for `.channelUnavailable`; `pollChannelOnce` still `timeout ?? 30`; the reset path still
  replaces the state (`states[0].state`) instead of merging it.
- **R4** (verified): the three lists are declared `= []` and nothing else assigns them in that init. `branch()` is the only
  caller.
- **R5** (verified): `merge` creates a peer entry for every peer of `other`, as before (the `default:` subscript stores
  it); the replay loop body is unchanged.
- **I1** (verified; I1's `init` also passes the SIL definite-initialization check): `state` (the starting
  state) vs `updatedState`. Only `updateChannelTooLong` reads `state.`. The init
  keeps the prologue order (`currentTime` is taken after the explicit-poll loop).
- **I2**:
  - Verified by the script and by reading: every body moves verbatim apart from G4; the dispatcher labels match
    in text and order, including the two-constructor wallet label, which passes `update`.
  - Verified independently: no moved body calls a generated method name, and the 114 names occur only as
    `func` lines and `self.<name>(` dispatch calls. A typecheck cannot catch a member that shadows a global with
    identical labels. The only base name shared with another declaration in Sources is `applyTheme`, and it
    differs from the global `applyTheme(accountManager:…)` in `Themes.swift` and is never called by a body.
  - **Open**: most bodies are not driven one by one by any test, so this rests on the verbatim-move proof.
- **I3** (verified): `init()` passes exactly the removed defaults. The six test rewrites only add `.testing`.

## Fixes made

None. Every task composed on its own terms, and the typecheck, the SIL diagnostics and the test typecheck found
nothing to change. `tasks-O.json` is untouched, as the O area asked.

## Remaining (owner decisions and open items)

1. **S1 keeps today's trap behaviour exactly (decided).**
   - The first draft's `classify(local:)` evaluated `end - count` for every unapplied span, where today's loops skip
     it once a hole was seen (`H && B` short-circuits), so a malformed span (negative count) after a hole would
     have trapped where today it does not.
   - Controller ruling: stage 3 is exactly behaviour-preserving. S1 now has `classify(local:afterHole:)`:
     `local >= end ? .alreadyApplied : (!afterHole && local == end - count ? .apply : .gap)`. Each loop passes
     `afterHole: !<afterHole array>.isEmpty` and switches `.alreadyApplied` / `.apply` / `.gap` (`.gap` is today's
     else arm, the log guarded by `count == 0` as before). The subtraction runs in the same cases as today.
   - `SequenceSpanTests` gained a fifth test (a span whose subtraction would overflow, classified after a hole,
     does not trap); every later count line is +1 (498 after S1 ... 506 at the end).
   - Non-trapping variants (`&-`, `local &+ count == end`) stay rejected: they would turn today's trap into a
     getDifference.
2. **R2's log-only deviations (owner acceptance, not a blocker):**
   - The async channel reset (site 1) gains the slow-replay log.
   - At sites 3, 5 and 6 the timed window no longer includes the deleted-ids bookkeeping. There the slow-replay
     log now fires before the ids are recorded in `messagesRemovedContext`, where today it fires after. That is
     an ordering change only: the ids recorded and the transaction they are recorded in are the same.
3. **Stale doc comments in tests** name removed identifiers: `ChannelPollSiteTests.swift:8, :82-83, :139`,
   `PinnedForumTopicsPeerTests.swift:8` and `ChannelSyncCharacterizationTests.swift:53`. They are left for the
   stage-6 docs pass, since a test-only round may touch these files. S2's doc on `ChannelRecoveryRequests` (the
   interpreter "collects them") is still true after I1.
4. **Paths no test pins:**
   - `.stateChangedMeanwhile` and `.replayRejected` (Q6, no trigger found).
   - The pushed `.discard` path (G5).
   - A CHANNEL_PRIVATE channel poll's `.applyThenPoll`.
   - pollChannel's CHANNEL_PRIVATE/INVALID and no-input-channel outcomes.
   - The extension's AUTH_KEY_DUPLICATED, mismatch, rejected and no-inner-state outcomes.
   - End-to-end previous-state holes (R5 adds only a container unit test).

   These are reviewed by reading only.
5. **Not built or run.** The typecheck above is stronger than parse but does not link or run. Run
   `run-make.sh test` at each commit.
6. **The I3 page abridges the test helper** (`AccountFinalStateEvents+Testing.swift`, 35 parameters, shown with
   `…`). The full code is in `tasks-I.json`, which `apply_task.py` writes, and it typechecks. Every other new test
   file appears on its page verbatim.
7. **Pages cite `9911eafe4a`** for the baseline count. At `836a92dd3c` the count (493) and every anchor are the
   same, so no page edit is needed.
8. Carried over from the areas, unchanged by stage 3:
   - Q10 (the difference paths ignore the flags).
   - The AUTH_KEY_DUPLICATED-with-pending-channel-reset half of Q9.
   - G2's container edge cases (they remain holes).
   - `updateChannelTooLong` skipping by the batch's starting pts.
   - The seven inline channel-pts checks as later `SequenceSpan` candidates.

## Reproducing the checks

All scripts are in
`/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/s3-plan/check/`:

| Script | What it does |
| --- | --- |
| `compose.sh` | Fresh `base/` and `root/`, applies the 14 tasks in order, keeps an `after-<ID>` snapshot per task |
| `parse.sh` | Writes `changed.txt` and runs `swiftc -parse` on each changed file |
| `typecheck.py <tree> <label> [--sil] [--emit] [--tests]` | Typechecks against bazel's prebuilt dependency modules (flags from the params file; nothing written under bazel-out) |
| `tc_core.sh` | Base and root Sources |
| `tc_more.sh` | SIL; emit; Tests |
| `tc_steps.sh` | Every snapshot |
| `tc_neg.sh` | The negative control |
| `scan.py` | The hop, log and construct counts |
| `public_diff.py` | Public declarations |
| `count.py` | Test counts per snapshot |
