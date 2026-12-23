# State Sync Stage 6 (Documentation) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 6 of the state-sync refactor, spec section 5 ("6."): `docs/state-sync.md` as the living map of state
sync (invariants, cost model; the audit stays as a dated record), a short CLAUDE.md section with the load-bearing rules
and a pointer, and the wording items parked by stages 3-5. No behaviour changes; Sources edits are comments only.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, section 5 and the Constraints.
**Inputs:** `docs/state-sync-audit-2026-10.md` (the dated map and its issue ids), `followups.md` ("Parked from stage
3", "… 4", "… 5"), `2026-10-16-state-sync-stage4/research-notes.md` ("Remaining" 5), the stage-3/4/5 plans and their
appendices, and the code at HEAD.

Branch: `refactor/state-sync`. Plan base: the commit that adds this plan (code identical to `866500fa01`;
TelegramCoreTests 546).

## Global Constraints

- **Sources: comment lines only.** Every Sources file hashes the same as at the plan base with its whole-line comments
  (`//`, `///`) removed. Log strings stay byte-identical (the multiset of `Logger.shared.log(` lines is unchanged).
- Tests: doc comments and comments; W2 also changes one test's data. No harness test changes what it asserts.
- Public declaration lines identical (11,561).
- The map describes the code **at HEAD**, by symbol and file (line numbers only where unavoidable), every claim traced
  to code; it is not a history of the refactor. Where it states a count, an order or a rule, a reader can check it
  with the grep or the symbol it names.
- CLAUDE.md: one self-contained section, short, near the existing `Tests/StateSync` text; nothing else in CLAUDE.md
  changes except that text, if it names something that no longer exists.
- Owner rules as in every stage (never give up; the extension never resets; nothing pushed or merged).

## Rulings (controller, 2026-10-16)

1. **Unused imports stay** (stage 3's `SyncChannelRecovery.swift` and family files, stage 4's runner files): removing
   an import is a code change, not wording, and it is harmless; recorded, not done.
2. **Not wording, documented in the map instead:** the hub's always-inline `modify…`/subscription hops (spec 3.2 not
   converted there), `currentIsUpdatingValue` internal since N1, the two unneeded `@escaping` parameters of
   `applyUpdatePeer`/`applyUpdateCachedPeerData`, `addPollCompletion`/`removePollCompletion`'s names.
3. **Plan documents are history:** the stage-3/4/5 plans, pages, design and research notes are not rewritten (commit
   messages neither).
4. **W2 is in scope:** the stage-5 fix round moved `ReplayPrepassTests` test 2's coverage of
   `recordPeerActivityTimestamp`; restoring it is a test-data change with mutation evidence.
5. **No 20-run loop:** Sources change only in comments and one unit test's data changes; the suite runs once after each
   task and three times at the stage end.
6. **The map is drafted by a workflow** (at most 5 agents: four readers who return claim lists with evidence, one
   writer who writes only claims that trace to evidence) and then fact-checked by an independent adversarial review
   before it is committed.

## Tasks

| # | ID | What | TC |
|---|---|---|---|
| 1 | W1 | Parked wording: comments and test doc comments (list below) | 546 |
| 2 | W2 | `ReplayPrepassTests` test 2 pins `recordPeerActivityTimestamp`'s raise again | 546 |
| 3 | D1 | `docs/state-sync.md`, the living map; a pointer line at the top of the audit | 546 |
| 4 | C1 | CLAUDE.md: a short "Account state sync" section with the load-bearing rules and a pointer | 546 |

### W1 — the parked wording (one commit)

Each item: find the text (by the quoted words, then read the code it describes), make it true, keep the file's style,
120 columns. Comment lines only.

