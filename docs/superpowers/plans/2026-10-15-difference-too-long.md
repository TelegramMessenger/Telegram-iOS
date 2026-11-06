# Correct differenceTooLong Handling Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the `updates.differenceTooLong` reset correct for private chats and basic groups, so that deleted messages
never reappear and edits made during the gap show; then send `pts_total_limit` (app config, default 10000).

**Architecture:**
- **The reset** takes pts from the reply, keeps qts, date and seq, and continues the poll cycle. It backs off on
  consecutive resets and never gives up.
- **Confirmation.** Stored messages that the server should have returned but didn't become candidates. One shared
  helper confirms them with `messages.getMessages` / `channels.getMessages` before anything is deleted. The reset's
  ghost tail, the chat-list fill and every private-chat / basic-group history fill use it.
- **The limit** is read from app config in the main app and in the notification extension. A debug-only override
  exists for checking a real reset.

**Tech Stack:**
- Swift (TelegramCore and Postbox; DebugSettingsUI for one row);
- SwiftSignalKit;
- XCTest in the `Tests/StateSync` harness (real `AccountStateManager`, temporary Postbox, `ScriptedServer`);
- Bazel through `Make.py`.

**Spec:** `docs/superpowers/specs/2026-10-15-difference-too-long-design.md` (approved 2026-10-15; section 3 point 3
amended in `9f61e6ca9c`; retry wording revised with this plan).

**Appendix:** `docs/superpowers/plans/2026-10-15-difference-too-long/`
- `task-<ID>.md`: one page per task with the design, every edit, the full test code, the expected RED, risks and the
  commit message;
- `tasks-A.json` … `tasks-D.json`: the exact edits;
- `apply_task.py`: applies the edits and refuses to write anything unless every edit applies exactly once;
- `research-notes.md`: the cross-area check, the interface table, the counts and the interplay notes.

Branch: `refactor/state-sync` (worktree `.claude/worktrees/state-sync`), on top of the stage-7 fixes. Plan base:
the commit that adds this plan.

## Global Constraints

From spec section 2:
- **Nothing in the state update path ever gives up**, except in a logout-type situation. Sync always keeps trying;
  where a loop is the risk, it waits with a growing delay and never stops.
- **The notification extension never performs a reset.**
- **TelegramCore is shared with Telegram-Mac:**
  - no UIKit or Display;
  - no new availability-gated API;
  - public API changes in place only;
  - existing persisted encodings stay byte-identical.
- **Builds use `-warnings-as-errors`.**
- **`Queue.async` and `deliverOn` run inline when already on the target queue.** This is load-bearing.
- **Avoid the Swift 6.4 miscompile shape:** a local `let` closure with a `[weak x]` / `[unowned x]` capture list
  that also captures a mutable local and never escapes.
- **Coverage is history views only:** the chat history and its tag views. Reply previews, search and other by-id
  readers are out of scope.
- **After a reset, regular-chat history stays hidden until it is fetched again.** Today's holes are kept.
- **`pts_total_limit`:**
  - app-config key `pts_total_limit`;
  - absent → 10000;
  - ≤ 0 → not sent;
  - sent on every `getDifference`, slices included, by the app and by the extension.

## Review Focus

Five failure modes that no task's tests exercise, most likely first (`research-notes.md`, "Review Focus"):
1. **A permanent channel error other than `CHANNEL_PRIVATE` / `CHANNEL_INVALID` during a confirmation.** It is
   retried forever by rule. During a reset that holds the poll at the head of the queue (C5 class). Expected: no
   other error class is caught.
2. **A large ghost tail at reset.** The reset and the chat-list fill confirm every candidate before their
   transaction, in sequential batches of 200, without the fill's 200-per-round cap. Expected: correct, slow only
   for chats whose recent history was mass-deleted during the gap.
3. **The real server's answer to `getDifference` from the reply's pts with the old date and qts.** If it answered
   `differenceTooLong` again, every cycle would reset, then wait 1, 2, … 60 s. Only the manual check in Task 13
   shows this; watch the new `State` log lines.
4. **Fill volume and preload after a reset.**
   - F3 lets chained fills continue for every open chat.
   - Preload fills now confirm through their download session.
   - A preload with more than 200 candidates closes partially and leaves the rest a hole until the chat is opened.
