# Fix research notes (2026-10-15)

## Group queue

### Order

Apply in this order, one commit each: Q13 → Q1 → Q2 → Q11 → Q12 → Q4.

Why this order:
- Q13 goes first because it is the wedge. Every new test below also uses instant scripted answers, and those tests are deterministic only once the boundary-1 race is gone.
- Q2 calls `finishPollCycle`, which Q1 adds.
- The tests for Q1, Q2 and Q11 assert isUpdating `[true, false]` and one significant update. That cycle end exists only after Q1.
- Q12 and Q4 do not depend on the others. They go last.

Every oldText is copied verbatim from HEAD 209e3654c1. `fixes.py` checks this mechanically: each oldText occurs exactly once in HEAD and exactly once in the tree that the earlier fixes produce. No two edits overlap. This is why Q13 does not re-indent the poll handler; see the Q13 design.

Shared regions in AccountStateManager.swift (HEAD lines), all disjoint:
- Q13: :915-917 and :970-971.
- Q1: :777-778 (the helper inserted before `startFirstOperation`), :927-930 and :943-956.
- Q2: :957-961.
- Q12: :763-765.
- Q4: :1050-1055.

Whitespace traps for the applier:
- Q13's first oldText contains a blank line of exactly 16 spaces (:916). Q1's default-branch oldText contains a blank line of exactly 40 spaces (:947). These come from the file's convention of indenting whitespace-only lines.
- Q13's first newText starts with a 16-space line. Q1's helper newText contains a 16-space line and an 8-space line.
- An applier that normalizes whitespace will not match these. Take the strings exactly as given; they are JSON-escaped from the generator.
- The test files have no whitespace-only lines.

The three new DifferenceCharacterizationTests tests (Q1, Q2, Q11) are each inserted directly before `    /// Flow 14, the ordering contract`, so they end up in commit order.

### Cross-group notes

- standalonePollDifference (another group, Q13 extension variant plus Q3) has the same trailing `|> deliverOn(self.queue)` (AccountStateManager.swift:1487 at HEAD). Its result is consumed by a `|> mapToSignal` that returns a Signal<Bool>, not by `start(next:)`, so the explicit hop needs a different carrier. Nothing after it needs the manager queue, so dropping that deliverOn is enough. Alternatively, re-emit each value through an inner `.single(value) |> deliverOn(queue)`: mapToSignal does not complete while an inner is executing, so the value survives. Please make the two fixes read as the same idea.
- Line shifts: Q13 and Q1 add about 20 lines above standalonePollDifference and the processUpdateGroups completion, and Q4 adds 2. Other groups' oldTexts must be verbatim text, not line numbers.
- Q9/C1 (channel-reset context): Q12's edit sits at the end of the async replay completion in checkChannelOperationsCompletion (:751-765), which an isReplaying/verification fix will also touch. The canComplete/union/check sequence that was inline at :944-948 now lives in finishPollCycle (Q1). A fix that changes when canComplete is set, or that keeps isUpdating true while a poll runs, should edit finishPollCycle.
- Q5 (gap wait): Q4's oldText (:1050-1055) starts 3 lines below the `if finalState.incomplete { addOperation(.collectUpdateGroups(groups, gapWaitTimeout)) }` lines (:1046-1048) that a Q5 fix touches. The edits are disjoint but adjacent.
- Q6 (re-poll backoff): Q2's oldText ends on the `} else {` (:961) that opens the mismatch/verification-failure path (:961-966). A Q6 oldText should start at :962 or be taken after Q2.
- Stage 3 (DifferenceOutcome): finishPollCycle is now the single end of a getDifference cycle (final difference, tooLong reset, AUTH_KEY_DUPLICATED skip). The seam should keep one such end. The Q11 path ends the cycle with the account still at a too-old pts.
- Docs, not touched by this group:
- audit §9 rows Q13, Q1, Q2, Q11, Q12 and Q4;
- audit §8 invariants: 'Every poll cycle ends with isUpdating = false' and 'Every committed replay's events are delivered once' (now true for Q4, still false for R1/Q9);
- StateSyncTestCase's doc list of pinned ids;
- followups.md: the 'Flow 3 pins only Q1…' and 'Q12 test: also assert…' bullets become obsolete.
Three tests are renamed: testDifferenceTooLongResetsAccountAndEndsTheCycle, testDifferenceAnsweredBeforeThePollContinuesIsDelivered and testResetInBatchCommitsAndDeliversEvents. The plan docs and the Q13 report title use the old names.
- Other groups adding tests to DifferenceCharacterizationTests: this group inserts three tests before `/// Flow 14, the ordering contract`. Use a different anchor or rebase on these commits.