From stage 3:
1. `DifferenceCharacterizationTests.testStateChangedDuringGetDifferenceAppliesNothingAndPollsAgainFromTheNewState`'s
   doc says "no backoff" but pins only the same-cycle re-poll from the new state (its 5 s wait would pass a shorter
   backoff; the restart arm's `insertProcessEvents(currentEvents)` is not exercised). Soften it to what it pins. Check
   the other "no backoff" doc in the same file (`:78`) the same way.
2. `applyWalletTransferUpdate`'s doc: add that the replay also drops an `updateSentWalletTransaction` with an empty
   `msgHash` (verify in the code first).
3. `UpdateInterpreter+Channels.swift`'s family doc says `updateReadChannelInbox`'s pts "is not checked": say "not
   checked here" — it reaches `resetIncomingReadState(pts:)` at replay.
4. The comment in `AccountStateManager+FetchDifference.swift` (`handleResult`) that mixes "three outcomes" with "the
   only arm": make it grammatical and true.

From stage 4:
5. `AccountStateEventHubTests`' doc "a page nobody follows reaches nobody": reword to what the test pins
   (`values.count == 3`).
6. `testGapWaitDefaultsToTwoSeconds`' doc claims more than it asserts: reword to what it asserts.
7. `AccountStateEventHub.swift:31-32` "before the move": history wording; say what is true now.
8. `DifferenceOutcome.swift:3-4` names `fetchDifference` "in AccountState…": the runner is in
   `AccountStateManager+FetchDifference.swift`, the attempt (`fetchAndApplyDifference(policy:)`) in
   `DifferencePolicy.swift`/`AccountStateManager.swift` — check and say where each is.
9. `removeFinishedPoll`'s doc (`AccountStateManager.swift`, "as every completion on such a mismatch") lost its verb.
10. Old names in test prose (stage-4 research-notes "Remaining" 5): `pollDifference` in
    `ChannelSyncCharacterizationTests.swift`, `DifferenceCharacterizationTests.swift`,
    `PollResultLossCharacterizationTests.swift`; `processEvents` in `PushCharacterizationTests.swift`,
    `StoryUpdateEventTests.swift`; `AccountIntermediateState.swift`'s `processEvents` comment. Rename to the current
    name (`fetchDifference` / `dispatchEvents` — check each against the code) **except inside a quoted log string**,
    which keeps the logged text (say "the log line … " around it if needed).

From stage 5:
11. `PinnedForumTopicsPeerTests.swift:16` and `:51` name `verifyTransaction`: now `ReplayRejection.verify`.
12. The dispatcher's `.UpdateAttachMenuBots` comment line over 120 columns: wrap it, words unchanged.
13. `finalize()`'s doc (`StateReplay.swift`): "work the replay starts inside its transaction that runs on another
    queue" → "work that the replay starts inside its transaction and that runs on another queue".

Then sweep: every backticked identifier in a comment of `Sources/State/**` and `Tests/StateSync/**` that names a
function, type or operation of state sync must exist at HEAD (grep for its declaration); fix the ones that do not,
except inside quoted log strings. List what the sweep found in the report.

Commit: `TelegramCore: state sync comments name today's code (stage 6 wording)`.

### W2 — `ReplayPrepassTests` test 2 (one commit)

`testPrepareListsOnlyIncomingTopMessagesThatAreNotStored`'s data (re-dated by `a118ed1f1f`) covers
`recordPeerActivityTimestamp`'s "a lower value does not lower it" but not its raise: a "first value wins" mutant (the
update in `recordPeerActivityTimestamp`, `StateReplay.swift`, removed) survives. Re-date the data so the stored message
lies between two incoming ones of the same author with lower timestamps (e.g. incoming 9 at +2, stored 10 at +3,
incoming 11 at +1), update the expected values, and keep X6 (stored messages not counted) dead. Evidence: run the suite
with each of the three mutants (first value wins; last value wins; the comparison flipped) and with X6, record the
failing assertion for each, restore by copy, run the suite clean. Commit:
`TelegramCore: ReplayPrepassTests pins the activity timestamp's raise again`.

### D1 — `docs/state-sync.md`

Content (at HEAD; symbols and files, not history):
- file layout (`Sources/State/`, `Sources/State/Sync/`, `Tests/StateSync/`), one line per file group;
- the ingress points and the operation queue (kinds, placement rules, the runners, `finishPollCycle`, `isUpdating`);
- the push path: interpretation (`UpdateInterpreter` families), sequence checks and gap waits, batching, the replay
  phases (`ReplayRejection.verify`, `ReplayPrepass.prepare`, `ReplayContext`, content methods, `StateAdvance`,
  `finalize`'s steps, `buildResult`), events (`AccountStateEventHub`);
- the poll path: `DifferencePolicy` (app vs extension), `DifferenceOutcome`, slices, `differenceTooLong` and the
  reset (confirm-before-delete, backoff, `pts_total_limit`), the notification extension;
- channels: channel difference, recovery requests, `ChannelResetCoordinator`, invalidated pts, synchronized-until,
  holes;
- invariants, each with its reason and where it is pinned: inline `Queue.async`/`deliverOn`, container iteration
  order, never give up / the extension never resets, the single `isUpdating = false` writer, the replay as one
  synchronous call inside the caller's transaction, `verify`'s precedence, the Swift 6.4 shape, what is still open
  (the audit's ids left for the optimization task);
- the cost model (requests per scenario), re-verified against the code and the harness;
- how to change it safely: the harness (`Tests/StateSync`, `STATE_SYNC_LOG=1`, the retained-Postbox check, 20 runs),
  how to pin a behaviour, the commands;
- pointers: the audit (dated record), the spec, the plans, followups.

One line at the top of `docs/state-sync-audit-2026-10.md`: it is a dated record; the living map is
`docs/state-sync.md`. Commit: `docs: state-sync.md, the living map of TelegramCore's state sync`.

### C1 — CLAUDE.md

A section "## Account state sync (TelegramCore)" of about 15-25 lines: what state sync is (one sentence), the
load-bearing rules (never give up except logout; the extension never resets; inline `Queue.async`/`deliverOn` ordering;
container types; the single `isUpdating` writer; behaviour pinned by the harness), the harness command and its
conventions in one line, and the pointer to `docs/state-sync.md`. Check the existing `Tests/StateSync` sentence under
"Project Structure" for names that no longer hold; change nothing else. Commit:
`CLAUDE.md: account state sync rules and a pointer to docs/state-sync.md`.

## Stage end

- [ ] `run-make.sh test` three times (`run-loop.sh 1 3 <outdir>`): 546, 0 failures;
- [ ] `run-make.sh build` → exit 0;
- [ ] `public-diff.sh <plan base> HEAD <outdir>` → identical;
- [ ] Sources comment-only against the plan base: every changed Sources file hashes the same with whole-line comments
  removed; the `Logger.shared.log(` line multiset is unchanged;
- [ ] the map's fact-check (an independent adversarial review: find a sentence false at HEAD) passed, its findings
  fixed;
- [ ] the final review of the stage (W1, W2, D1, C1), one fix round, a scoped re-review;
- [ ] the handoff doc records stage 6; followups gets "Parked from stage 6" if anything is left.