5. **Media and notifications around deletions.**
   - Ghost-tail and fill deletions remove cached media the way a received deletion does. That holds for private
     chats and basic groups; `_internal_deleteMessages` removes no Cloud media for channels.
   - No test has a media fixture.
   - The deletions are not reported to `messagesRemovedContext`.

## How every task runs

All commands run from the worktree root.
- **Apply:** `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . <ID> --check|--tests|--prod`.
- **Tests:** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` runs
  `//submodules/TelegramCore:TelegramCoreTests` and prints the `Executed N tests` line.
- **"Compile RED":** the `--tests` step makes the test target fail to build, because it references the
  not-yet-written production code. The build error is the expected RED, and zero tests run.
- **Shell:** the session's shell refuses `git -C`, `source ~/.zshrc` and long compound one-liners. Put those in a
  script under the scratchpad and run it with `bash <path>`.

An implementer reads its task page in full before Step 1. Every edit is exact. If the build or a test shows anything
the page does not predict, investigate with the code open and report it; never weaken an assertion. Commit with the
page's message only.

---

### Task 1: CONF — shared confirmation of stored messages

**Files:**
- Create: `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift`
- Create: `submodules/TelegramCore/Tests/StateSync/StoredMessageConfirmationTests.swift`

**Interfaces:**
- **Produces:**
  - `struct StoredMessageConfirmation { var existing: [StoreMessage]; var peers: AccumulatedPeers; var missing: Set<MessageId> }`
  - `func confirmStoredMessages(accountPeerId: PeerId, postbox: Postbox, source: FetchMessageHistoryHoleSource, ids: [MessageId], knownPeers: AccumulatedPeers = AccumulatedPeers()) -> Signal<StoredMessageConfirmation, NoError>`
  - `@discardableResult func applyStoredMessageConfirmation(transaction: Transaction, accountPeerId: PeerId, mediaBox: MediaBox, confirmation: StoredMessageConfirmation, versions: [MessageId: UInt32]) -> [MessageId]`
- **Behaviour:**
  - private chats and basic groups through `messages.getMessages`; channels through `channels.getMessages`;
  - at most 200 ids per request, one request at a time;
  - every error is retried until success, except `CHANNEL_PRIVATE` / `CHANNEL_INVALID`, which leave that channel's
    candidates untouched;
  - apply checks each message's version, so a newer write wins.

- [ ] **Step 1:** Read `task-CONF.md`.
- [ ] **Step 2:** `apply_task.py . CONF --check` → `CONF: … apply cleanly`.
- [ ] **Step 3:** `apply_task.py . CONF --tests`.
- [ ] **Step 4:** RED (compile): `run-make.sh test` fails to build on the unknown `confirmStoredMessages` /
  `StoredMessageConfirmation` / `applyStoredMessageConfirmation`.
- [ ] **Step 5:** `apply_task.py . CONF --prod`.
- [ ] **Step 6:** GREEN: `run-make.sh test` → `Executed 382 tests, with 0 failures`.
- [ ] **Step 7:** Commit with the page's message.

### Task 2: RS — the reset takes the reply's pts and the cycle polls again

**Files:**
- Modify: `Sources/State/ResetState.swift`
- Modify: `Sources/State/AccountStateManager.swift`, the `.pollDifference` case of `startFirstOperation`
- Modify tests: `DifferenceCharacterizationTests.swift`, `PollResultLossCharacterizationTests.swift`

**Interfaces:**
- **Produces:** `func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32) -> Signal<Never, NoError>`.
- **Behaviour:**
  - no `updates.getState`;
  - qts, date and seq are kept;
  - after the reset, the same cycle calls `getDifference` again with the same events.
- **Fixes:** G10. Supersedes Q1's "end the cycle after a reset".

