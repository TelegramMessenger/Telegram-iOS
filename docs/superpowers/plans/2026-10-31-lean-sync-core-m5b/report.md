# Lean sync core M5b: report

Branch `state-sync`, worktree `telegram-ios-state-sync`, from decision 0 through c0bc301e67. Not pushed; master not
merged. Ledger: `ledger.md` beside this file.

## What M5b did

- **Decision 0, both paths:** T-1 (a thread's final close ran one id too far), V-1 (a tagged view untagged posts before
  confirming them), V-2 (`invalidatedPts` could go down), S-1 (calendar pages skipped D2 and the answer-age rule).
- **Task 1:** the machine got the `opener`, `sparse` and `validation` sources, ranked
  opener < view < sparse < thread < preload < validation, and the `validates` shape flag.
- **Tasks 2–4, the model and proofs:**
  - The history world gained revalidation: `validate`/`unvalidate` choices, a record's `found`, and the validation
    commit.
  - `history_agrees_always` holds with it (`HInv.commitValidate`, `RecOk.found`).
  - New: `history_revalidated_reachable`. From every reachable world whose core runs, quiescent steps reach one with no
    viewed hole and no stored unverified id outside holes. Its measure: holes first, then the ids to validate plus a stale
    weight. Its invariants: unverified ids are stored, and a chat is viewed once.
  - One modelling change: a deleted message's unverified tag goes with it, as in Postbox.
  - AxiomCheck covers 7,624 theorems: standard axioms only, no `sorry`.
- **Task 5, revalidation on the core path:** channel views hand their batches to the machine.
  - Batches are shared across views by key (V-6) and retried on the machine's timer (V-5).
  - Writes are guarded by gap epochs and hole additions (V-7).
  - Found posts are written and stamped (V-4); `notModified` stamps, threads too (V-3).
  - Scheduled and quick-reply validation stay where they were.
- **Task 6, the thread opener on the core path:**
  - Its fill is an awaited `opener` want, guarded and closed by the machine (T-3, T-5). It goes beside
    `getDiscussionMessage` when the thread is known locally (I-4), else after it.
  - `getDiscussionMessage` retries transient errors (T-4).
  - The new `occupied` shape flag stops an empty page from closing a thread that has comments (T-2).
- **Task 7, the shared-media list on the core path:** an awaited `sparse` want (S-4). A fill that ends for good frees
  `loadingHole` (S-2); one that closed nothing keeps the placeholders (S-3).
- **Task 8, truth sessions:** comment threads, pinned messages, `getReplies` and the pinned search. Each opened
  thread and pinned list is judged at the end, and revalidation runs through the machine on the core path.
- **Task 9:** `HistoryRulingsM5bTests`, one test per ruling on both targets.
- **Task 10:** the final review's fixes:
  - I-1: a tagged view now deletes a post the server no longer has, instead of untagging it.
  - I-2: a found post is written from the server's copy before it is stamped.
  - I-3: `occupied` applies to an empty page only.

## Gates

Final gate at full sizes, with the review fixes (06:44–07:16):

| Check | Core path | Old path |
|---|---|---|
| TelegramCore suite | 1000 tests, 0 failures | 1000 tests, 0 failures |
| Truth, small | 299/299 | 300/300 |
| Truth, large | 100/100 | 100/100 |
| Flips, 1–200 | 0 failing | 0 failing |

The debug build, the Lean targets, the model diff (1000/1000) and the world runs passed. The core's size is 657,648 bytes
by M0's probe (M5: 657,456). The framework's release size was not measured, per your "ignore the size budget".

## For the owner

