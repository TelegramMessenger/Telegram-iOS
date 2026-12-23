# Lean Sync Core M1b: the Account Domain's `step`, the World and Its Theorems — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The account domain's decisions (push sequencing, the gap wait, the getDifference chain, events, status) as a
total Lean function `SyncCore.Account.step` with typed ids, a Lean world (the M1a server model, a network, a store
and that `step`) in which `pts_monotone`, `agrees_always` and `deletes_only_known` are proved, and
`synced_reachable`/`synced_stable` are proved or listed as trailing with their gaps.

**Architecture:** `SyncCore/` gains the account domain's vocabulary (`Types`), its boundary (`Account/Boundary`:
requests, answers, write plans, inputs, effects), today's push sequencing (`Account/Sequencing`) and the machine
(`Account/Step`), all generic in `H`, the type of the host's opaque objects, so content cannot steer a decision
(parametricity) and tests and proofs run with `H := Nat` or `Unit`. `Model/` gains the store (`Store`), the world
(`World`: the M1a server, pushes and requests in flight, the store, the core, the effects not yet performed; the `Step`
relation of every transition the environment, the network, the host and the core can make) and seeded random runs
(`Run`), exported to `TelegramCoreTests` for long runs. `Proofs/World/` proves the theorems about `Reachable` worlds.

**Tech Stack:** Lean v4.34.1 (core tactics only: `simp`, `omega`, `decide`, `cases`, `induction`), the M0/M1a Bazel
rules and bindings generator, Swift/XCTest in `TelegramCoreTests`.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (sections 3, 4, 6.1, 6.7, 7, 8, 10, 12 "M1";
owner decisions 4 and 6). The behaviour reproduced is the map's (`docs/state-sync.md`: "Ingress and the operation
queue", "The push path", "The poll path"), cited by its section names and invariant numbers. M1a's plan
(`2026-10-26-lean-sync-core-m1a.md`) holds the model server this plan builds on.

## Scope and the decisions this plan makes

Section 13 leaves the Lean types, the module boundaries and the proof engineering to the builder. These are the
calls, for the owner to check before execution:

1. **The domain.** The account sequence of a shape without channels: private chats and basic groups, which share the
   account's pts and its account-wide message ids. "One chat" (spec section 12) is the smallest such shape and the one
   the liveness tests use; the theorems hold for any channel-free shape. Channels (their pts, polls, `channelTooLong`)
   are M3's; a channel update in a batch or a difference is ignored by this `step` (`UpdateKind.other`).
2. **Out of M1b, each with its phase:** `differenceTooLong`, the reset and `pts_total_limit` (M2, together: M1b's
   getDifference sends no limit, so the model server never answers too long); the notification extension's policy and
   `extension_never_resets` (M2, with the reset, the only thing it forbids); a second core on the store and
   `storeChanged` (M2); the legacy inputs (`replayPrebuilt`, `custom`, the barrier; M2); holes and fills (M5);
   `no_lost_change` (M6, the outbox); priorities in `send` (M7: the first policy is today's, one account operation at a
   time); the discard follow-up of a batch whose resolve stages fail (M2's legacy effect builds the final state).
3. **Today's behaviour, open issues included.** Q5 (pushes arriving during a gap wait are dropped) and Q6 (the restart
   arm re-polls at once) are reproduced, as section 6.1 requires of the first version. Every error of getDifference but
   AUTH_KEY_DUPLICATED is retried after `min(5000, 200 · n)` ms for the n-th failure in a row (`retryRequest`:
   `retry(0.2, maxDelay: 5.0)`); getState retries AUTH_KEY_DUPLICATED too. A flood wait never reaches either today
   (the network waits it out below the signal, `automaticFloodWait`); M1b's `step` backs off a `floodWait` like any
   other error, and M2's host decides which errors it hands the core.
4. **Typed ids** (owner, 2026-10-26): `UserId`, `ChatId`, `ChannelId`, `PeerId`, `MessageId` (a peer and an id).
   Account-domain deletions carry account-wide ids, as `updateDeleteMessages` does. Nothing of the account core crosses
   the bindings in M1b, so the generator rule passing a one-field structure as its field is M2's (deferred, not added
   untested).
5. **Content generic in `H`.** `step` never inspects an `H`; the shipped instance (M2) is `H := Handle`, M2's
   generator work includes instantiating it.