- [ ] **Step 1:** Read `task-RS.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
  - Flipped and renamed: flow 3 becomes `testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts`.
  - New: the G10 test `testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`.
  - Changed: `testDifferenceTooLongAfterASliceDeliversTheSliceEvents`, and the PollResultLoss early check.
- [ ] **Step 4:** RED (assert), only the tests the page names. They wait out their timeouts, 15-30 s each.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 383 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 3: RB — consecutive resets back off; `dialogsNotModified` retries

**Files:**
- Modify: `AccountStateManager.swift` (new `static var consecutiveResetDelay: (Int) -> Double` and an Impl counter)
- Modify: `ResetState.swift`
- Modify tests: `DifferenceCharacterizationTests.swift`

**Interfaces:**
- **Consumes:** RS.
- **Produces:** `AccountStateManager.consecutiveResetDelay`.
  - The argument n is the 1-based count of consecutive resets in a cycle.
  - The default is 0 for n ≤ 1, then `min(60, 2^(n-2))`.
  - Tests set it to `{ _ in 0 }` and restore it.
- **Fixes:** supersedes Q11's "end the cycle".

- [ ] **Step 1:** Read `task-RB.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`. The Q11 test is renamed `testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`; three tests are added.
- [ ] **Step 4:** RED (compile): unknown `consecutiveResetDelay`.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 386 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 4: RC — the reset raises the `invalidatedPts` of channels it moves

**Files:**
- Modify: `ResetState.swift` (channel states block)
- Create test: `Tests/StateSync/ResetCharacterizationTests.swift`. It defines `StateSyncTestCase.startAccountReset(dialogs:)`, which RG's tests use.

**Interfaces:**
- **Behaviour:**
  - a channel whose pts changed gets `withUpdatedPts(pts).withUpdatedInvalidatedPts(pts)`;
  - a channel whose pts is equal is not written;
  - a new channel state keeps `invalidatedPts` nil.

- [ ] **Step 1:** Read `task-RC.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert): the moved channel's `invalidatedPts` is nil.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 387 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 5: RG — the reset's ghost tail (plus the Postbox id-range read)

**Files:**
- Modify Postbox: `submodules/Postbox/Sources/MessageHistoryIndexTable.swift`, `submodules/Postbox/Sources/Postbox.swift`
  (new `Transaction.messageIdsInRange(peerId:namespace:range:limit:fromUpperBound:)`)
- Modify: `ResetState.swift`
- Modify: `StoredMessageConfirmation.swift` (appends the shared ghost-tail helper)
- Create test: `Tests/StateSync/ResetGhostTailTests.swift`

**Interfaces:**
- **Consumes:** CONF, RC's `startAccountReset(dialogs:)`.
- **Produces:**
  - `Transaction.messageIdsInRange(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool = false) -> [MessageId]`
  - `func storedCloudMessagesAboveTopMessages(transaction: Transaction, fetchedChats: FetchedChatList) -> (ids: [MessageId], versions: [MessageId: UInt32])`
- **Behaviour:**
  - the reset confirms with `.network(network)` and `knownPeers: fetchedChats.peers`;
  - it applies the confirmation inside its transaction, after both `addMessages` calls and before `resetIncomingReadStates`.

- [ ] **Step 1:** Read `task-RG.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (compile): unknown `messageIdsInRange`.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 393 tests, with 0 failures`.
- [ ] **Step 7:** Run the Postbox suite too:
  `python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache test --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/Postbox:PostboxTests`.
  Run it with `TELEGRAM_CODESIGNING_GIT_PASSWORD` exported the way `run-make.sh` does: copy `run-make.sh` to the
  scratchpad and change its `--target`. Expect 0 failures.
- [ ] **Step 8:** Commit.

### Task 6: LF — the chat-list hole fill's ghost tail and moved channels

**Files:**
- Modify: `Sources/State/Holes.swift`, `fetchChatListHole` only
- Create test: `Tests/StateSync/ChatListHoleFillTests.swift`

**Interfaces:**
- **Consumes:** CONF, RG's `storedCloudMessagesAboveTopMessages` (same apply point as the reset).
- **Behaviour:** a moved channel gets `invalidatedPts` raised exactly as in RC.

- [ ] **Step 1:** Read `task-LF.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert): the three tests the page names. The two controls pass.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 398 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 7: F1 — private-chat and basic-group history fills reconcile

**Files:**
- Create: `Sources/State/HistoryFillReconciliation.swift`
- Modify: `Holes.swift`, inside `fetchMessageHistoryHole` only
- Create test: `Tests/StateSync/HistoryFillReconciliationTests.swift`. It also holds the shared `HistoryFillApi`
  helpers that F2 and F3 use.

**Interfaces:**
- **Consumes:** CONF, RG's `messageIdsInRange`.
- **Scope:** `.everywhere` fills of `CloudUser` / `CloudGroup`, Cloud namespace, no thread, not bot forums.
- **Behaviour:**
  - candidates are stored messages inside `filledRange` that the answer lacks, at most 200, the ones nearest the
    fill's starting edge;
  - they are confirmed through the fill's own `source` with `knownPeers` set to the answer's peers;
  - nothing is stored and no hole closes until the confirmation succeeds;
  - with more than 200 candidates, the hole closes only up to the last confirmed one.

- [ ] **Step 1:** Read `task-F1.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert). The confirmation-error test takes about 10 s.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 408 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