1. **F-1: a channel post could be lost on both paths. Fixed (owner, 2026-10-31: "Go ahead with 1–4").** A channel's
   too-long answer started its gap hole above the newest stored message when the channel had no anchor
   (`synchronizedUntilMessageId`). A thread's fill, the pinned list or a reply target store messages newer than ones the
   channel missed, so the missed ones were never stored and under no hole (core seeds 172, 227; old seed 27, there
   through a truth-server bug: `inputMessageReplyTo` answered with the message itself).
   - The hole now starts just above the anchor, at 1 without one; dialogs that create a channel's state record the
     dialog's top as its anchor (`docs/state-sync.md` rule 31). A channel without an anchor pays one fill of its
     history after a too-long answer.
   - Lean: the history world has the anchor, messages a channel missed, other fills' writes and the too-long answer;
     `history_agrees_always` holds with them (`HInv.tooLong`, `SyncOk`), and a model test shows the old anchor loses a
     message.
   - The truth server answers reply targets; sessions draw the thread-open step, and the thread and pinned steps run
     on both targets.
2. **F-2: an open thread re-asked a hole it had filled. Fixed (owner, 2026-10-31: "Go ahead with the fix").** M5's
   thread source on the core path (`4416b8a34e`): the thread's chat view takes its holes from
   `ReplyThreadHistoryContextImpl`'s `state.holeIndices`, which the context read again from the store only when its hole
   entry changed. After the machine's commit the view kept the filled hole, its entry never changed, and the machine
   asked it again after every 20 s pause. The context now reads them again after every commit of its thread
   (`historyThreadCommits`). Simulator, cold thread, core path: each upper hole filled once and withdrawn a second after
   its commit, no repeat.
3. **I-4: one more round trip on a known thread. Fixed (owner, 2026-10-31: "Go ahead with the fix").** The core path
   waited for `getDiscussionMessage` on every open, also when the thread was known locally. Now the opener's machine
   want for a known thread goes in the same turn (`replyThreadCorePlan`), kept only if the answer names that thread
   and anchor. A cold open stays sequential, the cost decision 2 accepted (measured: old 431 ms, core 486 ms).
   Simulator, a known thread whose window was not cached (`contest/462?comment=277780`): the core path's fill went out
   with `getDiscussionMessage`, before its answer, and was accepted; from the request to the opener's end the core
   path took 407 and 536 ms, the old path 413 and 393 ms. The spread is getReplies' latency (330 vs 468 ms on the core
   runs).
4. **The thread and pinned steps run on both targets** since the F-1 fix. Old-path seed 213's Postbox-lifetime failure
   was the truth harness: the download session answered only getHistory and getMessages, so a preload fill's detached
   follow-up (reply targets by channels.getMessages) was never answered and kept the Postbox. Fixed: every request name
   is answered there.
5. **The simulator check was not complete.** Done: cold and cached thread opens, a scrolled thread, and a channel
   too-long. Not seen: revalidation itself (no channel with posts stored before a too-long was at hand) and the media tab
   (UI not driveable in the time). Both sims are back Off and shut down.
6. **Minors from the review:**
   - M-1: a comment link to an uncached post no longer prefetched the post. Fixed (owner, 2026-10-31: "Go ahead with
     the fix"): on the core path the post goes in the first turn of the sequential open too.
   - M-2: a reopen within 20 s of a guarded opener fill waited out the pause. Fixed (owner, 2026-10-31: "Go ahead
     with the fix"): a new opener want ends its own entry's pause.
   - M-3: overlapping batches while scrolling could ask again for posts just validated. Fixed (owner, 2026-11-01:
     "the rest accept recommended too"): a view keeps a batch it handed over while any of its posts is still to
     validate, and cuts only the rest into new batches.
   - M-4: a definite validation error retries every 20 s while the view lives (the old path backs off to 60 s).
     Accepted as it is (owner, 2026-11-01).
   - M-5: a bot-with-forum's media list was thought to get one unneeded confirmation. It does not:
     `historyFillCandidates` reads no candidates for a bot with a forum, so only a Postbox read is spent. No change;
     a test pins it.
   - M-6: an old calendar answer left days blank until the next load. Fixed (owner, 2026-11-01): the page is asked
     again after `FetchedAnswerAge.staleRestartDelay`, on both paths.
7. **Not verified first:**
   - New core-path tests were not run against the code without the change (RED) first.
   - The opener and the media list need an `Account`, which the test harness lacks; their core paths are tested through
     the host API.
8. **Carried over:** master not merged; push permission; M5c (topic lists) is next in the plan.
