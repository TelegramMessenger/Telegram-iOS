# Task E1: docs: what the follow-up plan completed (followups.md, the audit, CLAUDE.md)

Docs only, last in plan order: area D, area A, area B (B1-B5), area C, then **E1**. Machine-readable edits:
`tasks-E.json`, id `E1` (30 replacements, all under `prod`: there is no test step). Controller ruling (2026-10-16).

Apply after every other task is committed:
`python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> E1 --prod`, then replace
each placeholder `` `<sha-XN>` `` (backticks included) with the plain short hash of task XN's commit (for example
`<sha-A1>` → `0123456789`), and check that none is left: `grep -n "<sha-" <the three files>` prints nothing.

## Goal

Record in the documents the next plan reads what this plan completed, and leave open what it did not:
`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md` (the stage-3 inputs),
`docs/state-sync-audit-2026-10.md` (Q15 and the dead-code section) and the CLAUDE.md sentence on `Tests/StateSync`.

## Today (HEAD 2ffe3d39aa)

- `followups.md` lists every item of this plan as open; its one precedent for a closed item is "— DONE: <hash>".
- The audit's Q15 row (`:233`) says the fill gives up on its first error; the dead-code section says three items are
  still open (`:279`) and kept (`:291`, `:295`).
- CLAUDE.md's `Tests/StateSync` sentence says nothing about the fixture failing a test that leaks its Postbox (C1).

## Design

- **Marked done** in `followups.md` (each with its task and `<sha-XN>`): the three C2 pins; the fixture's retention
  check and symbol cites (C1); G1 sites and dedup (C3, and B5's without-chats fix); deletion events (B3); the
  never-stored half of the held-answer race (A2, B4); min-copy merge (A3); the not-cancellable reset (B2); Q15 (A1);
  the two test gaps (C9, C8); the Postbox quirk (A4); archived dialogs (B1); two of the three cosmetics (D4, D5); the
  three dead-code items (D1, D2, D3).
- **Marked pinned, still owned by a later stage**: Q4's order (C5, stage 4), Q9's window (C5; the AUTH_KEY_DUPLICATED
  half stays open), G2's edge cases (C4; ignoring them stays open), the shape-only tests (C6, C7; the Q13-extension
  test still needs a production hook).
- **Marked already done or moot**, as the plan's check found them: the Q12 first-push test, the C2 payload test, the
  flow-3 dropped-events assertion.
- **Left as they are** (refactor-shaped or not addressed): the stage-3 design decisions, `DifferenceOutcome`, R2, the
  `stableVersion` and double-render residuals, bounded tag reads, costs, partial close through a direct caller, the
  string-typed `pts_total_limit`, the `collect` payload and the `standalonePollDifference` tuple, the verification
  limits.
- **Audit**: Q15 → **Fixed** in `<sha-A1>`; the dead-code intro (`:279`) and the two "kept" bullets (`:291`, `:295`)
  → deleted in `<sha-D1>`, `<sha-D2>`, `<sha-D3>`. No other audit line names something this plan changed (checked:
  `grep -n "PinnedForumTopics\|getHole(containing\|deletedMessagesPipe\|maxRetries\|validateChannelPts"`).
- **CLAUDE.md**: one clause in the `Tests/StateSync` sentence: a test whose Postbox is still retained 5 s after
  `close()` fails unless it sets `retainedPostboxAtCloseReason` (C1). Nothing else there changes (the PostboxTests
  sentence names no counts; the Q13 clause predates this plan).
- Placeholders only where a hash is needed: `<sha-XN>`, filled by the executor from the plan's own commits.

## Edits

30 replacements: 25 in `followups.md` (each appends a status to one bullet), 4 in the audit, 1 in CLAUDE.md. All in
the Full code section below.

## Tests

None. Check: `apply_task.py ... E1 --check` before, the `<sha-` grep after the placeholders are filled, and a
markdown preview of the audit's table row (a `|` in the new text would split it; there is none).

## Full code

Generated verbatim from `tasks-E.json`, entry `E1`; `apply_task.py` applies exactly this.

### Production replacement 1 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  sort now lives only in `ptsUpdates()`/`qtsUpdates()` (`UpdateGroup.swift`).
```

New:

```markdown
  sort now lives only in `ptsUpdates()`/`qtsUpdates()` (`UpdateGroup.swift`). DONE: `<sha-C2>` (follow-up plan C2).