Land F1 and F3 in one session: between the two commits, a chat with more than 200 candidates can leave its
leftover range unfetched until the view changes.

### Task 8: F2 — tag fills reconcile; out-of-scope fills unchanged

**Files:**
- Modify: `HistoryFillReconciliation.swift`, `Holes.swift` (`fetchMessageHistoryHole`)
- Create test: `Tests/StateSync/HistoryFillTagReconciliationTests.swift`

**Interfaces:**
- **Consumes:** F1.
- **Scope:** `.tag` spaces (pinned, mentions, reactions, poll votes, shared media) are in. Live locations, custom
  tags, threads, channels and Saved Messages sublists are unchanged.
- **Behaviour:**
  - the tag candidate read is capped at the 1000 newest tagged messages;
  - an existing candidate is re-stored, which recomputes its tags.

- [ ] **Step 1:** Read `task-F2.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert).
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 411 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 9: F3 — the hole manager starts the leftover range a fill reveals

**Files:**
- Modify: `Sources/State/ManagedMessageHistoryHoles.swift`
- Create test: `Tests/StateSync/ManagedHistoryHolesLeftoverTests.swift`

**Interfaces:**
- **Cause:** `currentEntries` is never assigned, and pending entries are deduplicated by (peer, thread, space). The
  20 s `completedEntries` suppression is not the cause.
- **Side effect:** chained fills now continue for open chats generally, so expect slightly more fills. The page's
  Risks has the details.

- [ ] **Step 1:** Read `task-F3.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert), about 5-10 s.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 412 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 10: LIM — `pts_total_limit` from app config, app and extension

**Files:**
- Create: `Sources/State/PtsTotalLimit.swift`
- Modify: `AccountStateManager.swift`:
  - in `pollDifference`, the limit is read through a per-poll `Atomic<Int32?>` inside the existing state transaction;
  - in `standalonePollDifference`, a small transaction before each request.
- Modify tests: `StateSyncApi.swift`. `getDifferencePayload` and `assertGetDifference` gain `ptsTotalLimit: Int32? = 10000`.
- Create tests: `PtsTotalLimitTests`, `PtsTotalLimitNotificationExtensionTests`

**Interfaces:**
- **Produces:** `func currentPtsTotalLimit(transaction: Transaction) -> Int32?`
  - absent → 10000;
  - below 1 → nil;
  - not a number → 10000;
  - above `Int32.max` → `Int32.max`;
  - the debug override wins under `#if DEBUG` (DBG).
- **Replaces:** the two "pts_total_limit is intentionally not sent" comments from `ab2b17e12c`.

- [ ] **Step 1:** Read `task-LIM.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (assert): 16 existing tests fail on the `getDifference` payload (20 bytes against 24), plus 7 of the 9 new ones. The page lists them.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 421 tests, with 0 failures`.
- [ ] **Step 7:** Commit.

### Task 11: DBG — debug-only override of the limit

**Files:**
- Modify: `PtsTotalLimit.swift`. Adds `StateSyncDebugSettings`, a Codable account preference under
  `PreferencesKeyValues` 52, plus `updateStateSyncDebugSettings(engine:_:)`.
- Modify: `submodules/DebugSettingsUI/Sources/DebugController.swift`: a row "Difference limit", appended only under
  `#if DEBUG`, `stableId` 110; the sheet text uses `parseMarkdown: false`.
- Create tests: 5 (override wins under DEBUG; coding round trip).

**Interfaces:**
- **Consumes:** LIM.
- **Persisted data:** the new preference key is additive; no existing encoding changes. Telegram-Mac's branches may
  also claim key 52, which cannot be checked from here: check it when merging.

- [ ] **Step 1:** Read `task-DBG.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--tests`.
- [ ] **Step 4:** RED (compile): unknown `StateSyncDebugSettings`.
- [ ] **Step 5:** `--prod`.
- [ ] **Step 6:** GREEN → `Executed 426 tests, with 0 failures`.
- [ ] **Step 7:** `run-make.sh build` → exit 0. The Debug Settings row is checked only by the app build.
- [ ] **Step 8:** Commit.

