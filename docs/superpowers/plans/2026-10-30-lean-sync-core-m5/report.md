# Lean sync core M5: the report

M5 is done on `refactor/state-sync` (worktree `../telegram-ios-state-sync`), through this commit. Every ruling, RED and
GREEN, gate and measure is in `ledger.md` beside this file.

## What M5 delivers

- **Message history as the core's own decisions.** A history machine (`SyncCore/History/`) beside the account's, the
  channels' and the chat list's:
  - wants from three sources: the views' holes, the thread contexts' (by peer *and* thread, H-f) and the preloader's
    (three slots, H-g);
  - one fill per (peer, thread, space) key: a request, the stored candidates' read and confirmation where the kind
    confirms, then the commit;
  - the 20 s pause of an ended entry; transient failures back off with the account's curve; a definite failure, or a
    request that cannot be built (H-a), ends the fill and pauses its entry;
  - a key nothing wants any more cancels its fill, not a running commit (H-b);
  - a want stops a lower-ranked source's fill on its key unless it is committing or of the very entry wanted, so
    neither the preloader nor a thread context holds a view's fill (the final review's I-1);
  - a commit that raced a gap is asked again after the backoff, not the pause; a cleared history ends its peer's
    pauses (`resetPeer`, M-4).
- **Every request kind with `getHistory`'s bounds** (H-e), sent once; the core owns the retries.
- **Guarded commits.** On the core path a page's commit closes the machine's range only when:
  - it lies inside what the page justifies (`filledRange`, the host's own);
  - on a chat that confirms, every stored candidate inside it was asked and answered;
  - no gap was written over the peer since the request went out: no account reset or channel too-long or reset
    (the epochs), and no hole added over the range by any writer (Postbox's record of hole additions, the review's I-2).
  A failed confirmation closes nothing (H-c).
- **The extraction.** `fetchMessageHistoryHole`'s request building and `storeAndCloseHole` are extracted unchanged;
  the old path calls the same pieces with its own bounds.
- **Decision 0 (H-v), both paths:** a failed revalidation confirmation deletes nothing, revalidation's answers pass
  the recent-deletion filter and `FetchedAnswerAge`, and a channel post a batch left unsettled is asked again only
  after a backoff (M-3).
- **M3's follow-up 1:** the channel machine's view poll is its own want, so view polls end with the last view.
- **The proofs over history.**
  - Safety: `history_agrees_always`. Outside its holes and unverified ids a chat's store agrees with the server,
    whatever the machine plans: the host's guard is what the theorem rests on. It covers every shape the views and
    the preloader ask but live locations: downward to 1, upward, and around an anchor (`window_around`, M-2).
  - Liveness: `history_synced_reachable`. From every reachable history world whose core runs, quiescent steps reach
    one where no viewed chat has a hole.
  - `Proofs/Trailing.txt` is empty. 7,394 theorems on the standard axioms only.
- **The truth server's history:** fills through the core's wants, preload steps, and flips with every history step on.

## Gates

The final gate after the owner's answers, the minors and the simulator check's fixes (`build-input/m5-t11-gate.sh`, logs
under `build-input/m5-t11/`):

| Check | Result |
|---|---|
| TelegramCoreTests / core target | 973 / 973 tests, 0 failures (50 / 3 skipped) |
| Debug build (`debug_sim_arm64`) | ok |
| Truth with the extension and history's steps, core small 1-300 and large 1-100 | all ok: small's tally 299 is seed 65's line split by another test's output, every chunk `failing=0`; large 100/100 |
| Truth, old small 1-300 and large 1-100 | 300/300 and 100/100 |
| Flips 1-200 with the extension and every history step, both targets | 0 failing |
| Lean: lake build; Bazel `ModelProofsTest`, `SyncCoreProofsCheck`, `ModelLeanTests`, `SyncCoreLeanTests` | green; 7,440 theorems on the standard axioms only (`ModelProofsCheck`'s stamp); `Trailing.txt` empty |
| World runs native: account 1-20000, channels small 1-2000; model diff 1-1000 | all ok (6,487 resets and 7,006 rejections, M4's counts) |
| PostboxTests | 246, 0 failures, at the I-2 commit; skipped here (Postbox unchanged since) |
| Simulator check | done (below) |

The gate ran 23:07-23:25 (`build-input/m5-gate-full.sh final`, its bazel, native and truth tracks overlapping, the truth
runs one at a time). Its first attempt, with both truth runs at once, booted eight simulators beside the other
sessions' and crossed the user's 4,000-process limit: nothing could start until a reboot. Logs: `build-input/m5-gate-run/final-1030-2307/`.

Before them, after the review fixes at 99add395fd: the same gate green (both suites 970, truth and flips all ok), and
the commits `cd33ba0878` and `99add395fd` each gated on their own (ledger).

## Size

The owner, on this report: "Ignore the size budget." The core, by M0's probe, adds 657,456 bytes (568,512 at M4; the
history machine 72,336, M3's follow-up 1 16,512, the fixes since a few hundred). `SyncCoreBudgetGate`'s limit stays
672 KiB (`Budget/check_budget.py`), and the core is not shaken. `release_sim_arm64`'s `TelegramCoreFramework`, as
packaged in the `.ipa`, at 7231c8a64e: 20,300,272 bytes, +225,664 over M4's, all of it M5's (no master merge since M4).

## The final review

A fresh reviewer read the plan's Review Focus verbatim and every ruling, at 7231c8a64e, and found nothing Critical.
Everything it found is fixed:

- **I-1, Focus 3: the preloader held a view's fill.** A want now stops a lower-ranked source's fill on its key unless it
  is committing, or of the very entry wanted (that fill is the want's own request: stopping it only sends it again,
  which the simulator showed). Pinned by `HistoryTests.lean` and `testAViewsHoleStopsAPreloadFillOnItsKey`.
- **I-2, Focus 1 and 2: the H-d guard missed other hole writers.** Postbox records its last hole additions in memory;
  the commit refuses a range one intersects. A hole-set comparison would miss a missed-id gap over ids already in the
  hole. `testAHoleAddedDuringTheFillIsNotClosed` on both targets, `HoleAdditionsTests`.
- **M-1: a bot's forum flag read once per session.** Every fill rereads it; a change re-wants the user's holes.
  `testABotWhoseForumWentAwayIsConfirmedAndClosed`.
- **M-2: the Swift guard checked less than the model's `closeOk`.** The theorem now covers what Swift closes:
  `safeShape` takes around with a count of 2 to 100, and `window_around` proves every close `closedBy` makes of an
  around page (the span, `aroundHoleFillRange`'s inferences, the sparse rule, an empty page), with the world's server
  answering its `count` and `offset_id_offset`. Live locations stay outside: they close on the server's word alone.
- **M-3: decision 0 promised a backoff before an unsettled revalidation is asked again.** It now has one (1 s,
  doubling, at most 60 s), on both paths. RED first: 8 sends in 0.8 s with a view emitting every 100 ms.
- **M-4: `resetPeerHoles` did nothing on the core path.** The machine takes `resetPeer`, which ends the peer's pauses.
  `testAClearedHistoryIsAskedWithoutThePause`.

The new tests were run RED only for M-3 (ledger).

## The simulator check

Done on F2DEBEEA and K2 (one account, "Ali F", on two devices), both on the core path through Debug Settings' override,
set by a DEBUG launch argument the build gained for this (`-leanSyncCore on|off|key`, `-ptsTotalLimit <n>|none`, logged
as "StateSyncDebug"), driven with `-debugOpenUrl`, `-resetCommentsCache` and `axe`:

1. **A chat opened at a message:** `t.me/durov/50` and `t.me/telegram/150`, the around fill shown in 2 to 3 s.
2. **Scrolled up:** a channel from its newest post back past the stored range; the older ranges filled.
3. **A thread:** a comment thread after its cache was cleared; one `getReplies`, keyed by peer and thread.
4. **Preload from the chat list after a real gap:** F2DEBEEA offline under a pts total limit of 5, K2 posting 12
   messages, then F2DEBEEA's `differenceTooLong`, the core's reset, the preloader's holes filled through the machine;
   Saved Messages showed every message.

It found three defects of the core path, fixed and pinned before the final gate:

- **An opened post waited 21 s.** An unjoined channel's first poll answers too long while the open's around fill is in
  flight; Task 6's channel-gap epoch guarded the commit and the entry paused 20 s. Such a commit now answers `raced`
  and is asked again after the backoff (`testACommitThatRacedAGapIsAskedAgainAtOnce`). That still cost about 2 s over
  the old path's single request, which the next section removes for channels.
- **A thread's request went out four times.** The views and the thread context withdraw a hole for a moment while a
  fill's write rewrites the holes, and H-b cancelled the fill each time. The host now unwants after a 1 s grace; a
  want of the very entry a lower-ranked fill runs no longer stops it.
- **The grace's first version fed wants before storing the entries**, so a start answered `unavailable` and paused 20 s.
  Fixed before the gate; seen only on the simulator.

Afterwards both sims were set back to the override Off and F2DEBEEA's pts total limit override to nil, checked by the
next launch's log.

## A channel page sent before a gap (after the report)

The owner asked whether the formal model could keep the open-at-a-post case safe and fast. It can, for channels:

- **The rule.** A page sent before a gap may still write on a chat that does not confirm, when its range is one its
  page justifies and ends below the store's next id when the page was answered (an id made since is at or above it).
  Its ids are then unverified: the Swift host's channel `invalidatedPts`, below which a shown message is revalidated.
- **The proof.** `history_agrees_always` holds with it. Every page record carries its `next` and a new invariant
  (`StaleOk`): every server id below `next` that the page justifies is in the page or stored. New messages, deletions,
  gaps and other commits all keep it, so it survives the gap the page raced. `HInv.commitStale` keeps the whole
  invariant. Liveness is unchanged (gaps are never quiescent steps). 7,458 theorems, standard axioms only.
- **Swift** (`syncCoreHistoryStaleCommitAllowed`): on a channel whose fill does not confirm, not a live location,
  when nothing the page stores can be a ghost the gap hid, and its range ends at or below the stored top or the page's
  highest id when the request went out. Not a ghost: its pts is below the channel's `invalidatedPts` (revalidated), or
  the channel was invalidated since the request went out (`invalidatedPts` rose, or the channel's own gap epoch moved),
  so the page was fetched after the gap's snapshot. Private chats and basic groups keep the `raced` retry, and so does
  any range that reaches the top.
- **Tests:** four `LeanSyncCoreHistoryTests` (a page revalidated, a page newer than the gap, a page after a real core
  too-long commit at an unchanged `invalidatedPts`, and one refused when nothing would revalidate it), RED first where
  the code existed; world tests for each branch.
- **The simulator:** on `t.me/tginfo/3000` and `t.me/BotNews/50` and `/40`, the open's around fill raced the channel's
  first too-long poll and wrote on its first answer, about 0.6 s after it was sent. It used to take a second request
  and about 2 s more. Its first version refused pages fetched after the poll's snapshot, and the simulator showed it;
  the clause that covers them is pinned by its own test.

Its gate (`build-input/m5-gate-full.sh final`, 00:58-01:18): both suites 977, 0 failures; truth core and old, small
1-300 and large 1-100, all ok (core small's tally 299 is seed 65's split line, every chunk `failing=0`); flips 1-200 0
failing on both targets; Lean 7,458 theorems; world runs and model diff ok; debug build.

## For the owner

1. **The instrumentation stays in the build**: the DEBUG launch arguments (AppDelegate, DEBUG only) and the history
   log lines (fill source, commit, want, unwant, cancel). Say if you want either dropped.
3. **Carried over:** master; the device checklist; the `release_arm64` development certificate; push permission; the
   earlier reviews' minors (M4's report). A known flake: `ChannelRulingsTests.testAPrivateChannelIsExcludedFromLaterResets`
   on the old path.
4. **M5b's list** stands: H-h (ratified), revalidation as the core's request, `SparseMessageList` and the calendar,
   topic-list holes.

## Rulings

Every `Ruling:` line of `ledger.md` stands as written. These are the ones with a cost if wrong:

- **Task 3, the host's guard is the safety.** `history_agrees_always` holds whatever the machine plans; a wrong plan
  only fails to close.
- **Task 6, keys by namespace.** Two namespaces of one peer are two keys. Cost: at most one more concurrent fill.
- **I-2's record of hole additions.** An addition another fill's commit makes over leftover ids inside this fill's
  range guards it once; it is then `raced`, asked again after the backoff.
- **I-1's preemption.** A preload fill is restarted from its request when a view arrives. Cost: one request more.
- **M-2's assumption.** Around closes rest on the server's `count` and `offset_id_offset` meaning what
  `aroundHoleFillRange` reads them as.
- **The unwant grace.** H-b's cancel comes 1 s after the last view leaves. Cost: a second of a fill nobody wants.