```

### Production replacement 2 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  terms) before seam 7 rewrites the events init.
```

New:

```markdown
  terms) before seam 7 rewrites the events init. DONE: `<sha-C2>` (follow-up plan C2).
```

### Production replacement 3 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- Pin the qts acknowledgement: `shouldKeepOnlinePresence` true plus an applied qts sends exactly one
  `messages.receivedQueue`.
```

New:

```markdown
- Pin the qts acknowledgement: `shouldKeepOnlinePresence` true plus an applied qts sends exactly one
  `messages.receivedQueue`. DONE: `<sha-C2>` (follow-up plan C2).
```

### Production replacement 4 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- Q12 test: also assert the barrier is still empty after the FIRST push (today only "two pushes
  unblock").
```

New:

```markdown
- Q12 test: also assert the barrier is still empty after the FIRST push (today only "two pushes
  unblock"). Moot since b7fde4f7b8, which involves no push; covered by
  `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and
  `testUpdateForChannelWithoutStateInDifferenceResetsChannel` (found by the follow-up plan's check).
```

### Production replacement 5 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- C2 test: assert the `channels.getMessages` payload, so "fetched then dropped" is not confusable with
  "answer not parsed" (the C2 fix will flip the assertion to "stored").
```

New:

```markdown
- C2 test: assert the `channels.getMessages` payload, so "fetched then dropped" is not confusable with
  "answer not parsed" (the C2 fix will flip the assertion to "stored"). Already done:
  `ChannelSyncCharacterizationTests.testViewPollStoresFetchedReplyTarget` and its standalone-poll, channel-reset and
  synchronous-reset variants assert it (found by the follow-up plan's check).
```

### Production replacement 6 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- Flow 3 pins only Q1's isUpdating/significant parts; the Q1 fix adds the dropped-events assertion.
```

New:

```markdown
- Flow 3 pins only Q1's isUpdating/significant parts; the Q1 fix adds the dropped-events assertion. Already done:
  `DifferenceCharacterizationTests.testDifferenceTooLongAfterASliceDeliversTheSliceEvents` (found by the follow-up
  plan's check).
```

### Production replacement 7 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  fail on retention unless a test opts out (the Q13 pin and held-request tests).
```

New:

```markdown
  fail on retention unless a test opts out (the Q13 pin and held-request tests). DONE: `<sha-C1>` (follow-up plan C1):
  `StateSyncTestCase.tearDown` fails a test whose Postbox outlives `close()` unless it sets
  `retainedPostboxAtCloseReason`.
```

### Production replacement 8 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- `StateSyncFixture.makeStateManager`'s doc still cites `Account.swift:1914-1925`.
```

New:

```markdown
- `StateSyncFixture.makeStateManager`'s doc still cites `Account.swift:1914-1925`. DONE: `<sha-C1>` (follow-up plan C1;
  the fixture cites symbols now).
```

### Production replacement 9 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  before the batch's notification.
```

New:

```markdown
  before the batch's notification. Pinned as it is today: `<sha-C5>` (follow-up plan C5); the order itself
  stays stage 4's.
```

### Production replacement 10 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  AUTH_KEY_DUPLICATED with a pending context never clears `isUpdating` (the context's resets retry on a
  dead key).
```

New:

```markdown
  AUTH_KEY_DUPLICATED with a pending context never clears `isUpdating` (the context's resets retry on a
  dead key). The test is in: `<sha-C5>` (follow-up plan C5); the AUTH_KEY_DUPLICATED half stays open.
```

### Production replacement 11 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- **G1 tests** cover two of the seven `requestChannelPoll` sites (all seven share the helper) and have
  no dedup test (an explicitly polled channel plus an unknown-state update gives one request).
```

New:

```markdown
- **G1 tests** cover two of the seven `requestChannelPoll` sites (all seven share the helper) and have
  no dedup test (an explicitly polled channel plus an unknown-state update gives one request). DONE: `<sha-C3>` (follow-up plan C3) pins
  the other five sites and the dedup; `<sha-B5>` (B5) made `updatePinnedForumTopics` poll without the
  container's chats (the peer is now loaded through the snapshot's load-only peers, not `Api.Update.peerIds`) and pins that.
```