### What the research verified

- Edits were checked mechanically by /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/opqueue/fixes.py, which applies every fix in order to `git show HEAD:` copies.
- Every oldText occurs exactly once in HEAD and exactly once in the tree the earlier fixes produced.
- The tree after each fix is under …/opqueue/stages/<n>-<id>/.
- The JSON in this output was generated from that script (dump.py → fixes.json), so whitespace-only lines are exact.
- TelegramCore typecheck: `xcrun swiftc -typecheck`, iOS 15 simulator target, the worktree's own bazel compile params (716 sources, -warnings-as-errors, the dependency modules from the state-sync output base), with the stage copies of AccountStateManager.swift and ResetState.swift. Exit 0 and zero diagnostics at:
- stage 1 (Q13 alone);
- stage 2 (Q13+Q1);
- stage 6 (all fixes).
Stages 3-5 were not typechecked separately; each is stage 6 minus later, independent edits (Q2 only calls Q1's helper).
- Test target typecheck at every stage (1-6): the stage's test files plus all other HEAD test files, against the worktree's bazel-out TelegramCore.swiftmodule, with -enable-testing. That module was built from this branch, and HEAD differs from it only in comments and docs. The production changes add one private method in a private class, so the module interface the tests see is unchanged. Exit 0 at every stage. The only diagnostics are the 2 pre-existing warnings (MultipartUploadTests.swift:42, StateSyncFixture.swift:473); the test target is not warnings-as-errors.
- Operator-level check of the Q13 fix: …/opqueue/ssk-sim/main.swift, built together with the worktree's SwiftSignalKit sources on macOS. It forces both interleavings:
- boundary 1: the inner answers on another queue while the manager queue is in the transaction's value block;
- boundary 2: an inner deliverOn followed by a 'replay' that finishes before the queue runs deliverOn's completion block.
Results over 3 runs of 201 iterations each:
- the old shape (trailing deliverOn + start(next:)) dropped the value every time at both boundaries;
- the explicit `queue.async` hop inside `next` kept it every time.
- Not run: no XCTest was executed. The worktree is read-only, and Make.py/bazel test would write convenience symlinks into it. GREEN and the quoted RED messages come from tracing the code and the harness (SignalRecorder.wait: 'condition not met; recorded N values'; fixture.wait: 'signal produced nothing in 10.0 s').
Recommended after applying: run //submodules/TelegramCore:TelegramCoreTests, then the in-process stress loop from the Q13 report on flow 3 and on a difference-replaying test.
- Read-only facts relied on:
- Network.request calls the engine's `add` synchronously on the subscribing thread (Network.swift:1420-1454), so getState is logged from the block that receives the tooLong result.
- resetChannels emits no UpdateState op, so a completed context cannot overwrite the account pts.
- replayFinalState filters addedIncomingMessageIds in the transaction (StateReplay.swift:537).
- Postbox addHole only indexes holes.
- fetchChatList yields nil only for dialogsNotModified (FetchChatList.swift:294).
- processEvents sends no request unless the events carry reportMessageDelivery or a qts ack with shouldKeepOnlinePresence (false in the harness).

## Group nse

### Order

Q13-extension, then Q3, then G4. Q13-extension and Q3 edit disjoint regions of standalonePollDifference (Q3: AccountStateManager.swift:1427-1430; Q13: :1484-1487 and :1489-1501), so they apply in either order. Landing Q13 first means the Q3 test already runs over the final delivery shape, and no test added later in that function can lose its result. G4 touches only Sync/UpdateInterpreter.swift and test files and is independent of both. A scripted applier (edits.py) checked that every oldText and test anchor occurs exactly once at HEAD 209e3654c1 and in the file as edited so far. Applying all three in this order to a fresh `git archive HEAD` tree reproduces the verified tree byte for byte.

### Cross-group notes

- Main-path Q13 edits pollDifference (AccountStateManager.swift :822, :915, :917), and Q1 edits the resetState branch of its start(next:). Both are in other functions of the same file and share no lines with this group's edits (:1427-1430, :1484-1501), so commits apply in any order. The audit's 'a fix must cover both :915 and :1487' is met once the main-path commit and Q13-extension have both landed.
- If the main-path fix uses option (a) (start(next:) with an explicit queue.async), both functions end up with the same invariant: no trailing deliverOn that an inline completion can overtake. Stage 3's fetchAndApplyDifference(policy:) must keep that invariant for both policies.
- The main-path Q13 group flips the pin in class PollResultLossCharacterizationTests and may edit the header doc of PollResultLossCharacterizationTests.swift. This group inserts one test at the end of DeliverOnOrderingCharacterizationTests, after testInnerFinishingAfterTheOuterCompletionKeepsTheValue. A textual conflict happens only if they insert at the same anchor.
- G1 (channelsToPoll sites) and any other fix in Sync/UpdateInterpreter.swift share the file with G4 but no lines (G4 touches :898-918 only).
- StateSyncApi.swift: G4 appends four factories right after updateNewEncryptedMessage, at the end of the Update section. A group that adds factories at the same spot will get a trivial textual conflict.
- PushCharacterizationTests.swift: G4's tests go after testInOrderPushIsAppliedWithoutRequests (flow 4), deliberately away from testResetInBatchCommitsButDropsEvents, whose last assertion the Q4 fix flips.
- Docs are left for the docs pass, not these commits. The spec's DifferencePolicy row (`differenceTooLong | account reset | preconditionFailure (Q3, until its fix)` in docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md) should say 'done, the app resets' for `.notificationExtension`. Audit section 6 ('preconditionFailure() on differenceTooLong (Q3)') is a dated record and stays as is.

### What the research verified

- The worktree is untouched (git status clean). All work is in /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/nse-trap/. edits.py there is the applier: it asserts every oldText and anchor occurs exactly once at HEAD and in the file as edited so far. plan.json is its dump, and the strings above are copied from it. No oldText contains a whitespace-only line: the Q13 edit is split into two edits for that reason.
- Typecheck uses xcrun swiftc -typecheck with the flags from the worktree's own bazel params for TelegramCore and TelegramCoreTestsLib, against the prebuilt deps in its bazel-out.
- TelegramCore with all three fixes: exit 0 and zero diagnostics under -warnings-as-errors (baseline is also zero).
- Test target: exit 0, with the same 4 pre-existing warnings as the baseline (the test lib does not use -warnings-as-errors).
- Runtime build: the two changed TelegramCore files were compiled to objects with the driver's own swift-frontend jobs (with -warnings-as-errors), and libTelegramCore.a was rebuilt from bazel's other 714 objects. The test lib was compiled and the xctest bundle linked with bazel's own link params, then run with `simctl spawn -s … xctest` on a temporary iPhone 17 / iOS 26.5 simulator, deleted afterwards.
- Fixed build: the full suite runs 348 tests with 0 failures (344 existing plus 4 new).
- The four new tests plus the NotificationExtensionPoll and DeliverOnOrdering classes passed 25 of 25 repeated runs.
- RED, with HEAD's TelegramCore and the new tests: the Q3 test stops at AccountStateManager.swift:1429 with a Fatal error, and the G4 tests at UpdateInterpreter.swift:902 and :915. Each is a SIGTRAP, exit 133. These trap lines match HEAD, which confirms bazel's objects were built from the split sources. The only later source commit, 24e7330e02, adds three comments.
- Q13 extension, scratch-only diagnostic (not for commit): with a 0.1 s stall on the manager queue right after the extension's replay transaction starts, HEAD's shape loses both Bools (nil, nil) in 10 of 10 runs while both replays commit. The fixed shape delivers false and true in 10 of 10.
- Not verified:
- A real `Make.py test --target //submodules/TelegramCore:TelegramCoreTests` run; the worktree is read-only.
- Separate compiles of the intermediate commits. The edits are in disjoint regions, and only the final tree was built and run.
- Telegram-Mac `swift build`. followups.md says it does not resolve here; no public API changed, only function bodies and test files.
- Notification-extension behaviour on a device.
- Whether the server ever sends dialogPeerFolder in these updates.
- No new files, so the Postbox import guard (PostboxImportCheck.py) is unaffected; the edited test files already import Postbox. No persisted encoding, availability-gated API or UIKit is touched. No new closure has the Swift 6.4 miscompile shape: `result` is a let, and there is no capture list.

## Group events

### Order

R1, then R2, then R6 (the stage-7 list order). They do not depend on each other. R1 and R2 both edit AccountIntermediateState.swift, but in separate regions: R2 touches branch() at :304-306 and R1 touches union at :1063-1135. R6 edits StateReplay.swift only. Each fix adds its own new test file, so applying them in any order also works, and each oldText stays unique after the other fixes are applied. Per-commit runs confirmed this order: with R1 alone only the R2 and R6 tests fail, with R1+R2 only R6 fails, and with all three everything passes.

### Cross-group notes

- Seam 7 (stage 3) says union 'keeps its current merge rules'. Once R1 lands, those are R1's rules: stage 3 must keep the per-field policies these tests pin. Removing the init defaults then (seam 7) has to spell every field at AccountStateManager.swift:181, 434, 965, 981, 1053 and 1056 and in WebpageUpdateEventsTests.
- No edit here touches AccountStateManager.swift, so there is no textual conflict with the Q13 fix (the deliverOn hops at the pollDifference completion around :915/:935). The Q13 fix decides whether the slice events reach `union` at all; R1 decides what survives the union. Q1/Q4 fixes that carry events through union rely on R1's lossless merge.
- G1 (scheduling polls at the seven `channelsToPoll[peerId] = nil` sites) increases how often a pushed batch polls channels, and with it the pre-R2 duplicate-alert frequency. Land R2 with or before G1.
- C-group changes to pollChannel, resetChannels or the branch/merge sites (UpdateInterpreter.swift:1331/1348, AccountStateManager.swift:707) must keep branch()'s new rule: lists that merge() appends whole start empty in a branch.
- R6 edits StateReplay.swift around :1779 and :1818 only (the UpdateStory case). A replay fix elsewhere in that file will not conflict textually.

### What the research verified

- This was not a `Make.py test` run, and no Bazel build or worktree file was touched.
- Every edit was applied by a script (/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/events-replay/apply.py, strings in edits.py there). The script asserts each oldText occurs exactly once in `git show HEAD:<file>`; the edits in this output are those strings.
- Production typecheck: all TelegramCore sources were typechecked against the worktree's own prebuilt dependency modules (bazel output base 4616d1b5…) with -warnings-as-errors. HEAD was clean, and so was the tree with R1+R2+R6 applied (exit 0, no diagnostics, about 9.5 min each).
- The per-commit trees (R1 only; R1+R2) compiled their changed files as primary files with no warnings.
- Tests typecheck: all 46 test files (43 at HEAD plus the 3 new ones) were typechecked against the worktree's prebuilt TelegramCore.swiftmodule. The new files emit no warnings.
- Hand-run setup, part 1 (inputs): the test library was compiled from the scratch tree. The bundle was linked with Bazel's own TelegramCoreTests link params against the worktree's prebuilt libTelegramCore.a, built at 02:53. That archive equals HEAD's code: 24e7330e02 is the last commit touching submodules/, and the later commits are docs only.
- Hand-run setup, part 2 (fixed variants): AccountIntermediateState.swift.o and StateReplay.swift.o were compiled with `swift-frontend -c` (primary files, rest of the module as secondaries, same flags without -g) and swapped into a copy of the archive with `ar -r`. Exported symbols matched the prebuilt objects apart from 4 compiler-emitted helper symbols.
- Hand-run setup, part 3 (running): the bundle ran as a logic test via `simctl spawn -s`, as Bazel's runner does, on a scratch iPhone 17 / iOS 26.5 simulator that was created for this and deleted afterwards.
- RED on HEAD: the 7 new tests give 25 assertion failures, identical in 6 runs. The controls inside the harness tests pass on HEAD.
- GREEN, per commit: with R1 only, the full suite (351 tests) fails only the R2 and R6 tests (11 failures). With R1+R2 only R6 fails (3 failures). With R1+R2+R6 the result is 351 tests, 0 failures, exit 0, in 7 full-suite runs. The 7 new tests passed 20 out of 20 runs.
- Pre-existing flake, not caused by these fixes: one full-suite run on the UNFIXED HEAD bundle failed PushCharacterizationTests.testInOrderUpdatesCombinedIsTreatedAsAHole. isUpdating recorded [true, false, true] and never returned to false (10 s timeouts at :125/:126), which is the Q13 wedge shape. The test re-ran 10 of 10 clean on HEAD.
- Postbox import guard: TelegramCore and test sources are out of scope (build-system/Make/PostboxImportCheck.py:18-19, :225). The new tests' `import Postbox` needs no AllowedImporters.txt entry, and none of them uses `.postbox`.
- Not verified: a Bazel `Make.py test` or full build, and the Telegram-Mac SwiftPM build (it does not resolve in this repo, per the followups). The public API is unchanged: every touched declaration is internal.
- Scripts and logs are in /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/events-replay/ (tc-core.sh, head.log, fix.log, run/*.sh, run/red-*.log, run/green-all.log, run/repeat-*.log).

## Group channels

### Order

C2 -> C3 -> C11, in severity order (medium, medium, low). The three fixes touch disjoint files and share no lines:
- C2: Sync/ChannelPolling.swift and ChannelSyncCharacterizationTests.swift.
- C3: Holes.swift and the new ForumHistoryFillTests.swift.
- C11: Sync/SyncResolve.swift and the new ChatListForumThreadsTests.swift.
None of them adds a declaration, so any order applies and compiles.

Within each commit, write the test first and confirm it fails on HEAD, then make the production edit. For C2, the pin flip and the three inserted tests go in the same commit, because the flipped test uses the payload helper that the flip adds.

### Cross-group notes

- C1 (reset replay monotonicity): after C2, the asynchronous reset state also carries the AddMessages(.Random) targets, UpdatePeer ops and ResetForumTopic ops produced by resolveAssociatedMessages. A per-channel stale-write filter in the reset replay must keep them; they are not channel-state writes.
- C10 (duplicate forum-topic requests): after C2, the view poll's second resolveForumThreads result is no longer discarded. Its duplicate ResetForumTopic ops and topic top messages now reach the replay; they are harmless (idempotent) until C10 dedupes them. C2 does not change the request count.
- Q12: testChannelResetStoresFetchedReplyTarget avoids drainOperationQueue because the queue may not restart after an async reset replay. A Q12 fix does not break the test: the isUpdating [true, false] wait still holds, and only its comment becomes conservative.
- Q13: none of these edits touch AccountStateManager. The new tests start through pollDifference like every harness test, so they share Q13's remaining stall risk until Q13 is fixed.
- Follow-up outside this group: on the poll and reset paths initialStoredMessages is empty, so resolveAssociatedMessages fetches targets that are already in Postbox, and after C2 re-stores them. Stopping that is a separate change.
- Nothing here edits the issue rows in docs/state-sync-audit-2026-10.md or the state-sync notes in CLAUDE.md. Whether fix commits should also mark their audit rows fixed is for the orchestrator to decide.

### What the research verified

- No test was executed: there was no Bazel or simulator run, because the worktree is read-only and the bar here is a scratch typecheck. Every RED and GREEN statement is a prediction from the code paths. The synchronous-reset test drives a path that no existing harness test covers.
- Canonical texts are in /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/channel-resolve/plan.json, with the full plan in structured_output.json beside it. The patched files are under fixed/submodules/TelegramCore/ in that folder, and gen.py there produced and checked plan.json.
- gen.py checked that every oldText occurs exactly once in its file in the worktree at HEAD, and that applying all edits, the pin flip and the C2 test insertion reproduces fixed/ byte for byte.
- Production typecheck (tc-core.sh): xcrun swiftc -typecheck of all 716 TelegramCore sources against the prebuilt dependency modules in the main checkout's bazel-out. Flags come from research-tmp/argscore.txt plus -warnings-as-errors, as Bazel builds TelegramCore.
- HEAD: exit 0, no diagnostics.
- Fixed, with C2, C3 and C11 applied together: exit 0, no diagnostics.
- Control, HEAD plus a warning-only file: exit 1, so the script does report warnings as errors.
The fixes were only typechecked together. Each adds no declaration and touches a different file, so each also stands alone.
- Test typecheck (tc-tests.sh): TelegramCore.swiftmodule was emitted with -enable-testing from fixed/, not taken from the prebuilt master build. All Tests/StateSync/*.swift, including the flipped test and both new files, were then typechecked as a test module: exit 0.
- The only diagnostic is the existing warning at StateSyncFixture.swift:473; the test library is not built with -warnings-as-errors.
- Positive control: a file calling resolveMissingPeerChatInfos resolved. That function is internal only at HEAD (private on master), so the emitted HEAD module was the one used.
- Negative control: a deliberate type error was reported.
The tests use no API that the fixes change, so they also compile against HEAD, which the RED step needs.
- The dependency modules (Postbox, SwiftSignalKit, MtProtoKit, TelegramApi) came from the main checkout's master build. Its TelegramApi schema differs from HEAD's by 17 lines (exportedNoPaidMessagesToken, shareTheme*, star-gift deposit/withdraw/display). None of those lines is a constructor the tests build (user, channel, message, messageReplyHeader, forumTopic, messages.forumTopics, messages.channelMessages) or a function they compare (channels.getMessages, messages.getForumTopicsByID).
- Checked by reading the code:
- JSON(dictionary:) maps a Swift Bool through its JSONValue conformance, so seedAppConfiguration([... : true]) stores the kill switch. The sync test also asserts this as a precondition.
- _internal_requestMessageHistoryThreads sends nothing for a broadcast channel (see flow 10's existing request log).
- AddMessages(.Random) never counts as an incoming or notified message in replay.
- InsertExistingMessage updates an existing message (the C2 re-store risk).

## Group gaps

### Order

G1 first, then G2, the order the audit and the spec list them in. The two touch disjoint files. G1: Sync/UpdateInterpreter.swift and ChannelSyncCharacterizationTests.swift. G2: Sync/SyncSequencing.swift, UpdateMessageService.swift, PushCharacterizationTests.swift and a doc comment in StateSyncApi.swift. They share no lines and do not depend on each other, so either order works, and each commit type-checks on its own (verified). Within each commit, flip the pins and add the new tests first (RED), then make the production edits. In G2, the newTests block carries the private pushAndSettle helper that both flipped tests call, so it lands in the same commit as the flips.

### Cross-group notes

- Spec section 2 (docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md:121-127) describes the stage-3 seams as encoding today's buggy behaviour: SequenceSpan with qts/seq `local >= end + count`, the updatesCombined `count = seq - seqStart` with a G2 comment, and ChannelRecoveryRequests.noteUnknownChannelState(_:) as a documented no-op for the seven G1 sites. Now that the fixes come before stage 3, the seams must encode the fixed rules: `local >= end` for pts, qts and seq; `count = seq - seqStart + 1`; and the seven sites call requestPoll(_:ptsHint: nil), which is what this group's requestChannelPoll(_:) becomes.
- StateSyncTestCase.swift's header comment lists G1 and G2 among the defects the harness pins (`(Q1, Q4, Q5, G1, G2, C2, Q8, Q12)`). Every fix group would conflict on that line, so update it once at the end of stage 7 rather than in each fix commit. The audit's section 5 table and section 9 rows, and the plan's copies of the test files under docs/superpowers/plans/2026-10-14-state-sync-foundation/, still describe the old behaviour and the old test names; per the spec the audit stays a dated record.
- G1 sends more traffic into the asynchronous channel reset (difference path, app) and the synchronous resetChannels (extension, or parallel reset disabled). That raises the reach of C1, Q9, Q12, C6 and C2. The new testUpdateForChannelWithoutStateInDifferenceResetsChannel ends with Q12's unstarted events still queued and does not assert them; it observes completion through isUpdating, so the Q9 and Q12 groups should run it after their changes. Its assertions (request log, stored post, ChannelState, cleared invalidatedChannels) should survive both fixes.
- G1 also opens new ways into Q4 (pollChannel CHANNEL_PRIVATE/INVALID sets shouldPoll, which drops the batch's events) and C5 (pollChannel retries every other error forever at the head of the queue); fixing those reduces G1's new exposure. The G1 tests go through pollDifference, so like every poll test they are subject to Q13's boundary-2 stall (~1/5000) until the Q13 fix lands.
- G2 removes gap waits for duplicate qts/seq updates and in-order updatesCombined, so Q5's drop window opens less often. Q5's own test (testGroupsArrivingDuringGapWaitAreDropped) uses a pts hole and is unaffected.
- Not done here, though the G1 verdict flags it as the precondition: resolveMissingPeerChatInfos still never emits updateChannelState for a dialog that carries a pts. That is how a member channel ends up with stored messages and no ChannelState. It is a separate change for whoever owns it.

### What the research verified

- The tests were type-checked but not run: the worktree is read-only and a Bazel test run writes into it. RED and GREEN were traced through processUpdateGroups / collectUpdateGroups / replaceOperations / pollChannel / addAsyncResetChannels / verifyTransaction / replay, not observed. Run them with: source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache test --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
- Every oldText and pin-flip oldText was checked by script to occur exactly once in `git show HEAD:<file>`; each newTests anchor was checked to occur once in the edited file. All edits were applied to scratch copies under /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/{g1,g2,both}/ by /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/scripts/apply.py. The edit definitions are /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/scripts/edits_g1.py and edits_g2.py in the same directory, dumped verbatim to /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/g1.json and g2.json, from which this output was copied.
- Production type-check: `xcrun swift-frontend -frontend -typecheck` with the modified files as -primary-file and the other TelegramCore sources (716 in total) read from the clean worktree (= HEAD). Flags and dependency modules come from the worktree's own bazel-out (/Users/isaac/Library/Caches/bazel/_bazel_isaac/4616d1b5564ccc4fc6f9b95248a1c703/…/bin/submodules/TelegramCore/TelegramCore.swiftmodule-0.params, the 02:52 build), with -warnings-as-errors, -enable-testing and -DDEBUG. Results: G1 alone, G2 alone and both together exit 0 with no diagnostics. A full-module `swiftc -typecheck` baseline at HEAD with the same flags also exits 0 (~10 min). Args are built by scripts/mkargs.py and scripts/frontend.py; logs are fe-core-g1.log, fe-core-g2.log, fe-core-both.log and core-base.log, all in /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/.
- Negative controls prove the checks are real. A String-to-Int assignment inside finalStateWithUpdatesAndServerTime's switch, and an unused `let` (a warning, turned into an error by -warnings-as-errors) in UpdateMessageService, were both reported. In the test type-check, an unused `let` in PushCharacterizationTests produced a warning.
- Test type-check: the modified ChannelSyncCharacterizationTests, PushCharacterizationTests and StateSyncApi as primaries, with the other 40 TelegramCoreTestsLib sources, against the prebuilt TelegramCore.swiftmodule from the same bazel-out. Exit 0, no warnings (fe-tests-both.log). This is valid because neither fix changes a declaration the tests can see (the helper is a local function).
- /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/gaps/semantics.swift (built and run on macOS, prints ok) confirms four things: `d[k] = nil` on `[Int: Int32?]` leaves the key absent; the helper inserts `.some(nil)` once and keeps an existing pts hint; the tail's `if let maybePts = channelsToPoll[id]` reads nil for it; and the skip/apply/hole table for qts, plain seq and combined containers is right before and after the fix, including the straddling case, which is a hole.
- pts is unchanged and correct. Its skip is `local >= end` and its apply `local == end - count`, so a multi-count pts update that straddles local is a hole (getDifference), not the protocol's ignore. G2 gives qts and seq the same posture. updatePts from updateShortSentMessage, (pts, ptsCount), follows the same rule.
- Plain `updates` containers with seq != 0 after the fix, range (seq, 1): local == seq - 1 applies (unchanged; testInOrderSeqContainerIsApplied is the control), local >= seq skips (was a hole; testSeqDuplicateIsSkipped), and local < seq - 1 is a hole (unchanged). seq == 0 containers stay date groups. EphemeralMessages.swift:293 rebuilds updatesCombined with the same seqStart/seq, so it gets the corrected encoding through UpdateMessageService.
- No other code reads seqRange or qtsRange (grep over Sources and Tests). No other test pushes qts or seq != 0 updates, and none hits the seven G1 sites except the flipped test: flow 10 uses updateChannelTooLong (:179, already correct), and flows 8 and 11 use channels with a ChannelState. So no other characterization test should change.