### Task 12: LOG — the State log for differences, chains and resets

**Files:**
- Create: `Sources/State/DifferenceChainLog.swift`
- Modify: `AccountStateManager.swift`, in `pollDifference`

**Interfaces:**
- **Behaviour:** behaviour does not change. It logs:
  - each answer: request pts → new pts, counts, slice or final, wall time;
  - once per chain: total pts covered and total time;
  - each `differenceTooLong`: request pts, the reply's pts, the gap, and "reset N in a row".
- **Not covered:** `standalonePollDifference` gets no per-answer line.

- [ ] **Step 1:** Read `task-LOG.md`.
- [ ] **Step 2:** `--check`.
- [ ] **Step 3:** `--prod` (no tests).
- [ ] **Step 4:** `run-make.sh test` → `Executed 426 tests, with 0 failures`.
- [ ] **Step 5:** Commit.

### Task 13: Documentation and final verification

**Files:**
- `docs/state-sync-audit-2026-10.md`
- `docs/superpowers/specs/2026-10-15-difference-too-long-design.md`
- `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`
- `CLAUDE.md`

- [ ] **Step 1: Audit, section 9.** Mark rows as fixed:
  - Append " **Fixed** in <sha> (2026-10-15)." to the Summary cells of:
    - Q14: the RG, LF, F1, F2 and LIM commits;
    - G10: RS.
  - Append to Q1's and Q11's Summary cells: " Superseded by the differenceTooLong work: the cycle now continues
    after a reset (RS) and retries on dialogsNotModified (RB)."
  - Add a new row **Q15** (Low): "`fetchMessageHistoryHole`'s request passes `maxRetries: 0`, so a fill gives up on
    its first error and closes nothing; flagged under the owner's no-give-up rule (2026-10-15)". Evidence:
    `Holes.swift:966-985`, `Signal_Catch.swift:164`.
- [ ] **Step 2: Audit, section 11.** Replace the lever "`pts_total_limit` stays unset until regular chats can be
  revalidated after a reset (Q14)" with "`pts_total_limit` is sent from app config (`pts_total_limit`, default 10000;
  LIM); tune it with the State log's per-chain lines (LOG)".
- [ ] **Step 3: Spec.** Under the header add "Status: implemented on refactor/state-sync (<first sha>..<last sha>)."
- [ ] **Step 4: `followups.md`.** Replace the design decision "No change may make `differenceTooLong` more
  likely … until audit Q14 is solved …" with "Q14 is solved (differenceTooLong plan, <shas>): the reset and every
  regular-chat fill confirm stored messages before deleting; `pts_total_limit` comes from app config. Any
  optimization that changes the reset or the fills must keep the confirmation and the never-give-up rule."
- [ ] **Step 5: `CLAUDE.md`.** At the end of the `Tests/StateSync` sentence (Project Structure), add: "The
  differenceTooLong reset and the private-chat / basic-group history fills confirm stored messages the server no
  longer returns with `messages.getMessages` before deleting them
  (`docs/superpowers/specs/2026-10-15-difference-too-long-design.md`); nothing in the update path gives up."
- [ ] **Step 6: Verify.**
  - `run-make.sh test` → `Executed 426 tests, with 0 failures`.
  - `PostboxTests` (as in Task 5, Step 7) → 0 failures.
  - `run-make.sh build` → exit 0.
  - The full suite 20 times in a row: `bash /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/run-loop.sh 1 20`.
    Every run must show `Executed 426 tests, with 0 failures`.
- [ ] **Step 7:** Commit `docs: record the differenceTooLong work`.
- [ ] **Step 8: Manual check, for the owner** (spec section 7):
  1. On a simulator test account in a DEBUG build, set Debug Settings ▸ "Difference limit" to 10.
  2. Go offline.
  3. From another account, send and delete a few messages, and edit and pin some.
  4. Come back online.
  5. Confirm in the State log that a reset ran ("differenceTooLong: reset 1 in a row"), and that deleted messages do
     not reappear when the chat is opened. Edits and pins must be current, and secret-chat messages from the gap
     must arrive.

  Open only chats with no unread messages.