6. **The world.** Initial worlds are `Server.make shape baseDate` with a store holding its state and no messages (the
   server's snapshot), the core not launched; every other server arises by mutation steps. Pushes may be dropped,
   duplicated, reordered and delayed; a dropped push owes a session reset, delivered later as a push of `[.reset]`
   (MTProto resends an unacknowledged update within its session; when the session is lost the client hears
   `networkSessionDidReset`, which pushes `[.reset]`, `UpdateMessageService.swift`). Requests may fail transiently;
   an answer is computed when the server answers and delivered later (stale). Kill drops the core and everything in
   flight; launch starts a new core from the store.
7. **Agrees, in Lean** (spec section 7's prose, refined): (A1) every message id that no log entry above the stored pts
   touches is stored exactly as the server has it (both absent included); (A2) every message the server has that was
   created at or below the stored pts is stored, at some version. A2 is what lets the store apply an edit only to a
   stored message, as Postbox does.
8. **Liveness, formulated as:** every run of quiescent steps from a reachable world has at most `w.bound` steps, and a
   world with no quiescent step left is `Synced`; so every maximal quiescent run ends `Synced` within `w.bound` steps.
   This is the spec's `∀ e : FairRun w` (every quiescent run is finite here, so fair runs are the maximal ones) plus the
   owner's "reachable in a finite number of steps" (`synced_reachable`, an `∃`). Owner decision 4: if these do not
   close, they go to `Proofs/Trailing.txt` with their open gaps listed; the safety theorems may not trail.
9. **No Plausible.** It is not in the Lean release (a separate package, a new checksummed download); M1b uses seeded
   random runs (a Lean SplitMix64) in `#guard`s and, compiled, in `TelegramCoreTests`.
10. **`deletes_only_known` in its stronger form**: a message the store loses is not on the server
    (`w'.server.record id = none`); the spec's second disjunct (created after the stored pts) is the reset's ghost
    tail, M2's.
11. **Where the proofs are checked.** Lemmas about `SyncCore` alone go to `SyncCoreProofsCheck` (every app build, as in
    M0). Theorems about the world depend on `Model/`, which is testonly, so they go to a testonly `ModelProofsCheck`
    built by the host tests (`ModelProofsTest`); M2, when `step` ships, decides how they gate app builds.
12. **M1b changes no production Swift** (`Sources/`), and the core's bindings stay byte-identical.

## Global Constraints

- Lean v4.34.1 for everything that runs Lean (`lean-toolchain`, `MODULE.bazel`); elan's default is never used.
- `SyncCore/` modules follow the linked-module rules: total functions only (no `partial`; `termination_by` where
  recursion is not structural), no `IO`, no `Float`, no module `initialize`, no `sorry`, imports only `Init`,
  `Std.Data.HashMap*`, `Std.Data.HashSet*` and `SyncCore` (enforced by `lean_build.py`). They are compiled into `SyncCoreC`, unreferenced by the exports.
- `Model/` is never linked into the app (testonly targets only); it follows the same rules and may import `SyncCore`.
- Proof-friendly code: small named functions, structures with named fields for results (no tuple-destructuring
  `let`), `List` in the model's state.
- Proofs use only `propext`, `Classical.choice`, `Quot.sound` (`Tools/AxiomCheck.lean`). No `native_decide` (it adds
  `Lean.ofReduceBool`), no `sorry` except in a liveness theorem listed in `Proofs/Trailing.txt`.
- The core's generated bindings (`SyncCoreBindings.{h,c,swift}`, `SyncCoreExport.lean`) and `Budget/probe.c` stay
  byte-identical; nothing is added to `Bindings/Spec.lean`.
- Behaviour is today's (the map's sections and invariants); a deviation is a ruling in the ledger with its cost.
- `TelegramCore` never imports UIKit; no external download is added.
- Commit trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; commit, never push (owner decision 6);
  the executor runs Bazel, subagents never do.

## Review Focus

1. **A duplicate or late push of an entry a difference already covered**, arriving during the chain: it must be
   `alreadyApplied` after the chain (no state write, no request), keeping a web-page update. Pinned: Task 2
   `sliceRunsBeforeGroupsPushedMidPoll`, `latePushIsAlreadyApplied`.
2. **A kill between a commit and its result**: the store has moved and the core is gone; the new core polls from the
   store's state and the old result never reaches it. Pinned: Task 3 `killAfterCommitRelaunchesFromStore`.
3. **An input for a token the core no longer waits for** (after a restart, a retry or a kill): no effect, no change.
   Pinned: Task 2 `unknownTokenIsIgnored` and `step_ignores_unknown_token`.
4. **A message created and deleted inside one difference, or created in one slice and deleted in the next** (a
   deletion of a message the store never had). Pinned: Task 3 `createdAndDeletedAcrossSlices`, Task 6
   `difference_agrees`.
5. **Many transient failures in a row**: the backoff stays at 5000 ms from the 25th and never stops. Pinned: Task 2
   `transientFailuresBackOff`.

---

## Before Task 1

Master was taken in at the phase start (owner decision 6): `6f7de4fd18` merges origin/master `6cb0fb1940`, cleanly.
That tree does not build for iOS: master's `cd2cb03e7f` ("macOS layer 233") has a capture Swift 6.4 rejects in
`Stories.swift` and leaves WebUI's preview switches without the new `.widget` inline result. `8c96f7b74d` fixes both
on the branch (no behaviour change in the first; the second previews a widget as sending builds it); master itself
is the owner's. The verification matrix runs on `8c96f7b74d`. When it is green, copy
`build-input/lean-m0-release-sim.ipa` to `build-input/lean-m1b-baseline-release-sim.ipa` (Task 9 compares against it)
and ledger the matrix's counts.

## File Structure

Lean paths are under `submodules/TelegramCore/SyncCore/`.

| File | Responsibility |
|---|---|
| `SyncCore/Sequence.lean` (modify) | `Span` derives `DecidableEq, Repr, Inhabited` |
| `SyncCore/Types.lean` | typed ids, `AccountState`, `Token`, `SyncStatus`, `StateGuard`, `RequestError`, `MessageRecord`, `UpdateKind`, `UpdateRecord`, `UpdateGroup` |
| `SyncCore/Account/Boundary.lean` | `Request`, `Answer`, `WritePlan`, `CommitResult`, `Input`, `Effect`, `Policy` |
| `SyncCore/Account/Sequencing.lean` | `Sequenced`, `FollowUp`, `sequence` |
| `SyncCore/Account/Step.lean` | the machine: `Op`, `Running`, `AfterCommit`, `Entry`, `State`, `Stepped`, `initial`, `start`, `step` |
| `SyncCore/Tests/SequencingTests.lean`, `SyncCore/Tests/AccountTests.lean` | `#guard` tests |
| `Proofs/Account/Step.lean` | `step`'s structural lemmas |
| `Model/Server.lean`, `Model/Answers.lean` (modify) | `Server.messagesOf`; two docstrings (M1a follow-ups) |
| `Model/Translate.lean` | model values to the core's: peers, records, pushes, requests, answers |
| `Model/Store.lean` | `StoredMessage`, `Store`, `Store.apply`, `Store.commit` |
| `Model/World.lean` | `Mutation`, `World`, `Step`, `QuiescentStep`, `Reachable`, `ServerReachable`, `Agrees`, `Synced`, `Terminal`, `QuiescentRun`, `World.bound`, their `Bool` checks |
| `Model/Run.lean` | `Rng` (SplitMix64), `World.randomStep`, `World.quiesce`, `WorldRunSummary`, `worldRun` |
| `Model/Tests/StoreTests.lean`, `Model/Tests/WorldTests.lean` | `#guard` tests |
| `Bindings/ModelSpec.lean` (modify) | exports `worldRun` |
| `Proofs/World/ServerLaws.lean`, `Proofs/World/Commit.lean`, `Proofs/World/Invariant.lean`, `Proofs/World/Safety.lean`, `Proofs/World/Liveness.lean` | the theorems |
| `BUILD`, `lakefile.lean`, `generate-swiftpm.sh` (modify) | targets and roots |
| `submodules/TelegramCore/Tests/SyncCore/WorldRunTests.swift` | long world runs |
| `docs/superpowers/plans/2026-10-26-lean-sync-core-m1b/run-world.sh` | long runs in chunks |
| `SyncCore/CLAUDE.md` (modify) | the account core, the world, the theorems |

Commands below run from the worktree root; `BAZEL=build-input/bazel-9.2.0-darwin-arm64`. For editing, `lake build`
and `lake env lean <file>` in `submodules/TelegramCore/SyncCore/` are faster; every Expected below is Bazel's.

---

### Task 1: The core's vocabulary and push sequencing

**Files:**
- Modify: `SyncCore/Sequence.lean`, `BUILD` (`SyncCoreLean` srcs; new `SyncCoreLeanTestsLean`, `SyncCoreLeanTests`),
  `lakefile.lean` (`SyncCore` roots; new `lean_lib SyncCoreTests`)
- Create: `SyncCore/Types.lean`, `SyncCore/Account/Boundary.lean`, `SyncCore/Account/Sequencing.lean`,
  `SyncCore/Tests/SequencingTests.lean`

**Interfaces:**
- Produces (namespace `SyncCore`; every type derives `DecidableEq, Repr, Inhabited`, given those of `H`):

```lean
structure UserId where id : Nat
structure ChatId where id : Nat
structure ChannelId where id : Nat
inductive PeerId where | user (id : UserId) | chat (id : ChatId) | channel (id : ChannelId)
structure MessageId where peer : PeerId; id : Nat
structure AccountState where pts : Nat; qts : Nat; date : Nat; seq : Nat
structure Token where n : Nat
inductive SyncStatus where | catchingUp | idle
/-- What a write plan was decided against (`ReplayRejection.verify`): nothing, no stored state, or this one. -/
inductive StateGuard where | unguarded | noState | state (s : AccountState)
inductive RequestError where | transient | floodWait (seconds : Nat) | definite (code : Nat) (description : String)
structure MessageRecord (H : Type) where key : MessageId; date : Nat; editDate : Option Nat; content : H
inductive UpdateKind (H : Type) where
  | newMessage (message : MessageRecord H) | edit (message : MessageRecord H)
  | delete (ids : Array Nat)   -- account-wide ids: updateDeleteMessages names no chat
  | webPage                    -- collected even when its pts span is already applied
  | other
structure UpdateRecord (H : Type) where span : Option Span; kind : UpdateKind H; content : H
inductive UpdateGroup (H : Type) where   -- `UpdateGroup.swift`'s account cases
  | withPts (updates : Array (UpdateRecord H)) | withQts (updates : Array (UpdateRecord H))
  | withSeq (updates : Array (UpdateRecord H)) (span : Span) (date : Nat)
  | withDate (updates : Array (UpdateRecord H)) (date : Nat)
  | reset | updatePts (span : Span)
```

  Namespace `SyncCore.Account` (`Boundary`):

```lean
inductive Request where | getState | getDifference (state : AccountState)  -- sent with its pts, qts and date; the plan's guard
inductive Answer (H : Type) where
  | state (state : AccountState)
  | differenceEmpty (date seq : Nat)
  | difference (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState)
  | differenceSlice (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState)
  | failed (error : RequestError)
/-- One transaction: store `messages`, interpret `updates` in order, then write `state` (invariant 18). -/
structure WritePlan (H : Type) where
  guard : StateGuard; messages : Array (MessageRecord H); updates : Array (UpdateRecord H)
  state : Option AccountState
inductive CommitResult (H : Type) where | applied (events : Option H) | rejected (found : Option AccountState)
inductive Input (H : Type) where
  | launched (stored : Option AccountState) | pushed (groups : Array (UpdateGroup H))
  | answered (token : Token) (answer : Answer H) | committed (token : Token) (result : CommitResult H)
  | timerFired (token : Token)
inductive Effect (H : Type) where
  | send (token : Token) (request : Request) | commit (token : Token) (plan : WritePlan H)
  | startTimer (token : Token) (millis : Nat) | dispatch (events : Array H) | status (status : SyncStatus)
structure Policy where gapWaitMillis : Nat := 2000
```

  `Sequencing`: `inductive FollowUp | apply | awaitGap | poll`;
  `structure Sequenced (H) where updates : Array (UpdateRecord H); state : AccountState; advanced : Bool;
  missingUpdates : Bool; hadReset : Bool`; `def sequence (state : AccountState) (groups : Array (UpdateGroup H)) :
  Sequenced H`; `def Sequenced.followUp (s : Sequenced H) : FollowUp` (poll if `hadReset`, else awaitGap if
  `missingUpdates`, else apply: invariant 24 without discard).

`sequence` is `finalStateWithUpdateGroups`' sequencing (`SyncSequencing.swift`, map "Interpretation and sequencing"):
the pts spans of every `withPts` record that has a span and every `updatePts` (a span without an update), stably sorted
by `last`, classified against the running pts with `classify`; then the `withQts` records' spans against qts; then the
`withSeq` groups by `last` against seq (an applied one also sets `date`); `afterHole` is per kind. An applied span
collects its update and advances its component; an already-applied `webPage` record is collected; a gap sets
`missingUpdates`. Then the `withDate` groups' updates, groups stably sorted by date. `advanced` is whether any span
applied (the plan then writes and guards the state).

- [ ] **Step 1: The failing tests.** `SyncCore/Tests/SequencingTests.lean` (module `SyncCore.Tests.SequencingTests`),
  with `H := Nat`, `s0 := { pts := 10, qts := 5, date := 100, seq := 3 }`, `p e c` a `newMessage` record with span
  `⟨e, c⟩`, `w e` a `webPage` record with span `⟨e, 1⟩`, `q e` a qts record with span `⟨e, 1⟩`, `o n`/`d n` span-less
  `other` records:
  - `outOfOrderInOneBatch`: `#[.withPts #[p 12 1, p 11 1]]` → updates `[p 11 1, p 12 1]`, pts 12, advanced, not missing.
  - `duplicateIsAlreadyApplied`: `#[.withPts #[p 11 1], .withPts #[p 11 1]]` → one update, pts 11.
  - `gapStopsLaterSpans`: `#[.withPts #[p 11 1, p 13 1, p 14 1]]` → `[p 11 1]`, pts 11, missing; `#[.withPts #[p 12 1]]`
    → `[]`, not advanced, missing.
  - `alreadyAppliedWebPageKept`: `#[.withPts #[w 9]]` → `[w 9]`, not advanced, not missing; `p 9 1` → `[]`.
  - `updatePtsSpan`: `#[.updatePts ⟨12, 2⟩]` → `[]`, pts 12, advanced.
  - `qtsSpans`: `#[.withQts #[q 6]]` → qts 6; `#[.withQts #[q 7]]` → missing.
  - `seqContainers` (`SeqContainerEdgeTests`): `.withSeq #[o 1] ⟨5, 2⟩ 777` (seq 4…5) applies: seq 5, date 777;
    `⟨5, 3⟩` (3…5, overlapping) and `⟨5, 6⟩` (`seqStart` 0) are gaps; `⟨3, 1⟩` is already applied.
  - `dateGroupsByDate`: `#[.withDate #[d 50] 50, .withDate #[d 40] 40]` → `[d 40, d 50]`, state unchanged.
  - `kindsInOrder`: `#[.withDate #[d 1] 60, .withSeq #[o 1] ⟨4, 1⟩ 70, .withQts #[q 6], .withPts #[p 11 1]]` →
    `[p 11 1, q 6, o 1, d 1]`, state `{ pts := 11, qts := 6, date := 70, seq := 4 }`.
  - `equalEndsKeepArrival` (a stable sort): `#[.withPts #[p 11 1, w 11]]` → `[p 11 1, w 11]` (the web page is already
    applied and kept); `#[.withPts #[w 11, p 11 1]]` → `[w 11]`.
  - `resetAndFollowUp` (`testFollowUpForEveryFlagCombination` without discard): `#[.reset]` → `hadReset`, follow-up
    poll; reset and a gap → poll; a gap alone → awaitGap; neither → apply.

  Add the targets now, so the test can fail on what is missing: `SyncCoreLeanTestsLean` (testonly, `emit_c = False`,
  deps `:SyncCoreLean`, srcs the test file) and `build_test SyncCoreLeanTests`; the lakefile's `lean_lib SyncCoreTests`.
- [ ] **Step 2: Run it.** `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreLeanTests`.
  Expected: FAIL, unknown module `SyncCore.Types`.
- [ ] **Step 3: Implement** `Types.lean`, `Account/Boundary.lean`, `Account/Sequencing.lean` and add `Span`'s deriving;
  `SyncCoreLean` srcs in import order, and the lakefile's `SyncCore` roots.
- [ ] **Step 4: Run it.** Same command. Expected: PASS.
- [ ] **Step 5: The bindings did not move.** Build `//submodules/TelegramCore/SyncCore:SyncCoreBindings` and
  `cmp` its four outputs with copies taken before Step 3. Expected: identical.
- [ ] **Step 6: Commit** `Lean sync core: typed ids, the account boundary, push sequencing`.

### Task 2: The account machine

**Files:**
- Create: `SyncCore/Account/Step.lean`, `SyncCore/Tests/AccountTests.lean`, `Proofs/Account/Step.lean`
- Modify: `SyncCore/Account/Boundary.lean` (`Effect.token? : Effect H → Option Token`), `BUILD` (`SyncCoreLean`,
  `SyncCoreLeanTestsLean`, `SyncCoreProofsCheck` srcs), `lakefile.lean`

**Interfaces:**
- Consumes: Task 1's types, `sequence`, `Sequenced.followUp`.
- Produces (namespace `SyncCore.Account`):

```lean
inductive Op (H : Type) where
  | fetchDifference (events : Array H)            -- a poll; the events its chain has gathered
  | batchUpdates (groups : Array (UpdateGroup H)) -- absorbs pushes until its 0 ms timer fires
  | gapWait
  | processBatch (groups : Array (UpdateGroup H))
inductive AfterCommit (H : Type) where
  | batch (followUp : FollowUp) (state : Option AccountState)
  | difference (isSlice : Bool) (events : Array H) (state : AccountState)
  | getState (state : AccountState)
inductive Running (H : Type) where
  | timer (token : Token) | request (token : Token) (request : Request) (failures : Nat)
  | retry (token : Token) (request : Request) (failures : Nat) | commit (token : Token) (after : AfterCommit H)
structure Entry (H : Type) where op : Op H; running : Option (Running H)
structure State (H : Type) where
  policy : Policy; stored : Option AccountState; queue : List (Entry H); status : SyncStatus; nextToken : Nat
structure Stepped (H : Type) where state : State H; effects : Array (Effect H)
def initial (policy : Policy) : State H          -- stored none, queue [], status catchingUp, nextToken 0
def State.start (s : State H) : Stepped H        -- startFirstOperation
def State.step (s : State H) (input : Input H) : Stepped H
def State.awaits (s : State H) (t : Token) : Bool -- the head is running and waits for `t`
def retryDelay (failures : Nat) : Nat := min 5000 (200 * failures)
def batchPlan (stored : AccountState) (groups : Array (UpdateGroup H)) : WritePlan H  -- from `sequence`
def differencePlan (basis : AccountState) (answer : Answer H) : Option (WritePlan H)  -- some for the three difference kinds
```

The rules (the map's runners and `StateOperationQueue` placement, for the account kinds). Tokens come from `nextToken`
in the order effects are emitted. `replace(op)` keeps the running head and queued `processBatch`es, then `op`, and drops
queued `fetchDifference`, `batchUpdates` and `gapWait` (`replace(with:nextId:)`). `finish(events)` (`finishPollCycle`)
emits `dispatch events` when non-empty, then `status idle`, and sets the status.

| Input or start | Does |
|---|---|
| start, head `fetchDifference` | `status catchingUp` if idle; stored none → `send getState`, else `send (getDifference stored)` |
| start, head `batchUpdates` / `gapWait` | `startTimer t 0` / `startTimer t policy.gapWaitMillis` |
| start, head `processBatch groups` | stored none → `replace(fetchDifference #[])` (unreachable in worlds); else `commit t (batchPlan stored groups)`: guard `.state stored` if `advanced` else `.unguarded`, `messages #[]`, the sequenced updates, `state` the sequenced state if `advanced` |
| `launched stored` | stored := it; `replace(fetchDifference #[])`; start |
| `pushed groups` | last entry `batchUpdates` (running or not) → append to it; last `gapWait` → drop (Q5); else append `batchUpdates groups`; start |
| `timerFired t`, head waits | `batchUpdates` → pop, `processBatch` at the head, start; `gapWait` → pop, `replace(fetchDifference #[])`, start; `retry` → resend the request with a new token |
| `answered t a`, `getDifference s` | `failed (definite 406 "AUTH_KEY_DUPLICATED")` → pop, `finish events`, start; other `failed` (or an answer of another kind) → `startTimer t' (retryDelay (n+1))`, `retry`; a difference kind → `commit t' (differencePlan s a)`: `differenceEmpty date seq` → `{ guard := .state s, messages := #[], updates := #[], state := some { s with date, seq } }`, `difference`/`differenceSlice` → its messages, updates and state, guard `.state s` |
| `answered t a`, getState | `state st` → commit `{ guard := .noState, messages := #[], updates := #[], state := some st }`; anything else → retry |
| `committed t (applied ev)` | stored := the plan's state if any; pop; batch: `dispatch #[ev]` if some, then apply → start, awaitGap → append `gapWait`, start, poll → `replace(fetchDifference #[])`, start; difference: events ++ ev; slice → `fetchDifference events` at the head (before queued pushes, invariant 11's placement), start; final → `finish events`, start; getState → `replace(fetchDifference #[])`, start |
| `committed t (rejected found)` | stored := found; pop; difference → `dispatch events` if non-empty; `replace(fetchDifference #[])`; start |
| any input whose token the head does not wait for | nothing (`{ state := s, effects := #[] }`) |

- [ ] **Step 1: The failing tests.** `SyncCore/Tests/AccountTests.lean`, `H := Nat`, `s10 := { pts := 10, qts := 0,
  date := 100, seq := 1 }`, `s' := { s10 with date := 105, seq := 2 }`, `s11 := { s' with pts := 11 }`, `feed : State Nat → List (Input Nat) →
  Stepped Nat` (effects concatenated), `t n := ⟨n⟩`, `u e` a `newMessage` record with span `⟨e, 1⟩`. Each test lists the
  effects of its last input unless it says otherwise:
  - `launchPollsOnce`: `launched (some s10)` → `#[send (t 0) (getDifference s10)]`.
  - `emptyDifferenceEndsTheCycle`: then `answered (t 0) (differenceEmpty 105 2)` → `#[commit (t 1) { guard := .state
    s10, messages := #[], updates := #[], state := some s' }]`; then `committed (t 1) (applied none)` → `#[status idle]`.
  - `sliceChainContinuesFromIntermediateState` (`s30`/`s40`: pts 30/40, date 120): slice to `s30` → commit `t 1`;
    `committed (t 1) (applied (some 7))` → `#[send (t 2) (getDifference s30)]`; difference to `s40`, `committed
    (t 3) (applied (some 8))` → `#[dispatch #[7, 8], status idle]`.
  - `sliceRunsBeforeGroupsPushedMidPoll`: a push `#[.withPts #[u 31]]` while `t 0` is out → no effect; the slice's
    commit result → `#[send (t 2) …]`; the final commit result → `#[status idle, startTimer (t 4) 0]`;
    `timerFired (t 4)` → `#[commit (t 5) { guard := .unguarded, messages := #[], updates := #[], state := none }]`.
  - `latePushIsAlreadyApplied`: as above with a web-page record at 31 → the batch plan's updates are `#[w 31]`.
  - `inOrderPushAppliesWithoutRequests` (from idle at `s'`): push `u 11` → `#[startTimer (t 2) 0]`; fire →
    `#[commit (t 3) { guard := .state s', messages := #[], updates := #[u 11], state := some s11 }]`; `applied (some
    9)` → `#[dispatch #[9]]`; no `send` in the run.
  - `holeAppliesPrefixThenPollsAfterGapWait`: push `#[.withPts #[u 11, u 13]]`, fire, `applied none` →
    `#[startTimer (t 4) 2000]`; `timerFired (t 4)` → `#[status catchingUp, send (t 5) (getDifference s11)]`.
  - `groupsArrivingDuringGapWaitAreDropped`: a push `u 12` during the wait → no effect, and the state equals the one
    before it.
  - `resetGroupPollsAfterTheBatch` (`testResetInBatchCommitsAndDeliversEvents`): push `#[.reset, .withPts #[u 11]]`,
    fire, `applied (some 9)` → `#[dispatch #[9], status catchingUp, send (t 4) (getDifference s11)]`.
  - `rejectedBatchPolls`: `rejected (some s20)` (`s20 := { pts := 20, qts := 0, date := 110, seq := 2 }`) →
    `#[status catchingUp, send (t 4) (getDifference s20)]`.
  - `stateChangedMeanwhileRestarts`: a difference commit `rejected (some s20)` → `#[send (t 2) (getDifference s20)]`;
    after a slice with events `7`, the rejection → `#[dispatch #[7], send (t 4) (getDifference s20)]`.
  - `authKeyDuplicatedEndsTheCycle`: `failed (definite 406 "AUTH_KEY_DUPLICATED")` → `#[status idle]`, queue empty.
  - `transientFailuresBackOff`: 26 failures, each followed by its timer → the timers' millis are `[200, 400, …, 4800,
    5000, 5000]` and each fire resends `getDifference s10` with a new token; `floodWait 30` and `definite 500
    "X"` back off the same way.
  - `unknownTokenIsIgnored`: `answered (t 9) …`, `committed (t 9) …`, `timerFired (t 9)` → no effects, state unchanged.
  - `noInnerStateBootstrapsWithGetState`: `launched none` → `#[send (t 0) getState]`; `state s10` → `#[commit (t 1)
    { guard := .noState, messages := #[], updates := #[], state := some s10 }]`; `applied none` → `#[send (t 2)
    (getDifference s10)]`.
  - `relaunchKeepsTheRunningCommit`: `launched (some s')` while a batch commit is out → no effect; its result →
    `#[status catchingUp, send (t 4) (getDifference s11)]`.
- [ ] **Step 2: Run it.** `$BAZEL test //submodules/TelegramCore/SyncCore:SyncCoreLeanTests`. Expected: FAIL,
  unknown `SyncCore.Account.Step`.
- [ ] **Step 3: Implement** `Account/Step.lean`: one named function per row above.
- [ ] **Step 4: Run it.** Expected: PASS.
- [ ] **Step 5: The structural lemmas (failing).** `Proofs/Account/Step.lean`:

```lean
/-- Only the head ever runs (invariant 1). -/
def State.WellFormed (s : State H) : Prop := ∀ e ∈ s.queue.drop 1, e.running = none
theorem step_wellFormed (s : State H) (i : Input H) : s.WellFormed → (s.step i).state.WellFormed
theorem step_ignores_unknown_token (s : State H) (t : Token) (h : s.awaits t = false) :
    (∀ a, s.step (.answered t a) = { state := s, effects := #[] }) ∧
    (∀ r, s.step (.committed t r) = { state := s, effects := #[] }) ∧ s.step (.timerFired t) = { state := s, effects := #[] }
/-- Every token an effect carries is fresh: at least the state's `nextToken`, below the new one. -/
theorem step_tokens_fresh (s : State H) (i : Input H) : ∀ e ∈ (s.step i).effects, ∀ t, e.token? = some t →
    s.nextToken ≤ t.n ∧ t.n < (s.step i).state.nextToken
```

  (`Effect.token?` in `Boundary`.) Write them with `sorry`, add the file to `SyncCoreProofsCheck`, build it.
  Expected: FAIL, AxiomCheck names the three theorems (`sorryAx`).
- [ ] **Step 6: Prove them.** Build `SyncCoreProofsCheck`. Expected: PASS.
- [ ] **Step 7: Commit** `Lean sync core: the account machine`.

### Task 3: The store and the world

**Files:**
- Create: `Model/Translate.lean`, `Model/Store.lean`, `Model/World.lean`, `Model/Run.lean`,
  `Model/Tests/StoreTests.lean`, `Model/Tests/WorldTests.lean`
- Modify: `BUILD` (`SyncModelLean` srcs, deps `:SyncCoreLean`; `ModelLeanTestsLean` srcs), `lakefile.lean`

**Interfaces:**
- Consumes: M1a's `Model.Server`, `Server.answer`, `Limits`; Tasks 1–2.
- Produces (namespace `Model`):
  - `Translate`: `Peer.toPeerId` (`selfUser` ↦ `.user ⟨accountId⟩`), `WireMessage.record : WireMessage →
    MessageRecord Unit`, `LogEntry.group : LogEntry → UpdateGroup Unit` (a `withPts` of the entry's update, span `⟨pts,
    ptsCount⟩`), `WireUpdate.record`, `Account.Request.wire : Request → WireRequest` (`getDifference s.pts none none
    s.date s.qts`), `WireAnswer.toAnswer : WireAnswer → Option (Account.Answer Unit)` (none for the kinds the account domain does
    not ask for).
  - `Store`: `structure StoredMessage where peer : PeerId; date : Nat; editDate : Option Nat`,
    `StoredMessage.ofMessage`, `structure Store where state : Option AccountState; messages : List (Nat ×
    StoredMessage)`, `Store.message`, `Store.pts` (0 without a state), `Store.apply (plan : WritePlan H) : Store`
    (store each message; then each update in order: a new message is stored, an edit replaces a stored message only,
    a delete erases its ids, the rest do nothing; then the state if any), `Store.commit (plan : WritePlan Unit) :
    Store × CommitResult Unit` (a guard the store does not satisfy → unchanged and `rejected store.state`; else
    `apply`, `applied (some ())` if the plan has a message or an update, else `applied none`),
    `Server.record (server) (id) : Option StoredMessage := (server.accountMessage? id).map StoredMessage.ofMessage`.
  - `World`:

```lean
inductive Mutation where
  | receive (chat : Peer) (fromUser : Option Nat) | sendFromOtherDevice (chat : Peer) | edit (chat : Peer) (id : Nat)
  | delete (chat : Peer) (ids : Array Nat) | clearHistory (chat : Peer) | holdClock (holds : Bool)
def Server.mutate (server : Server) : Mutation → Server × Option LogEntry
structure World where
  limits : Limits; policy : Account.Policy; server : Server; store : Store
  core : Option (Account.State Unit)
  effects : List (Account.Effect Unit)     -- emitted, not performed
  requests : List (Token × Account.Request)  -- sent, not answered
  inbox : List (Account.Input Unit)        -- answers, commit results and timer fires on their way to the core
  timers : List Token; pushes : List (Array (UpdateGroup Unit)); owedResets : Nat
def World.initial (shape : Shape) (baseDate : Nat) (limits : Limits) (policy : Account.Policy) : World
inductive Step : World → World → Prop   -- one constructor per transition:
  -- mutate m (its entry, if any, becomes a push in flight); duplicatePush i; dropPush i (owedResets + 1);
  -- deliverPush i / deliverReset (core launched; `pushed`, the latter `#[.reset]`); perform i (send → requests,
  -- commit → Store.commit and `committed` into the inbox, startTimer → timers, dispatch/status → nothing);
  -- answer i (Server.answer, the answer into the inbox); fail i (`failed .transient` into the inbox);
  -- deliver i (an inbox input to the core); fire i (a timer's `timerFired` into the inbox);
  -- kill (core, effects, requests, inbox, timers, pushes, owedResets cleared); launch (core none: `initial`, `launched`)
inductive QuiescentStep : World → World → Prop  -- deliverPush, deliverReset, perform, answer, deliver, fire, launch
inductive ServerReachable (shape : Shape) : Server → Prop
  | make (d : Nat) : ServerReachable shape (Server.make shape d)
  | mutate (m : Mutation) : ServerReachable shape s → ServerReachable shape (s.mutate m).1
inductive Reachable : World → Prop
  | initial : shape.channels = [] → 0 < limits.differenceSlice → Reachable (World.initial shape baseDate limits policy)
  | step : Reachable w → Step w w' → Reachable w'
def LogEntry.touches (e : LogEntry) (id : Nat) : Bool   -- creates, edits or deletes it
def LogEntry.creates (e : LogEntry) (id : Nat) : Bool
def LogEntry.deletes (e : LogEntry) (id : Nat) : Bool
def Agrees (store : Store) (server : Server) : Prop :=
  store.state.isSome ∧
  (∀ id, (∀ e ∈ server.accountLog, store.pts < e.pts → e.touches id = false) → store.message id = server.record id) ∧
  (∀ id, (server.record id).isSome → (∃ e ∈ server.accountLog, e.pts ≤ store.pts ∧ e.creates id = true) →
    (store.message id).isSome)
def Synced (w : World) : Prop := w.store.state.map (·.pts) = some w.server.pts ∧ ∀ id, w.store.message id = w.server.record id
def Terminal (w : World) : Prop := ∀ w', ¬ QuiescentStep w w'
inductive QuiescentRun : World → Nat → World → Prop
  | refl (w) : QuiescentRun w 0 w
  | step : QuiescentStep w w₁ → QuiescentRun w₁ n w₂ → QuiescentRun w (n + 1) w₂
def World.bound (w : World) : Nat
def agreesB (store : Store) (server : Server) : Bool    -- Agrees over every id stored or touched by the log
def World.syncedB (w : World) : Bool
```

  `World.bound` starts as `16 * (work + 1) * (w.server.pts - w.store.pts + 2)`, `work` the count of pushes, owed
  resets, effects, requests, inbox inputs, timers and queue entries; Task 8 may change it (a ruling).
  - `Run`: `structure Rng where state : UInt64`, `Rng.next` (SplitMix64: add `0x9E3779B97F4A7C15`; mix with shifts 30,
    27, 31 and multipliers `0xBF58476D1CE4E5B9`, `0x94D049BB133111EB`), `Rng.below (n : Nat)`;
    `World.randomStep (w : World) (rng : Rng) : World × Rng × Nat` (an enabled `Step`, its kind's index; every kind has a
    non-zero weight while enabled; mutations pick chats of the shape and existing ids); `World.quiesce (w) (fuel) :
    World × Nat` (the first enabled quiescent step in the order perform, deliver, answer, fire, deliverPush,
    deliverReset, launch, until none or fuel ends); `structure WorldRunSummary where seed steps quiescentSteps bound
    requests : Nat; agreedEveryStep ptsNeverDecreased synced : Bool; kindCounts : Array Nat`; `worldRun (seed steps :
    Nat) (shape : Shape) (limits : Limits) : WorldRunSummary` (`initial`, `steps` random steps checking `agreesB` and the
    stored pts after each, then `quiesce` with fuel `bound`).
  - `Shape.oneChat := { users := #[201], basicGroups := #[], broadcastChannels := #[], megagroups := #[],
    groupMembers := #[] }`, `Shape.account := { users := #[201, 202], basicGroups := #[801], broadcastChannels := #[],
    megagroups := #[], groupMembers := #[201, 202] }`, `Limits.small := { differenceSlice := 2,
    channelDifferenceTooLong := 5, channelTooLongMessages := 2 }`.

- [ ] **Step 1: The failing tests.**
  - `StoreTests`: `commitAppliesInOrder` (a store at `s10` holding message 1; plan `{ guard := .state s10, messages :=
    #[r 2], updates := #[edit (r' 1), delete #[2]], state := some s12 }` → message 1 is `r' 1`, 2 is gone, state `s12`,
    `applied (some ())`); `editOfAnAbsentMessageStoresNothing`; `guardRejects` (`.state s9` and `.noState` against a
    store at `s10` → `rejected (some s10)`, store unchanged; `.unguarded` applies); `emptyPlanHasNoEvents`.
  - `WorldTests`: `translation` (each `Peer` case; `Server.record` equals the stored form of `WireMessage.record` of the
    same message); `launchThenQuiesceSyncs` (one chat, three messages with their pushes dropped, then `quiesce` →
    `syncedB`, within `bound`); `killAfterCommitRelaunchesFromStore` (a push applied by a performed commit, kill before
    the result is delivered, launch → the first request is getDifference from the store's new pts, and the world
    syncs); `createdAndDeletedAcrossSlices` (limits with `differenceSlice := 1`; receive 1, receive 2, delete `#[1]`,
    pushes dropped; launch and quiesce → the requests are getDifference from pts 1, 2, 3; message 1 is never stored;
    synced); `seededRuns` (seeds 1–20, 150 steps, `Shape.oneChat` and `Shape.account`, `Limits.standard` and
    `Limits.small`: `agreedEveryStep`, `ptsNeverDecreased`, `synced`, `quiescentSteps ≤ bound`); `everyKindOccurs`
    (summed `kindCounts` of those runs: every entry positive).
- [ ] **Step 2: Run it.** `$BAZEL test //submodules/TelegramCore/SyncCore:ModelLeanTests`. Expected: FAIL, unknown
  `Model.Store`.
- [ ] **Step 3: Implement** the four modules.
- [ ] **Step 4: Run it.** Expected: PASS. Ledger how long the `#guard` runs take; if over 2 minutes, lower the seeds
  (Task 4 runs the many seeds, compiled).
- [ ] **Step 5: The tests bite.** Two mutants, one at a time, each reverted after: the batch follow-up `awaitGap` doing
  nothing (Expected: `seededRuns` fails on `synced`, through a reordered push that leaves a gap; a dropped push owes a
  reset, which polls anyway), and the difference plan without its `updates` (Expected: fails on
  `agreedEveryStep`). Ledger both.
- [ ] **Step 6: Commit** `Lean sync core model: the store and the world`.

### Task 4: World runs in TelegramCoreTests

**Files:**
- Modify: `Bindings/ModelSpec.lean` (`toSwift` `WorldRunSummary`; function `Model.worldRun`)
- Create: `submodules/TelegramCore/Tests/SyncCore/WorldRunTests.swift`,
  `docs/superpowers/plans/2026-10-26-lean-sync-core-m1b/run-world.sh`

**Interfaces:**
- Consumes: Task 3's `worldRun`, `Shape.oneChat`, `Shape.account`, `Limits.small`; the model bindings of M1a
  (`syncModel…`, `LeanSyncModel.ensureInitialized()`).
- Produces: `syncModelWorldRun(seed:steps:shape:limits:) -> SyncModelWorldRunSummary` (the generator's naming).

- [ ] **Step 1: The failing test.** `WorldRunTests`: `testWorldRunsAgreeAndSync` (seeds 1–200 × {one chat, account} ×
  {standard, small}, 300 steps: `agreedEveryStep`, `ptsNeverDecreased`, `synced`, `quiescentSteps <= bound`, failing
  with the seed and configuration); `testWorldRunsLong` (`WORLD_SEEDS=first-last`, `WORLD_SHAPE`, `WORLD_LIMITS`,
  `WORLD_STEPS`; skipped without them; prints `WORLD summary seeds: N, ok: M`).
- [ ] **Step 2: Run it.** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Expected:
  FAIL to compile, `syncModelWorldRun` not found.
- [ ] **Step 3: Implement** the spec additions and `run-world.sh` (as `run-model-diff.sh`: chunks of 1000 seeds,
  the in-process summary is the result).
  Start-up order can bite here: the model's initializer now reaches the core's account modules, whose C calls the
  shaken standard-library start-up, after the model has run the full one (M1a ran them the other way round). If
  `LeanSyncModel.ensureInitialized()` traps, fix the order of the two start-ups, not the module structure.
- [ ] **Step 4: Run it.** Same command. Expected: PASS, the suite's count up by 2 (one skipped more); no other change.
- [ ] **Step 5: Commit** `Lean sync core model: world runs in TelegramCoreTests`.

### Task 5: The server's laws

**Files:**
- Modify: `Model/Server.lean` (`Server.messagesOf : Server → Peer → List Message`; `existing` as its `toArray`; a
  comment that `historyClearIds` is kept for the M5 oracle), `Model/Answers.lean` (docstring: a channel difference
  below the channel's pts with an empty log answers `channelDifference 0 true [] []` where the truth server traps;
  decided in M3), `BUILD` (new testonly `lean_proof_check ModelProofsCheck`, deps `:SyncModelLean`, srcs
  `Proofs/Account/Step.lean` and `Proofs/World/*.lean` in import order; `build_test ModelProofsTest`), `lakefile.lean`
- Create: `Proofs/World/ServerLaws.lean`

**Interfaces:**
- Consumes: `ServerReachable`, `Server.mutate`, `LogEntry.touches`/`creates`, `Server.record` (Task 3).
- Produces (namespace `Proofs`, every theorem for `shape.channels = []` and `ServerReachable shape s`):

```lean
inductive LogChain : Nat → List LogEntry → Nat → Prop   -- entries covering (from, to] in order
  | nil (p : Nat) : LogChain p [] p
  | cons : 0 < e.ptsCount → e.pts = p + e.ptsCount → LogChain e.pts rest q → LogChain p (e :: rest) q
def lastEffect (log : List LogEntry) (id : Nat) : Option StoredMessage   -- the last entry touching `id` decides
theorem log_chain : LogChain 1 s.accountLog s.pts
theorem record_lastEffect : s.record id = lastEffect s.accountLog id
theorem creation_first : s.accountLog = pre ++ e :: post → e.creates id → ∀ e' ∈ pre, e'.touches id = false
theorem deletion_last : s.accountLog = pre ++ e :: post → e.deletes id → ∀ e' ∈ post, e'.touches id = false
theorem touched_was_created : e ∈ s.accountLog → e.touches id → ∃ c ∈ s.accountLog, c.creates id ∧ c.pts ≤ e.pts
theorem account_answers_keep_server : (s.answer limits (Account.Request.wire r)).1 = s
theorem difference_not_too_long : ∀ p, ∀ x, s.difference limits p none ≠ .differenceTooLong x
theorem mutate_extends : ∃ more, (s.mutate m).1.accountLog = s.accountLog ++ more
```

- [ ] **Step 1: The statements, failing.** The helper and docstrings; `ServerLaws.lean` with every theorem `sorry`;
  `$BAZEL test //submodules/TelegramCore/SyncCore:ModelLeanTests //submodules/TelegramCore/SyncCore:ModelProofsTest`.
  Expected: ModelLeanTests PASS (no behaviour moved); ModelProofsTest FAIL naming the `sorry` theorems.
- [ ] **Step 2: Prove them** (per-mutation frame lemmas over `updateChat`, `append`, `takeId`; `messagesOf` for the
  list reasoning). Expected: both PASS.
- [ ] **Step 3: Commit** `Lean sync core proofs: the model server's laws`.

### Task 6: What a commit does to Agrees

**Files:**
- Create: `Proofs/World/Commit.lean`
- Modify: `BUILD` (`ModelProofsCheck` srcs)

**Interfaces:**
- Consumes: Task 5's laws, `Store.apply`, `sequence`, `Server.difference`, `WireAnswer.toAnswer`.
- Produces:

```lean
def Extends (s s' : Server) : Prop := ∃ more, s'.accountLog = s.accountLog ++ more
theorem agrees_extend : Agrees store s → s.pts ≤ s'.pts → Extends s s' → ServerReachable shape s' → Agrees store s'
/-- Genuine pushes: every group is `e.group` for some `e ∈ s.accountLog`, or `.reset` (an owed session reset). -/
def Genuine (s : Server) (groups : Array (UpdateGroup Unit)) : Prop
theorem batch_agrees : Agrees store s → store.state = some st → Genuine s groups →
    Agrees (store.apply (batchPlan st groups)) s ∧ store.pts ≤ (store.apply (batchPlan st groups)).pts
theorem difference_agrees : Agrees store s → store.state = some st → st.pts ≤ s.pts →
    (s.difference limits st.pts none).toAnswer = some a → differencePlan st a = some plan →
    Agrees (store.apply plan) s ∧ st.pts ≤ (store.apply plan).pts
theorem batch_deletes_only_gone : Genuine s groups → (store.message id).isSome →
    (store.apply (batchPlan st groups)).message id = none → s.record id = none
theorem difference_deletes_only_gone : (s.difference limits p none).toAnswer = some a → differencePlan st a = some plan →
    (store.message id).isSome → (store.apply plan).message id = none → s.record id = none
```

- [ ] **Step 1: The statements with `sorry`.** `$BAZEL test //submodules/TelegramCore/SyncCore:ModelProofsTest`.
  Expected: FAIL naming them.
- [ ] **Step 2: Prove them.** The difference case follows the entries of `(st.pts, P']` with `Gathered.ofEntries` and
  `record_lastEffect` at the answering server: an id created in the range and existing is in `newMessages`; an older
  id edited and existing gets every edit at its current version; a deleted one gets its delete; an id whose last touch
  is above `P'` is excused. Expected: PASS.
- [ ] **Step 3: Commit** `Lean sync core proofs: a commit keeps Agrees`.

### Task 7: The world invariant and the safety theorems

**Files:**
- Create: `Proofs/World/Invariant.lean`, `Proofs/World/Safety.lean`
- Modify: `BUILD`

**Interfaces:**
- Consumes: Tasks 2, 5, 6.
- Produces:

```lean
def Inv (w : World) : Prop      -- the clauses below
theorem inv_initial : shape.channels = [] → 0 < limits.differenceSlice → Inv (World.initial shape baseDate limits policy)
theorem inv_step : Inv w → Step w w' → Inv w'
theorem pts_monotone (h : Reachable w) (s : Step w w') : w.store.pts ≤ w'.store.pts
theorem agrees_always (h : Reachable w) : Agrees w.store w.server
theorem deletes_only_known (h : Reachable w) (s : Step w w') (id : Nat)
    (before : (w.store.message id).isSome) (after : w'.store.message id = none) : w'.server.record id = none
```

  `Inv`'s clauses (their Lean form is the builder's): the server is `ServerReachable` for a channel-free shape and
  `0 < limits.differenceSlice`; `Agrees w.store w.server`; the stored pts is at most the server's; every push in flight
  is `Genuine`; the core (when launched) is `WellFormed`, its `batchUpdates`/`processBatch` groups are `Genuine`, and
  its `stored` equals the store's state unless a commit of its own is outstanding (a `commit` effect not performed, or
  its `committed` in the inbox), at most one of which exists; an outstanding commit's plan is one `step` built from
  `stored` (`batchPlan` of genuine groups, `differencePlan` of an answer the server gave at a log extending the one at
  its request, or a getState plan); every request and inbox answer for the running head's token is for its request, and
  the answer is `toAnswer` of the server's answer at some `s₀` the current server `Extends`, with `s₀.pts` at least the
  request's pts; every token in effects, requests, inbox and timers is below `nextToken`; without a core, all of those
  are empty.

- [ ] **Step 1: The statements with `sorry`.** Expected: ModelProofsTest FAIL naming them.
- [ ] **Step 2: Prove them** (`inv_step` by cases on `Step`; the core's cases through `step`'s rows). Expected: PASS
  and no theorem of `Proofs.World.*` but Task 8's in AxiomCheck's failures. If a safety theorem cannot be closed, stop
  and report to the owner (safety may not trail, owner decision 4).
- [ ] **Step 3: Commit** `Lean sync core proofs: pts_monotone, agrees_always, deletes_only_known`.

### Task 8: Liveness

**Files:**
- Create: `Proofs/World/Liveness.lean`
- Modify: `BUILD`; `Proofs/Trailing.txt` only if a theorem trails; `Model/World.lean` if `bound` changes

**Interfaces:**
- Consumes: Task 7's `Inv`.
- Produces:

```lean
theorem synced_stable (h : Reachable w) (hs : Synced w) (s : QuiescentStep w w') : Synced w'
theorem terminal_synced (h : Reachable w) (t : Terminal w) : Synced w
theorem quiescent_bounded (h : Reachable w) (r : QuiescentRun w n w') : n ≤ w.bound
theorem synced_reachable (h : Reachable w) : ∃ n w', n ≤ w.bound ∧ QuiescentRun w n w' ∧ Synced w'
```

  `terminal_synced` needs a debt clause in the invariant: every log entry above the stored pts is covered by a push in
  flight, an owed reset, a group the core holds, a gap wait or poll queued or running whose request is not yet answered,
  or an answer in the inbox that reaches it; a terminal world has none of these, and its core waits for nothing (a
  running head's token is always in effects, requests, inbox or timers). `quiescent_bounded` is a measure that every
  quiescent step lowers: each kind of pending work weighted by the steps it can still cause, a poll chain by
  `server.pts - stored pts` (each slice raises the stored pts, `0 < differenceSlice`).

- [ ] **Step 1: The statements with `sorry`.** Expected: ModelProofsTest FAIL naming them.
- [ ] **Step 2: Prove them.** If `bound` must change, change `World.bound` and its tests together (a ruling). If a
  theorem does not close, list it and every lemma it leaves open in `Proofs/Trailing.txt`, and write its open gap in one
  line each for CLAUDE.md (Task 9) and the final report. Expected: ModelProofsTest PASS.
- [ ] **Step 3: Commit** `Lean sync core proofs: liveness for the account domain`.

### Task 9: Gates and notes

**Files:**
- Modify: `generate-swiftpm.sh` (its module lists gain `SyncCore/Types`, `SyncCore/Account/Boundary`,
  `SyncCore/Account/Sequencing`, `SyncCore/Account/Step` and `Proofs/Account/Step`), `SyncCore/CLAUDE.md`
- Memory: `project_lean_sync_core.md` (outside the repo)

- [ ] **Step 1: The matrix.** `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`. Expected:
  every step exit 0; TelegramCoreTests the baseline's count + 2, 0 failures; PostboxTests 236/0; host tests the
  baseline's + `SyncCoreLeanTests` and `ModelProofsTest`.
- [ ] **Step 2: Long runs.** `run-world.sh 1 5000` for {one chat, account} × {standard, small}; M1a's
  `run-model-diff.sh 1 1000` (the server model's helper change). Expected: every summary `ok` equal to its seeds.
- [ ] **Step 3: Size.** The stripped (`strip -x`) `TelegramCoreFramework` of the matrix's release .ipa against
  `lean-m1b-baseline-release-sim.ipa`'s, and `nm` of the unstripped one for `SyncCore_Account` and `l_Model`
  symbols. Expected: no such symbol kept; the size within a few KB (record the number).
- [ ] **Step 4: SwiftPM.** `bash submodules/TelegramCore/SyncCore/generate-swiftpm.sh`. Expected: exit 0.
- [ ] **Step 5: Notes.** `SyncCore/CLAUDE.md`: the layout rows (`SyncCore/Account/`, `SyncCore/Tests/`, `Model/` new
  files, `Proofs/World/`), the account machine and its rules' sources, `H`, the world and its assumptions (scope items
  6–8 above), the theorems and where each is checked, trailing gaps if any, the commands (`SyncCoreLeanTests`,
  `ModelProofsTest`, `run-world.sh`), and M1a's deferred notes (option element types need `Inhabited`;
  `run-model-diff.sh`'s last line can undercount). Update the project memory: M1b's state, its rulings' location, M2's
  inherited items (the reset with `pts_total_limit`, the extension policy and `extension_never_resets`, the generator's
  one-field rule and `H := Handle`, how world proofs gate app builds).
- [ ] **Step 6: Commit** `Lean sync core M1b: gates and notes`.