### Production replacement 12 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  `seqStart == 0` is treated as a hole: one safe getDifference where the protocol says ignore.
```

New:

```markdown
  `seqStart == 0` is treated as a hole: one safe getDifference where the protocol says ignore. Pinned as
  holes: `<sha-C4>` (follow-up plan C4); ignoring them as the protocol says stays open.
```

### Production replacement 13 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  `ForumHistoryFillTests` covers forums, not monoforums (same code arm).
```

New:

```markdown
  `ForumHistoryFillTests` covers forums, not monoforums (same code arm). `StoryUpdateEventTests` now names the lost
  push (`<sha-C6>`, C6) and monoforums have their own fill test (`<sha-C7>`, C7); the Q13-extension test still pins
  the operator chain (pinning `standalonePollDifference` needs a production hook).
```

### Production replacement 14 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
Decide whether to forward the ids that `applyStoredMessageConfirmation` returns.
```

New:

```markdown
Decide whether to forward the ids that `applyStoredMessageConfirmation` returns. DONE: `<sha-B3>` (follow-up plan B3, owner decision D1): the same events as a received deletion, the pipe once the deleting transaction has committed.
```

### Production replacement 15 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
each stored answer message is rendered twice on the candidate path.
```

New:

```markdown
each stored answer message is rendered twice on the candidate path. The first part DONE (owner decision D2): no history fill (`<sha-A2>`, A2), account reset or chat-list fill (`<sha-B4>`, B4) stores a message deleted in the last 5 minutes, and an answer older than that record is fetched again instead of stored; a stale reset or chat-list fill keeps its confirmation's results and restarts with a growing delay (1 s doubling to 60 s); the `stableVersion` and double-render parts stay open.
```

### Production replacement 16 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
the merged peers keep the min copy (unlikely for private chats and basic groups).
```

New:

```markdown
the merged peers keep the min copy (unlikely for private chats and basic groups). DONE: `<sha-A3>` (follow-up plan A3, owner decision D3; channels and communities too, by decision).
```

### Production replacement 17 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
hold it in a `MetaDisposable` (stage 3).
```

New:

```markdown
hold it in a `MetaDisposable` (stage 3). DONE: `<sha-B2>` (follow-up plan B2).
```

### Production replacement 18 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- **Fill request gives up** after its first error (`maxRetries: 0`, audit Q15): owner's no-give-up rule.
```

New:

```markdown
- **Fill request gives up** after its first error (`maxRetries: 0`, audit Q15): owner's no-give-up rule. DONE: `<sha-A1>` (follow-up plan A1, owner decision D4): a definite answer (a `TL_` parse error included) closes nothing and is logged; a fill stuck on a genuinely transient error retries for the session, and pending fills are disposed at teardown.
```

### Production replacement 19 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
the channel deletion path is not told apart from plain deletion in tests.
```

New:

```markdown
the channel deletion path is not told apart from plain deletion in tests. DONE: `<sha-C9>` (C9, the `.download` path) and `<sha-C8>` (C8, the channel deletion path).
```

### Production replacement 20 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- **Postbox quirk.** `Transaction.getHole(containing:)` does not check the hole's lower bound (returns the next hole up).
```

New:

```markdown
- **Postbox quirk.** `Transaction.getHole(containing:)` does not check the hole's lower bound (returns the next hole up). DONE: `<sha-A4>` (follow-up plan A4); it also found that the index misses a hole ending exactly at the id (its range query excludes the start key), so the wrapper asks it from `id - 1`; the hole index's own `containing` keeps "the first hole whose upper bound is strictly above the id", documented and pinned.
```

### Production replacement 21 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
  with a reset test for an archived top-0 dialog; looping without the merge would treat archived dialogs whose top
  failed to parse as top 0.
```

New:

```markdown
  with a reset test for an archived top-0 dialog; looping without the merge would treat archived dialogs whose top
  failed to parse as top 0. DONE: `<sha-B1>` (follow-up plan B1).
```

### Production replacement 22 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
the log line formats run even with logging off; a string-typed `pts_total_limit` counts as absent.
```

New:

```markdown
the log line formats run even with logging off; a string-typed `pts_total_limit` counts as absent. The first two DONE: `<sha-D4>` (D4, one helper for both) and `<sha-D5>` (D5); the string-typed `pts_total_limit` stays open.
```

### Production replacement 23 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- `ContactSyncManager.addIsContactUpdates` and its `.updateIsContact` operation (unreachable once the
  `isContact` chain was cut at `Account.swift`).
```

New:

```markdown
- `ContactSyncManager.addIsContactUpdates` and its `.updateIsContact` operation (unreachable once the
  `isContact` chain was cut at `Account.swift`). DONE: `<sha-D1>` (follow-up plan D1).
```

### Production replacement 24 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- `HoleFromPreviousState.validateChannelPts` (write-only).
```

New:

```markdown
- `HoleFromPreviousState.validateChannelPts` (write-only). DONE: `<sha-D2>` (follow-up plan D2).
```

### Production replacement 25 in `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`

Old:

```markdown
- `let channelPts: Int32 = pts` aliases in `Sync/ChannelPolling.swift` (2 sites).
```

New:

```markdown
- `let channelPts: Int32 = pts` aliases in `Sync/ChannelPolling.swift` (2 sites). DONE: `<sha-D3>` (follow-up plan D3).
```

### Production replacement 26 in `docs/state-sync-audit-2026-10.md`

Old:

```markdown
flagged under the owner's no-give-up rule (2026-10-15). Low. |
```

New:

```markdown
flagged under the owner's no-give-up rule (2026-10-15). Low. **Fixed** in `<sha-A1>` (2026-10-16): a definite answer (a `TL_` parse error included) closes nothing and is logged; a fill stuck on a genuinely transient error (5xx, flood wait) retries for the session, and pending fills are disposed at teardown. |
```

### Production replacement 27 in `docs/state-sync-audit-2026-10.md`

Old:

```markdown
Still open here, now unreachable after stage 1: `ContactSyncManager.addIsContactUpdates` and `.updateIsContact`, `HoleFromPreviousState.validateChannelPts` (write-only), and the `let channelPts: Int32 = pts` aliases in `Sync/ChannelPolling.swift`.
```

New:

```markdown
The three it left, unreachable after it (`ContactSyncManager.addIsContactUpdates` and `.updateIsContact`, `HoleFromPreviousState.validateChannelPts`, write-only, and the `let channelPts: Int32 = pts` aliases in `Sync/ChannelPolling.swift`), were deleted by the follow-up plan: `<sha-D1>`, `<sha-D2>`, `<sha-D3>`.
```

### Production replacement 28 in `docs/state-sync-audit-2026-10.md`

Old:

```markdown
`validateChannelPts` is kept for now (write-only after group holes; removing it cascades into `setNeedsHoleFromPreviousState` and three call sites).
```

New:

```markdown
`validateChannelPts` was kept by stage 1 (write-only after group holes; removing it cascades into `setNeedsHoleFromPreviousState` and three call sites) and deleted, with its parameter and the three call sites, in `<sha-D2>`.
```

### Production replacement 29 in `docs/state-sync-audit-2026-10.md`

Old:

```markdown
`ContactSyncManager.addIsContactUpdates` and `.updateIsContact` are kept (outside state sync, now unreachable).
```

New:

```markdown
`ContactSyncManager.addIsContactUpdates` and `.updateIsContact` were kept (outside state sync, unreachable since) and deleted in `<sha-D1>`.
```

### Production replacement 30 in `CLAUDE.md`

Old:

```markdown
no login needed, `STATE_SYNC_LOG=1` shows TelegramCore's log;
```

New:

```markdown
no login needed, `STATE_SYNC_LOG=1` shows TelegramCore's log; a test whose Postbox is still retained 5 s after `close()` fails (answer what it holds, or set `retainedPostboxAtCloseReason` when it leaves work in flight on purpose);
```


## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 493 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

No test change.

## Risks

- A placeholder left in: the grep above catches it.
- `followups.md` keeps its wording; each status is appended, so a reader still sees what was asked.
- The CLAUDE.md sentence is long already; the clause is placed where the harness is described.

## Commit message

```
docs: mark what the state-sync follow-up plan completed

followups.md: the pins, dead code, deletion events, the never-stored race,
min-copy merge, the reset backoff, Q15, the test gaps, the Postbox quirk,
archived dialogs and two cosmetics are marked done with their commits; the
stage 3-6 items stay open. The audit marks Q15 fixed and the three dead-code
items deleted; CLAUDE.md says the harness fails a test that leaks its
Postbox.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
