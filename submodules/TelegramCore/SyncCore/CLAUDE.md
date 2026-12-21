# TelegramCore/SyncCore — the Lean sync core (agent notes)

The decision core of state sync, written in Lean 4 and linked into TelegramCore
([design](../../../docs/superpowers/specs/2026-10-26-lean-sync-core-design.md); phase M0, the infrastructure, is
[this plan](../../../docs/superpowers/plans/2026-10-26-lean-sync-core-m0.md)). M1
([M1a](../../../docs/superpowers/plans/2026-10-26-lean-sync-core-m1a.md),
[M1b](../../../docs/superpowers/plans/2026-10-26-lean-sync-core-m1b.md)) adds the truth server's model, the account
domain's machine, the store and the world, and the theorems about them. M2a
([plan](../../../docs/superpowers/plans/2026-10-27-lean-sync-core-m2a.md)) grows the machine to today's whole operation
queue and puts it across the bindings at `H := Handle` (`SyncCore/Account/Host.lean`), where TelegramCore's host
(`Sources/State/Core/`) runs it when `ios_lean_sync_core` or Debug Settings' "Lean sync core" turns it on.

## Layout

| Path | What | Linked into the app |
|---|---|---|
| `SyncCore/*.lean` | the core's modules (`SyncCore.Sequence`, the span rule; `.Core`, the `Handle` to a Swift object; `.Smoke`, the budget probe's strings canary; `.Types`, the account domain's vocabulary: typed ids, states, records, update groups) | yes |
| `SyncCore/Account/` | the account machine: `Boundary` (requests, answers, write plans, inputs, effects), `Sequencing` (a pushed batch's sequencing), `Step` (the queue and `State.step`), `Host` (`initial` and `step` at `H := Handle`, what the bindings export) | yes |
| `SyncCore/Channels/`, `SyncCore/Sync.lean` | the channel machine (M3): `Boundary` (per-channel requests, answers, guarded plans, inputs, effects), `Step` (per channel: one request or commit at a time, held pushes, polls, resets, view polls, exclusion); `Host` (`channelInitial`, `channelStep`, the bindings' entry; the Swift host holds this machine beside the account's and routes as `Sync` does); `Sync` routes inputs to the account or the channel machine and tags effects (the proofs' combined step) | yes |
| `SyncCore/Tests/` | `#guard` tests of the linked modules (`SequencingTests`, `AccountTests`, `ChannelTests`, `ChatListTests`, `HistoryTests`, `TopicListTests`, `ReadStateTests`, `OutboxTests`, `PriorityTests`, `RefsTests`, `CountersTests`, `SchedTests`, `IndexTests`, `WritesTests`), built by `SyncCoreLeanTests` | no |
| `SyncCore/Sched/` | the one two-way sync machine's generic scheduler (phase A, [design](../../../docs/superpowers/specs/2026-11-27-two-way-sync-machine-design.md) §5.1, [plan](../../../docs/superpowers/plans/2026-11-27-one-machine-phase-a-scheduler.md)), used by no domain yet: `Policy` (spec §5.1's policy as data, with the exceptions the owner allowed at the gate: `idleOnly` for the outbox's background tags, `cooldown` for history's 20 s pause), `Step` (one job table over any key and want: a want per key, merged, `covers`, `keepWants`, `wantsPersist`, `sameSlot`, `sameWait`, `batch`; inputs `want` / `unwant` / `answered t stage outcome` / `timerFired` / `hold` / `timer` (a domain timer, back as `fired`) / `withdraw` / `dropSlot` / `clearCooldown`; every step applies its input and starts once, `stepAll` several inputs and one start; tokens from one counter, a lease reusing its send's) | yes |
| `SyncCore/Tests/SchedEquiv/` | (a library of its own, `SchedEquivLean`, root `SyncCore/Tests`, modules `SchedEquiv.*`: its modules import each other, and a top-level `SyncCore` name would be looked up in the dependency's root) the scheduler against each of today's eight queue machines (`Refs`, `ReadState`, `ChatList`, `TopicList`, `Outbox`, `Refresh`, `History`, `Counters`): an adapter that keeps only domain data and allocates no token, stepped beside the old machine on seeds 1–100 of 40 inputs, effects compared position by position up to a token bijection, stale and never-issued tokens drawn, every input and effect kind counted (`Harness`); refresh's inputs that the owner's normalisation changes (an entry due or sent while its retry waits) are left out and counted (`excluded`) | no |
| `Proofs/Sched/` | the scheduler's layer S theorems, over any spec: `Safety` (`sched_held_sends_nothing`), `Queue` (`Reaches`, `queueOk_reaches`), `Ready` (`sched_none_left_ready`, `none_ready_reaches`), `Tokens` (`sched_unknown_answer`, `sched_unknown_timer`), `Fresh` (`sched_tokens_fresh`), `Slots` (`sched_slots`, given `GroupLimits`), `Keeps` (`sched_job_kept`, `sched_committing_untouched`, `sched_no_give_up`), `Hold` (`sched_hold_keeps_wants`, `sched_per_key`, given `PerKeyByKey`), `Lease` (`sched_lease_keeps`, `sched_lease_starts`), `Progress` (`sched_no_deadlock`), `Bounded` (`sched_bounded`: with no new wants, a run of answers and timer fires with `F` budgeted moves (a transient failure, `again`, a definite answer that pauses or retries) has at most `phi + F·(budget + 1)` moves, for specs whose wants do not persist, stages that only go forward within `S` and batches within `M` (`JobsOk`); `sched_bounded_quiet`: with no move left nothing runs, waits on a timer or is queued) | no |
| `SyncCore/One/` | the one two-way sync machine (phase B, [design](../../../docs/superpowers/specs/2026-11-27-two-way-sync-machine-design.md) §5.2–§5.3, [plan](../../../docs/superpowers/plans/2026-11-27-one-machine-phase-b-one-step.md)): today's eleven machines (`Sync.State`) behind one step, the host's glue as Lean state. `Boundary` (inputs `post x tag` / `host` / `run`; the inbox: `pending`, `beforeStart`, `paced`, read by `Head`; the glue; `Clock`: wall, uptime, connected time; `Timer`s), `Start` (nothing but the account and priority machines before the first state: a channel push dropped, every other input kept and given once it is), `Coordinator` (the account and channel machines meet inside the step: a chain's end, the resets settling, a page's channel positions observed before its commit, `observe`), `Hold` (the hold's buffers: a preload's history want, a validation, an outbox pull or a tag held whole, a reset's read off the first page; the release offers each again), `Launch` (a catch-up's chain, the first page ranked with the channels it named, the status; the priority machine judges the glue's page as it is when its input runs, `asRun`), `Timers` (every machine's timer the step's own, on the clock it counts: the cap and the refresh leases on connected time; one wake, `Effect.wake`; the account's starts still reported among its effects, which the host performs nothing for and its recorder records, so a recording replays), `Step` (`State.step`: the input, then what is due fires; the foreground re-arms a timer by its wall-clock deadline, never later than its uptime one, so a wall clock set back parks nothing), `Host` (at `H := Handle`, the bindings' entry; `SyncCoreHost2` runs it when the switch is `2`) | yes |
| `Proofs/One/` | the one step's theorems (phase B, Task 9): `Machine` (each machine moves only by its own step on what the step feeds it, `one_<m>_steps`), `Hold` (what the hold keeps it delivers, `hold_delivered`), `Silent` (before the first state only the account and priority machines act), `Status` (`one_status_sound`: `chatListCurrent` is reported only when the chain committed, the page was read with no hole above it and none of its channels has work in the channel machine; its channels are `rankedFirstPage`'s, which leaves out a named channel whose top the commit stored, layer 238's `ChannelTop.stored`), `Released` (`one_hold_released`: a hold has its cap's timer due within `capMillis` of connected time from the hold's start, or its release queued); and the first world's (Task 10, over `Model/SyncWorld.lean`): `Observe` (`sw_inv`: every reachable world's M3 part keeps `Inv`, `ChInv`, `CL` and `CM`; `sw_observe_keeps_pts`, `sw_observe_behind`), `World` (`stepNow` is the world's glue after a machine's step; the M3 safety theorems over the world's moves; `sw_silent_before_state`; `sw_status_sound`: a move that makes the priority machine say `chatListCurrent` leaves the page current by the real channels), `Kept` (`sw_kept_held`, `sw_kept_waits`: a kept reset's read is listed and its channel still runs it, so no request of the reset has gone out; `sw_page_hands_back`); and the one world's (phase C3, [plan](../../../docs/superpowers/plans/2026-12-03-phase-c3-one-world.md)): `Domains` (each queue domain's world a projection of the one world: `sw_moves`, `sw_cStep` … `sw_uStep`, so `sw_cReachable` … `sw_uReachable`, and 29 of their safety theorems carried, `sw_` and the theorem's name; `sw_domain_eq`, `sw_domain_frame`: a domain's move changes nothing else), `RStore` (`sw_refines_always`: the finer store refines M3's store at every write, `RStore.Refines`' R1–R3, each write a pointwise update of both stores matched with M3's own lemmas, `refines_next`; `sw_rstore_state`), `Stored` (phase C4b.3a: `sw_stored_always`, every id the finer store dates lies in its chat's history, `RStore.StoredOk`, one lemma per write of `RStore.afterMain`, `storedOk_afterMain`), and G of the finer store (phase C4b.3b): `Chat` (`ChatOk`, the seven clauses of one chat's history, kept by each history write), `ChatLog` (`ChatG`: them over a server log at stored pts; a batch, a reset, the log growing), `ChatServer` (the server's logs' order, its history-clear tops), `ChatAccount` (`AcctG`, every account chat's, with what the chats owe above the world's floor, `Owed`; `acctG_commit`), `ChatReset` (`acctG_resets`: the account reset and a first launch), `ChatChannel` (`ChanG`, every channel's; `chanG_commit`, `chanG_resetChannels`, `chanG_grow`), `ChatFloor` (`InFlight`: every answer in flight at or above the floor; at a reset's write, at its own reply pts), `GKept` (`gInv_next`, every M3 move keeps `GInv`), and history's machine in the one world (C4b.3b-2): `PageRecord`, `RecordAccount`, `RecordChannel`, `Records` (`RecordsOk`, a page record's clauses, kept by every M3 move, `recordsOk_next`), `ChatCommit` (a fill's commit, stale close, fill to the top and revalidation keep `ChatG`), `HistEntries`, `HistTokens`, `HistProject`, `HistCommit`, `CoreAlive`, `HistInv` (`HeardOk`, `MachOk`), `HistAdopt`, `HistStep`, `HistCtx`, `HistMach`, `HistRecords`, `HistWrite` (`oneInv_hs`: history's own moves keep all four), `HistM3` (`heardOk_next`, `machOk_next`), `Agrees` (`sw_oneInv_always`; `sw_history_agrees_always`, G as the runs check it, under `Fits`); the joint liveness (C4c): `SwPri` (the glue's inbox grows only by priority inputs), `SwHold` (`sw_hold_always`), `SwRelease` (`sw_released`, `sw_lift`, `sw_m3_synced_reachable`), `SwDomains` (`sw_m3_domains_synced`, `tl_all_synced_reachable`); history's liveness in it (C4d): `HistWell`, `HistWellStore`, `HistWellStep` (holes and stores well formed on every reachable world), `HistGaps`, `HistGood` (`sw_hGood_synced`: history's projection is `HGood` at a terminal one world; `sw_hGood_live`: so is it without the left channels' chats, `projLive`, C4f), `HistSame` (`HSame`: worlds alike but the stores, moving alike; what a move leaves of a store it does not write), `HistChats` (C4f: `HChats`, a world but for its chats, each it has the other's and confirming alike; `next_chats`, a quiescent move but a refusal moves it as it moves the other), `HistAlive` (`sw_hist_alive`: with M3's core and a stored state, history's core runs; `Fits` and `chan.left` along quiescent runs), `HistTrip` (`hs_runP`, a history run replayed for any end the stores' listing does not change; `hs_run`, `sw_synced_reachable_left`, `sw_synced_reachable`); the reset's holes filled (C4g): `HistReval` (`hs_runK`, `sw_revalidated_reachable_left`; `exact_of_revalidatedK`; `sw_exact_reachable_left`, `sw_exact_reachable`: every viewed main history of a live chat stores exactly its server's ids); a chat-list page's dialog top in it (C4e): `HistTop` (it keeps `ChatG`, settles nothing and marks nothing unverified: `ChatOk.dialogTopAll`, `commitShape_dialogTop`, `dialogTop_unverified`); threads and tags in it (C4k): `HistRetag` (a retag keeps all four, `oneInv_hs`), `HistMarks` (`MarksOk`: every fill mark below its chat's next id), P outside the main history (`SpStore`, `SpChat`, `SpAccount`, `SpChan`, `SpKept`, `SpCommit`, `SpHist`: `SpInv`, every account chat's and channel's `SpOk`, kept by M3's moves, `spInv_next`, and history's, `spInv_hs`), `SpAgrees` (`sw_spInv_always`; `sw_history_agrees_in_always`: G in every space of every account chat and channel), an account chat's holes before an anchor and its ghosts outside the main history (`SpGhost`, `SpGhostM3`, `SpGhostStore`, `SpGhostHist`: `XOk`, `AcctX`, `acctX_next`, `acctX_hs`), `SpExact` (`sw_acctX_always`; `exactIn_sw`; `sw_exact_in_reachable_left`, `sw_exact_in_reachable`: every validated view of a live chat exact in its space) | no |
| `SyncCore/Index/` | the history index's decisions (phase C4a of the proved store, [design](../../../docs/superpowers/specs/2026-12-03-proved-store-design.md) §4, L1), one per rule Postbox runs (`PostboxIndexRule`): `Types` (what Postbox reads of an anchored chat's index before a rule, each field's comment naming its query: a store's `StoreView` (the anchor as its seed left it, the newest stored id before the batch's rows, the main history's lowest hole above the anchor and above the batch, the threads with their fill marks (read without an anchor), the batch's `Item`s (id, stored before, thread, hole tags, custom tags)), a fill's `FillView` (its space's floor: the anchor, the space's newest stored id by id, a thread's mark), the anchor's `AnchorView`, a fill mark's `MarkView`, a history start's `StartView`, a clear's `ClearView`; the writes a decision asks of the index, `Prim`; a thread, tag or custom tag of 0 is none, a custom tag Postbox's id + 1, the model's pseudo-thread above `customBase`), `Store` (the four stores: `decideRandom`, `.Random`: the derived anchor's raise, R2 below each message the chat did not hold, the raise after; `decideInOrder`, `.InOrder`: R3's removal over the batch in the main history, its tags and each delivered thread, or R1's hole in every space without an anchor, the anchor's move, the holes above where nothing is stored above; `decideUpper`, a dialog's top; `decideFill`, a fill's page: its own space holed from its floor, the other spaces below the page), `Anchor` (`decideRaise`, the derived anchor's raise; `decideAnchor`, a write and its raise; `decideMark`, a thread's fill mark), `Holes` (`decideAddHole`, `decideAddHoleEverywhere`, `decideCloseRange`, the interim close; `decideHistoryStart`; `decideRetag`, R2 in each space a message joins; `decideSentInPlace`), `Clear` (`decideClearTo`, the interactive clear; `decideClear`, a whole chat's or a thread's clear, claiming nothing), `Host` (one export per rule, the bindings' entries). Postbox runs them under `PostboxIndexRules.lean` and checks its Swift against them under `.checked` (`submodules/Postbox/CLAUDE.md`) | yes |
| `Proofs/Index/` | the index's theorems (phase C4a): one refinement per decision, that the primitives it emits for a store's view (`HStore.storeView` and its kin), applied to that store (`Prim.apply`), are the model's own write: `Random` (`decideRandom_refines`, `HStore.storeRandom`; `decideRandom_frame`: it reads neither in-order fact, so Postbox's `.Random` view leaves them out), `InOrder` (`decideInOrder_refines`: in-order delivery's primitives are `HStore.deliverAll` between the derived anchor's raises), `Upper` (`decideUpper_refines`, `storeUpper`), `Fill` (`decideFill_refines`, `storePageIn` after the raise; `decideFill_frame`: the space's newest stored id matters only through the floor), `Anchor` (`decideRaise_refines`, `decideAnchor_refines`, `decideMark_refines`), `Holes` (`decideAddHole_refines`, `decideAddHoleEverywhere_refines`, `decideCloseRange_refines`, `decideHistoryStart_refines`, `decideRetag_refines`, `decideSentInPlace_refines`), `Clear` (`decideClearTo_refines`, `decideClear_chat_refines`, `decideClear_thread_refines`), `Same` (the covered-ids bridge: `HStore.Same`, what two stores say alike of a chat's history, up to Postbox's merging of ranges and its order of threads; the history invariants read a store only through it, `hInv_store_same`, `spacesOk_store_same`, so the refinements' `=` carries to the store test 5 compares Postbox with). The refinements assume what Postbox gives: no thread 0 (`NoThreadZero`, `ThreadsNonZero`), threads below `customBase` (`ThreadsBelowBase`) and one set of spaces per id (a batch's repeated id: `submodules/Postbox/CLAUDE.md`) | no |
| `SyncCore/Writes/` | the proved writes (phases C4b.1, C4b.2a and C4b.2b of the proved store, [design](../../../docs/superpowers/specs/2026-12-03-proved-store-design.md) §4, L2), over the index's decisions: `Types` (`L1Call`, one call of Postbox's index: a hole in one space or every space, an anchor's write, a range closed, a fill mark's raise, ids marked unverified; `WriteStep`, a step of a write: an `L1Call`, the page's store, the confirmation's deletions, and the close and the raise as macros the host expands at application time over what it reads then), `Top` (`writeDialogTop`, a dialog's top and its first anchor, `TopView`/`TopArgs`), `Fill` (`writeFill`: a fill's commit and its guard over `FillCommitView`, `applied` with its steps (`appliedSteps`, which the old path's fill writes with no guard), `stale` (a channel's page sent before a gap, `staleOk`, `staleSteps`) or `raced`; `writeThreadClose`, the comments opener's close of a thread's ranges with its fill mark; `expandClose`, the close's calls with I-2's kept window, over `CloseView`; `expandRaise`, the fill to the top's raise over `RaiseView`), `Reset` (`writeResetChat`: the account reset's write of one chat over `ResetView`, its calls by the reset's passes, `ResetCalls`: holes, tops, the ghost tail, the anchor, the close; `ResetArgs` names how the reset meets the chat), `Prev` (`writePreviousState`, a channel's previous-state write after a too-long answer or a dialogs reset, over `PrevView`; `topicReset`, one forum topic's), `Host` (the bindings' mirrors, `Call`/`Step`/`Outcome` with `IdRange` for pairs, and the exports `writesFillCommit`, `writesFillUnguarded`, `writesThreadClose`, `writesCloseSteps`, `writesRaiseSteps`, `writesDialogTop`, `writesResetChat`, `writesPreviousState`, `writesTopicReset`: Swift's `syncCoreWrites…`) | yes |
| `Proofs/Writes/`, `Model/WriteModel.lean` | the writes' theorems (phases C4b.1, C4b.2a and C4b.2b): `WriteModel` (`L1Call.apply`, `WriteStep.apply`/`applyAll` on `HStore`, the views a write reads off the model's store, `HStore.topView`, `HistoryWorld.fillCommitView`), `Top` (`L1Call.prims_refines`: each call is the index's primitives; `writeDialogTop_refines`, `writeDialogTop_world`: a dialog's top writes `HStore.dialogTopAll`), `Fill` (`writeFill_commit`: on the world's records the guard is the model's `closeOk`/`staleCloseOk` and the steps write the model's commit), `Expand` (`expandClose_same`, `expandRaise_same`: the macros' calls, expanded over the views read when they apply, write the model's close and raise up to `HStore.Same`), `Runs` (`Runs`, the host's run of a write's steps, each macro expanded over the store it meets; `fillSteps_runs_same`, `writeFill_runs_same`: every such run of `appliedSteps` or `staleSteps`, the old path's fill's and `writeFill`'s, ends `Same` as `applyAll`; `writeThreadClose_same`: the opener's close of one range is a fill's close), `Reset` (`writeResetChat_refines`: the reset's calls for one chat write `HStore.resetChat`, a ghost top, one not stored, included), `Prev` (`writePreviousState_refines`: after the batch's stores, `[storeUpper top, storeRandom rest]`, the write is `Same` as `tooLongStoreAll`'s; `topicReset_step`: one topic's calls are one step of `topicListReset`'s fold) | no |
| `SyncCoreExport` (generated) | the `@[export]` wrappers Swift calls through | yes |
| `Proofs/*.lean` | the theorems; `Proofs/Trailing.txt` lists liveness theorems allowed to trail (empty since M2b; a new entry needs the owner's sign-off) | no |
| `Proofs/History/` | history's theorems (M5): `Window` (a `getHistory` page holds every server id of what it closes: downward to 1, upward, and around an anchor with the server's counts), `Confirm` (no unconfirmed candidate inside a confirmation's cut), `Safety` (`history_agrees_always`: G on the main history), `Spaces` (`spacesOk_always`, `history_agrees_in_always`, `historyAgrees_b_always`: G in every space), `Machine` (the machine's rows: owners distinct, nothing ready left unstarted, the drain's weight), `Live` (`hmInv_always`: what is in flight carries every running fill, pause and backoff), `Liveness` (`history_synced_reachable`), `Revalidation` (`history_revalidated_reachable`), `Views` (`history_views_always`: what an open view shows, R6), `Ghosts` and `GhostsKept` (`ghostsOk_always`: every chat's stored ids real, and a confirming chat's ghosts under a hole of every space but the main history, C4i), `Exact` (`history_exact_reachable`: every validated view exact in its space, C4i) | no |
| `Proofs/ChatList/` | the chat list's theorems (M4): `Order`, `Safety`; the liveness `Machine`, `Live`, `Link`, `Measure`, `Liveness` | no |
| `Proofs/TopicList/` | the topic lists' theorems (M5c): `Machine` (a commit removes only what its confirmation answered; the tokens a step issues), `Order` (`TopicIndex.above`, `highestTopic`), `Safety` (`tlInv_always`, `removes_only_deleted`, `read_never_lowered`, …), `Coverage` (`tl_covered_always`: the account reset drops the answered pages, the host's reset epoch); the liveness `Live` (`lInv_always`), `Liveness` (`tl_synced_reachable`, `tl_clean_reachable`) | no |
| `Proofs/ReadState/` | the read state's theorems (M6a): `Machine` (`step_noReject`: a `rejected` commit only from a definite answer), `Safety` (`rsInv_always`; `rs_step_main`, `rs_main_reachable`, `rs_local_never_lowered`, `rs_server_never_lowered`, `rs_commit_guarded`, `rs_commit_never_below_local`, `rs_owed_always`: a local mark ahead of the server's always has its push stored); the liveness `Live` (`start_live`, `step_live`, `rsLInv_always`), `Liveness` (`rs_synced_reachable`: M3's run, a drain, then one cycle per stored operation, lowering `rsPending`) | no |
| `Proofs/Outbox/` | the outbox's theorems (M6b): `Machine` (`ob_step_noReject`: a `rejected` commit only from a definite answer; `ob_added_covers`, `ob_added_covers_new`: coalescing never drops what the machine holds, and holds the new entry; `ob_slots_always`: one request per slot, at most `limit` at once, in every state the machine `Reaches`), `Safety` (`obInv_always`; `ob_step_main`, `ob_main_reachable`, `ob_no_lost_change` (spec 7), `ob_change_kept` (its stronger form: stored, reflected or rejected), `ob_stored_changes`, `ob_server_grows`, `ob_rejected_grows`, `ob_changes_grow`, `ob_commit_removes_only_carried`, `ob_only_commits_remove`, `ext_leaves_outbox`); the liveness `Live` (`start_live`, `step_live`, `obLInv_always`), `Liveness` (`ob_synced_reachable`: *Synced*'s outbox clause, M3's run, a drain, then one cycle per stored entry, shortening the logs) | no |
| `Proofs/Priority/` | the priority machine's theorems (M7a): `Machine` (`held_sends_subset` and `hold_keeps_wants` for the history, read-state and outbox machines' hold input; `edits_not_held`, `pulls_held`: an outbox edit of a tag not held whole is never held, a pull always is, Part 4c; `chatListCurrent_sound`, `chatListCurrent_reported`; `step_timerOk`, `step_timer`: a hold has its cap's timer), `Safety` (`pw_step_main`: every move of the priority world is an M3 move, so `pw_agrees_always`, `pw_pts_monotone`, `pw_deletes_only_known`, `pw_channel_agrees_always`, `pw_extension_never_resets`; `ext_leaves_priority`; `pInv_always`; `pw_report_sound`; the held domain worlds' runs are their own: `hh_reachable`, `rh_reachable`, `oh_reachable` and the invariants through them), `Liveness` (`priority_released_reachable`: the cap within one quiescent move; `pw_synced_reachable`: M3's across the hold; `hh_synced_reachable`, `rh_synced_reachable`, `oh_synced_reachable`: no held want starves) | no |
| `Proofs/Refs/` | the reference follow-ups' theorems (M7b): `Machine` (`step_noReject`; the hold: `hold_keeps_wants`, `held_sends_subset`, `visible_never_held`; `refs_at_most_three`), `Safety` (`refs_registered`: a key registered beyond what is settled has its want persisted; `refs_never_resurrect`; `refs_no_overwrite`; `rf_grows_all`; the M3 part through `rf_main_reachable`; `ext_runs_no_refs`), the liveness `Live` (`step_live`, `rfLInv_always`, `fInv_always`), `Liveness` (`rf_synced_reachable`: M3's run, a drain, then one cycle per persisted want, lowering `rfPending`; `rf_refs_not_starved`) | no |
| `Proofs/Refresh/` | the refresh machine's theorems (launch sync time, Part 4a): `Machine` (`rx_held_sends_nothing`: a step whose state is held sends nothing; `rx_slots_always`: at most `cap` in flight within their lease, one per entry, tokens distinct; `rx_step_noGiveUp`: a failure starts a retry timer), `Safety` (`rx_step_main`, `rx_main_reachable`, `ext_leaves_refresh`, `rx_held_sends_subset`, `rx_slots_reachable`), `Live`/`Liveness` (`rx_refreshed_reachable`: every trigger so far followed by a stored version at least the trigger's, through dropped pushes, owed resets, failures and the hold; `rx_not_starved`), `Stall` (Part 4e, `rx_due_sent_unanswered`: a due entry not in flight is sent by moves that answer no request, so requests that never end starve none) | no |
| `Model/LaunchGate.lean`, `Proofs/LaunchGate/` | the launch gate (launch sync time, Part 3): a network session's send admission as the Rust session core has it (`mtproto-core`'s `Session`, the lead gate beside the bind gate), with every event that sends a query again; `Safety`'s `lg_no_interference` (a closed gate's packets carry only leads and binds, salts asked for only without a valid one), `lg_lead_first`, `lg_one_round_trip` (a lead goes out again only after a deviation: a bad salt, a time notice, a key change, an error the engine resolves by resending, a lost connection) and `lg_opens_only`; the Rust session is checked against the same Booleans on every packet (`rpc/launch_gate_tests.rs`). The Rust session's resends on the server's word (`msg_resend_req`, a `msgs_state_info` for a query a connection change left unknown) are deviations the model leaves out. Standalone: it composes with no other world | no |
| `Proofs/Account/`, `Proofs/World/` | the machine's structural lemmas (`ReplyQ`: `ReplyBound` over any property of a reply pts); the world's theorems (`ServerLaws`, `Commit`, `Invariant`, `Safety`, `LivenessInvariant`, the liveness invariant `LivenessCover`/`LivenessCore`/`LivenessRows`/`LivenessStep`, the extension's `LivenessExt`, the measure `LivenessMeasure`, `Liveness`) | no |
| `Bindings/` | the bindings generator (`Generator.lean`), what crosses (`Spec.lean` the core's, `ModelSpec.lean` the model's, `IndexSpec.lean` Postbox's history index: `SyncIndex…`, started by `PostboxLeanIndex`), its entry (`Main.lean`); `tests/` the generator's fixture | no |
| `SyncCore/ChatList/` | the chat-list machine (M4): `Boundary` (holes and their index, pages, plans guarded by their hole, inputs, effects), `Step` (one page at a time, the highest wanted hole first, backoff that frees the slot, cancel), `Host` (`chatListInitial`, `chatListStep`) | yes |
| `SyncCore/History/` | the history machine (M5): `Boundary` (keys, holes and their direction, `getHistory`'s bounds for every kind, what an answer closes, the confirmation's plan, guarded plans, inputs, effects), `Step` (one fill per key, the 20 s pause (a new opener want ends its own entry's, M5b's M-2), the preloader's three slots, sources' priority (opener, view, sparse list, thread, preload, validation; a revalidation batch is a confirming fill with `validates`), a want stopping a lower-ranked fill on its key unless it is committing, a cleared peer's pauses ending (`resetPeer`), backoff, cancel, the confirmation), `Host` (`historyInitial`, `historyStep`; closed ranges cross as `IdRange` in `HostEffect`/`HostPlan`, the bindings carrying pairs only as results) | yes |
| `SyncCore/TopicList/` | the topic lists' machine (M5c): `Boundary` (holes: a peer and its boundary, `TopicIndex`; pages with the stored topics they leave out; the confirmation; plans guarded by the boundary, with the topics found deleted; inputs, effects), `Step` (one page per peer, at most `limit` (3) at once, the most recently wanted first; the confirmation before the commit; backoff that frees the slot; cancel; the state holds a confirming page, so it is generic as history's), `Host` (`topicListInitial`, `topicListStep`, in the bindings since M5c: types `SyncCoreTopicList…`) | yes |
| `SyncCore/ReadState/` | the read state's machine (M6a): `Boundary` (slots: a peer and a thread option, `Key`; a push of a mark or a validation, `Request`; answers; plans guarded by the store's local mark: `pushed`, `validated` with the server's mark, `rejected` on a definite answer; inputs, effects), `Step` (a want per slot, merged by newer changes; at most `limit` (3) requests at once, the most recently changed first, one per slot; a validation finding the server behind the mark becomes a push; a transient failure puts the want back and backs off with the account's curve, freeing the slot; a definite answer commits `rejected`; `dropped` cancels; the state holds no host content, so it is not generic), `Host` (`readStateInitial`, `readStateStep`, in the bindings since M6a Task 5: types `SyncCoreReadState…`, the state `ReadStateMachine`) | yes |
| `SyncCore/Outbox/` | the outbox's machine (M6b): `Boundary` (the operation logs' `Tag`s (the read-alls' logs are the counters machine's since unread counters plan 3), each with its `TagRule` as Lean data (`Tag.rule`, the M6b addendum's table: key kind, coalescing, cancel running, pre-send delay, merge, background); slots, a tag and an `EntryKey`; an `Entry` is a slot and a range of the log's indices; answers; plans `applied` / `rejected`, naming the request; inputs `added` (with the entry's kind, `pull`, which only the priority hold reads, launch sync time Part 4c) / `removed` / `answered` / `committed` / `timerFired`; effects), `Step` (a want per queue: its slot where the tag merges, each entry where it appends; at most `limit` (3) requests at once, the oldest want first, one per slot; background tags only when nothing else is queued or running; a superseded request cancelled where the rule says, its range folded into the new want; a new want of a delayed tag waits on a timer; a transient failure puts the want back first among its slot's and backs off with the account's curve, freeing the slot; a definite answer commits `rejected`; `removed` cancels; not generic), `Host` (`outboxInitial`, `outboxStep`, in the bindings since M6b Task 5: types `SyncCoreOutbox…`, the state `OutboxMachine`) | yes |
| `SyncCore/Priority/` | the priority machine (M7a, the plan's rulings: no foreground poll, the 10 s cap): `Boundary` (spec 6.7's `Class`es and each domain's (`historyClass`, `readStateClass`, `outboxClass`, `channelResetClass`), the three-valued `Status`, inputs `chainStarted` / `chainEnded` / `idle` / `firstPage` / `pending` / `timerFired`, effects `hold` / `release` / `status` / `startTimer`), `Step` (a chain's start holds `background` and starts the cap's timer unless held; `chatListCurrent` releases once the chain committed, the first page read with no hole above it and none of its channels with work; the cap and `idle` release; inert for the extension; the host's reads of the channel machine `pendingAmong`, `startsReset`, `holdsChannelEffect`), `Hold` (the hold input of the history, read-state and outbox machines: `stepHeld`; an outbox entry by `outboxEntryHeld tag pull`: a pull, or any entry of a tag held whole, `outboxTagHeldWhole`: the background and installed sticker tags, Part 4c), `Host` (`priorityInitial`, `priorityStep`, `channelsPending`, `resetRead`, `historySourceHeld`, `outboxEntryHeld`; the state `PriorityMachine`) | yes |
| `SyncCore/Refs/` | the reference follow-ups' machine (M7b): `Boundary` (keys: a chat and a `Kind` (reply, message, story, topic, emoji); a want is a key at a generation, the host keeping the ids per generation; answers `resolved` / `failed`; plans `resolved` / `rejected`, guarded by the host (absent-only writes, recent deletions and edits); `tooOld`), `Step` (a want per key, merged by newer registrations; at most `limit` (3) requests at once, visible wants first, the oldest first within each (owner); backoff that frees the slot; a definite answer commits `rejected`; `dropped` cancels; `stepHeld`: a want that is not visible is not taken while `background` is held), `Host` (`refsInitial`, `refsStep`) | yes |
| `SyncCore/Refresh/` | the refresh machine (launch sync time, Part 4): `Boundary` (`Entry`, one per pull sync; `Rule`: a period, whether a change push without a pts signals it, whether it sends the stored hash; inputs `launched held`, `due`, `sessionReset`, `held`, `answered token next`, `failed`, `timerFired`; effects `send`, `startTimer`), `Step` (the hold in the machine's own state: nothing is sent while held or before the launch; at most `cap` = 4 in flight within their lease, one per entry (a send starts its lease, `leaseMillis` = 30 s, under its own token; past it the request, still running, frees its slot: Part 4e); a due mark during a fetch fetches again; a failure backs off with `Account.retryDelay`), `Host` (`refreshInitial`, `refreshStep`). Parts 4a and 4b: fifty entries, every pull sync of the launch batch, released in `Entry.all`'s order; the host and executors: `docs/state-sync.md`, "The pull syncs are the refresh machine's" | yes |
| `SyncCore/Counters/` | the unread counters' machine (unread counters plan 3): `Boundary` (a key per chat or thread and kind; requests `confirm` (one forum's topic keys, or chat keys of at most 100 peers), `fill` (a jump's hole), `readAll` (a stored read-all at its version); answers, plans, commit results `done again ended` (the keys to ask again: raced, or left unconfirmed by a pending local read) / `more`; inputs `visible` / `stats` / `jump` / `readAll` / `answered` / `committed` / `timerFired`; effects), `Step` (at most `limit` (3) requests at once, fills first, then read-alls, then confirmations, topics before chats; keys coming on screen asked together after a 300 ms quiet timer, at most 1 s after the first; a shown unconfirmed key asked again after 1, 2, 4, 8, 16, then 30 s, the step reset after 30 s confirmed; transient failures back off with the account's curve, freeing the slot; a definite answer commits `rejected` and ends a confirmation's keys until they leave the screen; the keys a commit names to ask again re-asked through that path, a raced fill and a read-all with more sent again at once; a key's newer read-all sent after its running one, never beside it (the host feeds what the log still holds at the commit again); a stale timer changes nothing; the host's executor halves a batch on a definite error, and asks a fill's key's lowest hole as it is at the send, not the jump's range, as the old path does), `Host` (`countersInitial`, `countersStep`) | yes |
| `Proofs/Counters/` | the counters' theorems: `Machine` (`ct_step_noReject`: a `rejected` commit only from a definite answer; `ct_running_le_limit`; `ct_unknown_answer`, `ct_unknown_committed`, `ct_unknown_timer`), `Index` (each operation of the counter index the world applies keeps `CounterIndex.Inv`: `resetFrom_inv`, `setMember_inv`, `delete_inv`, `fill_inv`, `setConfirmed_inv`, `zeroed_inv`, `touch_inv`; `write_inv` from the other clauses, `Shape`), `Safety` (`ct_step_main`, `ct_main_reachable`: every M3 theorem holds of the combined world's M3 part; `ct_silent_before_state`; `counters_consistent_always`: every key's index keeps its invariants in every reachable world, `uInv_always`), `Base` (unread counters plan 4: `ctBase_always`, the layer the later safety layers read: the servers' ids once and within their top, every hole within its key's top, a pending local read no member unless excused, the ghost order (each id's latest event once, every event, push and recorded answer placed below the next), push truth (a push in flight is not newer than its id's latest event, and when it is that event the server counts the id as it says), recorded confirmations' tops within their key's; one lemma per move, `CtBase.next`, through `CtBase.changeChat` for a change of a key that keeps its server side and `CtBase.bump` for a server event, a read-all's answer or an acknowledgement), `Live` (the machine's liveness invariant, `State.Ok`: tokens distinct and fresh, timers fresh and apart by kind, nothing ended, an arrival with its quiet timer, asked keys shown, a backing-off confirmation of a shown key wanted or arriving, no ready want left unstarted with a slot free; `ct_step_live`: every input the world gives keeps it, each kept operation and timer still waiting for what it waited for, every new one with its effect, a step's effects distinct, a commit only from an answer, and a shown key a running confirmation holds still asked other than by it (`CCov`); one `Tr` per row, composed by `Tr.trans`), `LiveWorld` (`ctLInv_always`: while the machine runs, `CtFlight`: each operation's one item on its way (`opToks` distinct) and the answer record its commit will look up, fitting its request, every awaited timer on its way, the inbox as the world fills it; `CtScreen`: every shown key confirmed, fed by the host's stats view (`CounterWorld.noteStats`) or covered, and a confirmation's keys at its `committed` input asked again, confirmed, fed or asked other than by it; with no machine, nothing of one in flight), `Liveness` (`counters_visible_confirmed_run`: from every reachable world, quiescent steps reach M3's synced world with nothing of the counters' in flight or pending and every shown key confirmed; the run is M3's, the host's feeds (`ct_feeds`), a drain past every send (`ct_drain`), then macro steps between settled worlds: a timer started, fired or delivered, a stats feed, a stored read-all fed, or one operation's whole cycle with nothing else moving (`ct_cycle`, what its commit writes `cycle_commit_facts`), so no commit is raced; directed at the stored read-alls (`ct_readAll_phase`: nested measures, `ra_step`), then a potential every macro step lowers (`ct_quiet_phase`, `phi`: the machine's work `State.mCost`, the screen's unconfirmed keys and bits to feed, the timers' items; `gen_terminal`: no step left means quiet and every shown key confirmed); every shown key has a chat (`ct_vis_always`)), `ReadAlls` (`ctRA_always`: a stored read-all at most its key's index version, and the machine's read-alls (`RAM`: wanted or at their request at most the stored one, committing at most it, running at most the index version, one per key, a wanted one newer than a running one of its key); `ra_request_held`: a read-all request out has its key's read-all stored, so its answer, which clears the key's server, meets no live snapshot), `Rows` (`versions_move`: every index operation keeps the members, holes and count with its version or moves the version, a confirmation that drops the holes moving it; `CounterWorld.RowsOk`, D4, from `RowsInv`: every record's version at most its key's and, where its commit would write, `LiveOk`: the server's side on every id whose latest event the answer saw, the index's on every id it knows unless excused, read locally or under a push older than the answer, the snapshot the server's or the id exempt; `rows_step`: every move keeps it given agreement before it (`CounterWorld.AgreeOk`), each key's chat stepped by `ChatStep`: its version moved, a read-all stored after it, or what a live record reads kept), `Agree` (`counters_agree_always`: while no read-all is stored, every id a key's index knows and that is not exempt is a member exactly when the server counts it; `ct_rows_agree_always`, the rows and agreement by one induction (the rows' answer reads agreement, agreement's commits read the rows), giving `ctRows_always` and `ctAgree_always`; `AgreeInv`: every chat's index side (`MemOk`: a member not exempt is the server's), its server side (`SrvOk`) while no read-all is stored or once a read-all's answer cleared the server since the index zeroed (the ghost `cleared`), and each read-all record's clause (`ReadRec`: its key cleared, or every read-all stored since above its version), so a read-all's clearing commit finds the server side; a commit's write rests on its record's snapshot, `Snap`, carried across a confirmation's writes), `Exact` (`counters_confirmed_exact`: a confirmed key with nothing excused, in flight, read locally or stored as a read-all counts exactly the server's ids, and with an id excused a confirmed key can be wrong with nothing to re-sync it (the world row `wrongWhileConfirmed`; the target is a confirmed key always exact, one the client cannot keep exact unconfirmed and asked again: `docs/state-sync.md`, Open issues); `ctCount_always`, D5 (`CounterWorld.CountOk`): a confirmed key without a stored read-all counts its known members, a ghost `U` of candidates (unknown to the index or excused, never a member or read locally) and `e` ids counted twice, its errors (where `U` and the server disagree, not exempt), doubles and `U`'s known ids paid for by distinct excused ids; `count_exact_of_no_errors`, D5 and agreement with nothing exempt; the invariant `CountInv`: D5, each chat's `Shape` (excused ids once, a stored read-all's key unconfirmed and with no hole at the zero's version, at most one hole) and every record's claim on its key's lowest hole while its version stands (`FillsOk`: a fill's range, `fillRange`; a read-all's none), so a fill that commits covers the key's one hole whole (one hole is Swift's too: the world has no range delete, and Swift's, `Transaction.deleteMessagesInRange`, cut from id 1 and a cleared history cuts everything, so no cut splits a hole); one lemma per move, a page's and a reset's write through `wpF_step`/`rkF_step`, a confirmation's commit a fold carrying each row's snapshot and its known ids' agreement, `DisH`), `Theorems` (`counters_visible_confirmed`, the spec's liveness theorem: from every reachable world quiescent steps reach M3's synced world with nothing of the counters' in flight or pending, every shown key confirmed and, with nothing excused, counting exactly the server's ids; `counters_visible_confirmed_run` and `counters_confirmed_exact` joined). Their scope (plan 4's D2): the keys are independent, and a repeated read-all at one version is one request | no |
| `Model/*.lean` | the truth server's model (`Wire`, `Server`, `Answers`), the core's view of it (`Translate`), the store (`Store`, with its channel part `ChannelStore`), the world (`World`: the account and channel machines, M3), the chat list's world composed beside it (`ChatListWorld`: `CWorld`, M4), the topic lists' world beside it likewise (`TopicListWorld`: `TWorld`, M5c), the read state's (`ReadStateWorld`: `RWorld`, M6a), the outbox's (`OutboxWorld`: `OWorld`, M6b), the follow-ups' world (`RefsWorld`: `FWorld`, M7b), the priority world (`PriorityWorld`: `PWorld`, the M3 world with the priority machine and the hold of off-page resets' starts, and the history, read-state and outbox worlds with their holds, M7a) and its seeded runs (`Run`); the reset's write as canonical lines, run by the world's own moves (`ResetWrite`, differential test 2, M8a); the unread counters' index of one key (`CounterIndex`, Postbox's `MessageCountersIndex` rule by rule, differential test 3); the history store's operations as data, run with their canonical text (`HoleStoreRun`: `HoleOp`, `holeStoreRun`, differential test 5); the index's writes to the history store (`IndexModel`, phase C4a: `Prim.apply`, the view a decision reads off a store, `HStore.storeView`, and the model's own run of an out-of-order store, `HStore.storeRandom`); the counters' world (`CounterWorld`: `UWorld`, the M3 world with the counters machine, a server and a store per key, events delivered as pushes or lost (at once, or in flight: `lose`), local reads and read-alls, pages, a chat's own reset (`reset`), the screen, jumps (a fill answered over the key's hole as it was at the send, `fillRange`); the account reset and the first launch write the chat keys of the chats their page lists (`resetListed`, through each key's `chat`) and unconfirm every other key (`unconfirmKey`, as Swift's `unconfirmMessageCounters(except:)`); a launch feeds the machine the keys shown before it, as the host's kept inputs; keys are independent and a repeated read-all at one version is one request, the theorems' scope; what the theorems excuse is named in its ghost `excused`; each recorded answer keeps the server's ids when it answered, its ghost `seen`; a read-all's answer cleared the key's server since its index last zeroed, its ghost `cleared`; the safety invariant's clauses as Booleans, `ctInvB`, which the seeded sessions check after every step before the proofs read them: the servers' and holes' shape, the ghost order, push truth, pending reads, the answers' snapshots and the count clause `countOkB`, a confirmed count off only by errors its excused ids pay for; the read-alls held, `readAllsOkB`, and the records' snapshots as the proofs carry them, `recordsOkB`); `Model/Tests/` their `#guard` tests ; the one step's first world (`SyncWorld`, phase B Task 10: the M3 world with the one step's glue beside it, stepped by `One`'s own functions, a kept channel effect not performable until handed back, a page's channel positions recorded and observed later, M3 moves since phase C3; since phase C3 the one world: the seven queue domains' worlds beside it, each a projection, and the finer store; `syncRun`, which checks the finer store's refinement after every step and counts its writes per row); history's machine in the one world (`OneHistory`, phase C4b.3b-2: its moves, `heard`, gaps, its clauses as Booleans); the finer store (`RStore`, phase C3: the host's history per chat beside M3's store, written by `RStore.afterMain` from the same M3 move, `RStore.Refines`, `refinesB`, `storedB`; G of its history against the server as a Boolean, `agreesB`, checked by `syncRun` after every step since C4b.3a, and its invariant's clauses, `invClauses`, since C4b.3b) | no (the tests only) |
| `Tools/` | `AxiomCheck.lean` (the proof check), `Shaker.lean`, `check_eager_agreement.py`, `WorldMain.lean` and `run-world-native.sh` (the world runs on the Mac; shape words `account`, `oneChat`, `channels`, `priority`, `one`, `oneFresh`, `oneOvertake`, and a sixth argument `history` (the default) or `plain`; the runner defines the handle default `lean_sync_core_handle_null`, which the one step's boundary reaches through history's host types); the shape word `historySpaces` (phase C4i, `HistorySpacesRun.lean`, lake's `WorldRuns` library) runs the standalone history world's seeded sessions (`HistorySessions.lean`, a copy of `HistoryWorldTests`' without its `#guard`s, which take over 20 minutes to compile under lake: a change to the tests' sessions is made there too) to quiescence with every space viewed at once and each alone, and counts the viewed spaces not exact (a hole, an unverified id, a server id missing, a stored id the server lacks), validated views (`Space.validated`) apart from the others; mutants `noThreadValidation` and `dropTagId` | no |
| `Host/` | `lean_sync_core_host.{h,c}`: start-up, handles, strings, reference counts; the C smoke test | yes |
| `Budget/` | the size/start-up/linker check (`probe.c`, `baseline.c`, `check_budget.py`) | no |

Bazel generates, on every build (`bazel-bin/submodules/TelegramCore/SyncCore/`): `SyncCoreBindings/` (the export
module, `SyncCoreBindings.{h,c,swift}`), `SyncCoreShaken/` (`lean_sync_core_stdlib_init.c`, `eager_globals.txt`),
`sync_core_budget_gate.h`; for the tests, `SyncModelBindings/` and the fixture's `BindingsFixture/`. Nothing generated is
checked in. The rules are in `build-system/lean/lean.bzl`, the driver
shared with SwiftPM is `build-system/lean/lean_build.py`, the runtime is vendored in `third-party/lean-runtime/`. A
library's `srcs` are compiled in their order, each module with only the earlier ones' `.olean`s as inputs, so a module
lists after everything of its library it imports: the driver fails a compile that imports a module listed later
(`--later-modules`, `later_imports`), which an incremental build would otherwise take from an older build's `.olean` left
in the output tree, and only a clean tree or `generate-swiftpm.sh` would show (phase B's `SyncCore/One` before
`SyncCore/Sync`).

TelegramCore imports the C module `LeanSyncCoreC` (`internal import LeanSyncCoreC`) and compiles the generated
`SyncCoreBindings.swift`; `LeanSyncCore.ensureInitialized()` (`Sources/State/Core/LeanSyncCore.swift`) starts the core
once, and the generated functions call it themselves.

## A new type or function across the boundary

Add it to `Bindings/Spec.lean` (`toLean`: Swift builds it; `toSwift`: Swift reads it; `opaqueRefs`: Swift holds it;
`functions`). The generator maps:

| Lean | C (header) | Swift |
|---|---|---|
| `Nat` | `uint64_t` (≥ 2^64 truncates) | `UInt64` |
| `Bool` | `uint8_t` | `Bool` |
| `Int` | `int64_t` (Lean's exports take `Int64`, a `uint64_t` in Lean's C; outside `Int64` wraps) | `Int64` |
| `UInt8`…`UInt64` | `uint8_t`…`uint64_t` | `UInt8`…`UInt64` |
| an inductive without fields | `uint8_t` (its constructor index) | an enum |
| `Option T` | `void *`, through `<prefix>_option_<T>_none/some/is_some/get` | `T?` |
| `String`, `Array T`, structures, inductives, `Handle`, opaque refs | `void *` | `String`, `[T]`, struct/enum, `AnyObject`, `SyncCore<T>Ref` |
| a constructor's `List T` field | `void *`, an array (`toList` / `toArray` in the export) | `[T]` |

A field or parameter of another type fails the generator with its name. A type with parameters crosses only applied
to the spec's `typeArgument` (every parameter alike; the fixture's is `Nat`), and its fields are read with the
parameters instantiated. Swift names a type `swiftPrefix` and its last name component, so two spec'd types with one
short name fail the generator, naming both (`BindingsGeneratorTests`). The channel domain's, the chat list's, history's, the
topic lists', the read state's, the outbox's and the counters' types take a `Channel` / `ChatList` / `History` /
`TopicList` / `ReadState` / `Outbox` / `Counters` prefix unless they have one (`namespacePrefixes`: `SyncCoreChannelInput`, `SyncCoreChannelGroup`,
`SyncCoreChatListHole`, `SyncCoreReadStateKey`, `SyncCoreOutboxSlot`, `SyncCoreCountersKey`), and their `State`s are `ChannelMachine`,
`ChatListMachine`, `HistoryMachine`, `TopicListMachine`, `ReadStateMachine`, `OutboxMachine` and `CountersMachine` (`renamedTypes`); functions are named by their last component too, hence `channelStep`, `chatListStep`, `historyStep`. A type listed in
both `toLean` and `toSwift` gets one Swift type that Swift both builds and reads. A constructor without fields in a type with fields (`Peer.selfUser`)
is exported taking a `Unit` its C wrapper supplies: a parameterless `@[export]` would be a global constant, which the
wrapper would call as a function (a SIGBUS; the fixture's `Label.blank` pins it). Every function takes owned objects and
returns owned ones: C code that reads an object twice increments it first. A function that takes an opaque ref and
returns the same type (alone or first of a pair) replaces the ref's object in place, so a uniquely held state is
updated without a copy. Element types of arrays and options Swift reads need `Inhabited` (an array's reader uses
`a[i]!`, an option's falls back to `default` on `none`).

A second spec (the model's, the fixture's, Postbox's index) is a `lean_bindings` with `spec_module` and `spec` (the module and the
`Bindings.BindingSpec` constant; without them `Bindings/Main.lean` generates the core's, as `generate-swiftpm.sh` runs
it), its own `cPrefix`/`swiftPrefix`, its Swift `swiftImport` and `swiftInitializer`, and `handle := .anonymous` when no
type is a handle. Its module needs a top-level name of its own (`ModelSpec`, not `Bindings.ModelSpec`): Lean looks a
top-level name up in the first `LEAN_PATH` root that has its directory, so a second library cannot add modules under
another library's top-level name.

## The model server (`Model/`)

A Lean model of the truth server (`Tests/StateSync/TruthServer/`): `Model/Server.lean` its state and the environment's
mutations as `TruthWorld.swift` has them, `Model/Answers.lean` `Server.answer` as `TruthAnswers.swift` gives it, quirks
included (each module's docstrings and the M1a plan's Tasks 3 and 4 list them). Answering marks channel pts delivered,
so `answer` returns the server too. Never linked into the app; `ModelSpec`'s bindings link it into `TelegramCoreTests`
only (testonly targets), and it initializes the standard library in full there (no shaker), started by
`LeanSyncModel.ensureInitialized()` after the core's runtime. The truth server is the reference: a disagreement is fixed
in the model. M1b proves the theorems about this model, so it keeps to the linked modules' rules.

Differential test 1 (`ServerModelDifferentialTests`, spec section 8) runs random sessions on both and compares, after
every operation, a canonical text of each log entry and answer (`ServerModelCanonical.swift`: every field the model
represents, no message text) and the two servers' summaries. The suite runs 100 seeds in about a second; long runs:
`bash docs/superpowers/plans/2026-10-26-lean-sync-core-m1a/run-model-diff.sh FIRST LAST OUT` (`MODEL_SHAPE=large`,
`MODEL_LIMITS=small`; topic lists unless `MODEL_TOPICS=0`). A model answering `differenceEmpty` only strictly above the
server's pts fails 6 of seeds 1–20. Forum topics and saved messages (M5c Task 8) are additions the account's and
channels' machines never read: `Server.makeWith` (the saved messages as a `selfUser` chat), `createTopic`,
`receiveInTopic`, `deleteTopic`, `saveMessage`, the four topic requests in `Server.answer`, and `Server.answerExt`, the
answer with the saved messages in the chat list (`Server.answer`, which the world proofs use, keeps `Server.ranked`). A
forum history answer's `topics` is the truth server's alone. Read state (M6a Task 8; `MODEL_READS=0` turns it off in the
long runs): each chat's and topic's read marks (`Shape.readStates`), the private chats' and basic groups' reads in the
account's pts as `Server.readLog` apart from `accountLog` (`differenceExt` interleaves them), `markAllRead`,
`readElsewhere`, `readTopicElsewhere`; the four read requests are answered by `answerExt` only (they change the server,
and `pts_answer` holds of `Server.answer`), which also gives every dialog its chat's marks (`withReadMarks`). The
outbox (M6b Task 8; `MODEL_OUTBOX=0` turns it off in the long runs): the root list's pinned chats, the archive, the drafts
and the archive moves in the account's pts as `Server.folderLog` (`Shape.outbox`; `differenceExt` interleaves the three
logs), `editFolders` (archiving a chat unpins it, as the server does), `pinnedElsewhere`, `draftElsewhere`, `outboxCopies`; `answerExt` answers the six outbox requests
(`reorderPinnedDialogs`, `editPeerFolders` as `boxedUpdates`, `saveDraft`, `deleteMessages`, `channelsDeleteMessages`,
`deleteHistory` as `affectedHistory`), pages the chat list by the archive and the pinned chats (`chatListPage`) and
`getPinnedDialogs`, and flags every dialog pinned and archived as the server lists it (`withChatList`).

Differential test 2 (`ResetWriteDifferentialTests`, M8a) keeps "the model writes what the host writes" true for the
reset, on the core path. One seed's world runs on the truth server, where the real host performs the reset into
Postbox, and on the model server, where `Model/ResetWrite.lean` runs the world's own moves (`answerFirstPages`, the
commit's `firstLaunchCommit` effect, then `commitFirstLaunch`; `answerAccountReset` then `commitAccountReset`; the chat
list's `afterMain`). Both print canonical
lines (`ServerModelCanonical.store`), compared as sets: for a first launch over an empty store, everything (the whole
state, every stored message, each listed chat's top and its holes up to it, every channel state, the root list's
inclusions and holes); for an account reset, what it writes whatever the store held (the pts, the listed chats' and
channels' tops and holes, the listed channels' pts, the root list). Seeds 1–100 per reset, over the small shape, the
large one (the page leaves chats out) and exactly 50 chats (the page's size). A third case (phase C2) writes an account
reset over the host's own store as it is just before the write (`accountResetWriteOver`, `StoreItem`: the account's and
channels' states and stored messages, taken at the reset's first getDialogs by the truth driver's `beforeAnswering`,
which also moves the account or a channel past the answer as another writer would) and compares each listed chat's
top, holes and stored ids and each listed channel's pts and invalidated pts (`.accountResetOverStore`); it reaches the
account past its answer and channels past, at and behind theirs. A post the host keeps above a channel's top at or
behind its answer is projected out: the model deletes it (owner, 2026-12-01: this store stays coarser than the host's;
C3's finer store keeps it). Since C4b.3a the first two cases also print the finer store's history (`RStore`, written by
`RStore.afterMain` from the same moves) for every chat of the answer and every channel it names, read back on the host
from Postbox's hole index and anchor (`ServerModelCanonical.historyLines`): `history` lines over ids 1 to one above the
world's newest, as runs; the first launch's with the stored ids, the anchor and the main holes, the account reset's (over
a store holding only a state, where the host's keeps what it stored before) with the holes only. The third case does not:
its items carry no holes or anchors. A disagreement is fixed in the model, as with the server.

Differential test 3 (`CounterIndexDifferentialTests`, unread counters plan 3) keeps the Lean counter index
(`Model/CounterIndex.lean`) Postbox's: seeded random operations on two keys, each one Postbox transaction through the
`Transaction` operations that address ids of unstored messages (a reset with its answer's members stored after it,
`setUnstoredMessageCounterMembership`, `deleteMessages`, `fillMessageCounterHole`, `setMessageCounterConfirmed`), the
key's canonical text (count, known members, lowest, confirmed, members, holes, version: the race guards read it)
compared after each with `counterIndexRun`'s. Seeds 1–200, 40 operations each. Not compared: recorded non-members, a stored
message's update (`wasMember`) and `removeRange` (pinned by `CounterIndexTests` and Postbox's own tests). A
disagreement is fixed in the Lean index unless it is Postbox's defect.

Differential test 5 (`HistoryIndexDifferentialTests`, phase C1 of the one two-way sync machine) keeps the history
model's store (`HStore`, `Model/HistoryWorld.lean`, on which G rests) Postbox's hole index and anchor: seeded random
operations on one chat (`Model/HoleStoreRun.lean`'s `HoleOp`: a store out of order, of one message or a batch, in
order (a batch may hold an id stored before), as a dialog's top (stored already or not); a hole in every space; a hole
added or closed in one space; a deletion, of an id or a range; an anchor set; a fill to the top; a dialog's first
anchor; a fill's commit in one space; a read of a thread's or a custom tag's tag space, which seeds it; a retag; the
interactive clear and a whole chat's and a thread's claim-less clears; a chat's or a topic's history start; the
account's sent message in place, sequenced or not), each one Postbox transaction through the `Transaction` move or the
TelegramCore helper the host uses (`raiseHistoryAnchorOverMainHoles`, `setHistoryAnchorFromDialogTop`; a fill's writes
as `historyFillStore` makes them for a direct fill: the `.Fill` store, the confirmation's deletions,
`historyFillHolesKeptBelowNewerStore` from the space's proven top at the send, drawn, the close,
`raiseHistoryThreadFillMark`), the chat's canonical text compared after each with `holeStoreRun`'s: its stored ids, its
anchor, the ids under a hole of the main history, of each of Postbox's thirteen tags (`MessageTags.all`, each named by
its bit, phase C4a), of three threads' own spaces (two topics and a Saved Messages sublist, its id beyond `Int32`) and of
each thread × tag space (a topic's media tab; an unseeded one, which a read would seed, as one hole over every id), in a
private chat of each of two custom tags' spaces (Saved Messages' reaction tags, in the whole chat and each thread, with
and without each tag), and the threads' fill marks, over ids 1…200. Messages are dated by id but one id in three,
imported: dated below an older id's (the model has no dates); half the fills start just above a stored id of their
space, where reading a space's newest by date would differ. A channel for even seeds (its thread fills raise marks), a
private chat for odd (its fills delete what a confirmation found gone). The reads that write (a chat's and a thread's
first hole read, the first anchor read) run once before the operations. The anchors compare as they are: Postbox raises
the derived anchor at every write, as the model does (since phase C2; before, only around a store and a main hole's
removal, and 12 of the 200 seeds diverged in the window between an anchor write and Postbox's next raise). Every seed
runs under each rule set (`PostboxIndexRules`, named explicitly whatever the target's rules;
`submodules/Postbox/CLAUDE.md`): Postbox's Swift rules (`.checked` on the targets that open it, so every rule is also
checked against the Lean decision), and the proved Lean index deciding every rule; and once more with the two
alternating at random per operation over one database, the Postbox reopened at each change
(`testRuleSetsAlternateOverOneDatabase`: the app and the notification extension may open it under different rules).
Not compared: `unverified` and `behind`; an id stored again after its deletion (Postbox takes it as the same message,
the model as a new one: no operation draws it; an out-of-order store, an in-order batch, a dialog's top and a fill's
page may hold stored ids, which both take as stored); a confirming chat's partial close and reopened ids, and a fill's
answer filtered of recent deletions and edits (§4.9's L2 rows: test 6 compares them, through the host's own fill); a whole chat's clear by dates (no
decision). Seeds 1–200 under each rule set, 60 operations each, a few minutes (53–468 s across C4a.2's gates, with the
machine's load). It found Postbox's tag fills taking the tag's oldest stored message as their floor
(`MessageHistoryTagsTable.latestIndex` read oldest-first; fixed 2026-12-01; the custom tag tables' likewise, fixed in
C4a.2), the anchor's lag above (fixed in C2, `HistoryAnchorLagTests`) and, with messages dated, every space but the
main history reading its newest stored id by date, so its fill floor lower (C4a.2 Task 8: Postbox reads it by id,
`submodules/Postbox/CLAUDE.md`; its I-2 read is pinned in `HiddenGapTests`). A disagreement is fixed in `HStore` unless
it is Postbox's defect.

Differential test 6 (`testHostWritesMatchTheModel` and `testProvedWritesMatchTheModel` in test 5's class, phases C4b.1
to C4b.2c) runs test 5's seeds with more operations, `HoleOp.hostFill` and `hostTop`, which call the host's own writers: a
fill's commit through `historyFillStore` (the `.Fill` store, the confirmation's deletions, the close with I-2's kept
holes, the thread's mark, the anchor's raise for a fill to the top) and a chat-list page through
`writeFetchedChatListPage` (a dialog's top, its first anchor, a channel's new state). Each operation is drawn after the
previous one ran, since the page reads Postbox's record of recent deletions; the model runs the seed once after. The
first runs the Swift writes (`ProvedHistoryWrites.swift`), the second the proved Lean's (`.lean`: `writeFill` and
`writeDialogTop`, `SyncCore/Writes/`, applied by `ProvedHistoryWrites.swift`'s `provedFillApply` and
`provedDialogTopsApply`). Since C4b.2a it also draws the account reset (`_internal_writeAccountResetForTesting`: each
way it meets a private chat, a basic group and a channel; `ProvedResetChats` under `.lean`) and a channel's
previous-state write after a too-long answer (`writePreviousState`, `provedPreviousStateApply`), each chat's whole
`HStore` lines compared. Since C4b.2b every other fill is the old path's (`historyFillStore` with no guard;
`writesFillUnguarded` under `.lean`), a too-long answer comes in either order (the server's is newest first) and at
times holds the anchor + 1, every fourth channel seed resets as a forum (its topics' holes, `HStore.holeThreadsIn`), and
a reset's top is at times a ghost (deleted in flight, never stored: `accountResetGhostAll`, `channelResetGhostAll`).
Since C4b.2c a channel seed also draws a revalidation (`HoleOp.hostValidate`) in a space the app revalidates, through the
core path's write (`syncCoreHistoryValidationWrite`: the answer's posts stored, the confirmation's absent ones deleted,
found ones stamped, on a tag view one returned without the tag untagged), against the model's `validateStoreAll`.
The comments opener's close (`writeThreadClose`, `provedThreadCloseApply`) is compared with the Swift's apart, on 100
channel seeds (`testTheOpenersCloseIsTheProvedOne`). Test 2 compares the reset's history as `HStore` lines too (since
C4b.3a, beside M3's `Store` lines). Seeds 1–200, 60 operations each, about a minute and a half; 3,004 fills and 346 revalidations. Beside them,
`testTheLinkedGuardAgreesOnRacedPages` compares the core path's Swift guard on a fill's commit with `writeFill`'s on
every combination of its inputs over ranges within 1–8 (27,648): they agree but where the Swift refuses before its
transaction a page a gap also raced (guarded against raced; neither writes).

## The account machine (`SyncCore/Account/`)

Today's operation queue for the account kinds (the map's "Ingress and the operation queue", "The push path", "The
poll path"), as a total function `State.step : State H → Input H → Stepped H`; the M1b plan's Task 2 is the table of
its rows, each a named function in `Step.lean`. Only the head of the queue runs, waiting for one token; an input with
any other token changes nothing. Tokens count from 0 in every `initial` core, so a token is unique only within one
core's life: a host must never deliver a result from before the core was created (the world's kill drops everything in
flight; M2's host drops them too, or tells cores apart). Today's behaviour is kept, open issues included: Q5 (pushes arriving during a gap wait
are dropped), Q6 (the restart arm polls again at once), every getDifference error but AUTH_KEY_DUPLICATED retried after
`min(5000, 200 · n)` ms. `H` is the host's content, never inspected: `Unit` in the model, `Handle` in the app (M2a).
Since M2a it is the whole queue: the poll's read, `pts_total_limit`, `differenceTooLong` and the reset, chain ends and
channel resets, event deliveries, custom operations, the barrier and prebuilt replays. Not yet in it, each with its
phase: the notification extension's policy and a second core on the store (M2b); channels (M3); holes and fills (M5);
the outbox (M6). A pushed `coveredReset` (launch sync time, Part 2) is a session reset the running poll will answer:
the host maps a reset to it when the engine listed that poll's request as valid in the new session
(`docs/state-sync.md`, "The core path"), and the machine sequences it as nothing (not `isReset`, no span, no follow-up
poll; `SequencingTests`, `AccountTests.resetDuringPoll`); a `reset` keeps its poll.

TelegramCore's host (`Sources/State/Core/SyncCoreHost.swift`, `docs/state-sync.md` "The core path") feeds the machine
one input at a time on the manager's queue and performs each effect before the next; `Impl.deinit` tears it down, so
no result reaches a later core. It runs when `AccountStateManager.init(…, useLeanSyncCore: true)`: on
`:TelegramCoreTestsLeanSyncCore`, and in the app when `ios_lean_sync_core` or Debug Settings ▸ "Lean sync core" turns
it on.

## The world and the theorems (`Model/World.lean`, `Proofs/`)

The world (design section 7): the model server, the store, the core, and the network between them. Initial worlds are
`Server.make` with a store holding its state and no messages (`World.initial`), or with an empty store, a fresh login
(`World.fresh`, M8a), the core not launched; every later server comes from mutations. Pushes may be dropped, duplicated, reordered and delayed, and a dropped push owes a session reset, delivered
later as a push of `[.reset]` (MTProto resends an update within its session; a lost session reaches the client as
`networkSessionDidReset`), or as `[.coveredReset]` while the app core's running getDifference is unanswered or was
sent after the drop (`Choice.deliverCoveredReset`, `World.coveredResetReady`; launch sync time, Part 2): that poll's
answer is computed after the drop, so it covers what the drop lost (`linv_step`'s arm through the ghost fields
`dropToken`/`dropMark` and `LInv.dropCovers`; `covered_reset_no_poll`, `sequence_coveredReset`). The model's boundary: a
poll whose answer was computed before the drop and is still on its way is not admitted, though the host covers any
poll still pending in the engine; in reality the engines never let such an answer cover a reset. MtProtoKit drops it
(an answer matches only a request's current message id, which a resend below `first_msg_id` replaces); the Rust
session drops it from the next packet on (the resend removes the old msg_id from `by_msg_id`) and, when it arrives in
the notice's own packet, takes it (S16) but flags it, and the reset that packet emitted no longer lists the request
(`SessionEvent::Result.invalidated`), so that reset polls. The refresh world (`Model/RefreshWorld.lean`, launch sync time Part 4a) composes with
the M3 world as `FWorld` does, with the hold as `OHeldWorld` has it: the server's version per entry, change pushes for
the push-signalled entries, and a lost one owing the M3 world's session reset through `Choice.dropOther` (a lost push the
M3 world does not model: `owedResets` and the drop ghosts, no push erased); a reset's delivery, covered or not, makes the
push-signalled entries due, and a delivered push its entry (the host reads both where it receives them, before the
account machine could drop the group, Q5). Only the attach-menu bots are push-signalled. `updateConfig` is best-effort
and never guaranteed to come (owner, 2026-11-25: poll as if it is not coming), so the app configuration's hourly period
is its guarantee: one that arrives makes it due at once (the model's `refreshRequested`), one lost with a session is
owed nothing, and a session reset does not make it due. A
definite refusal (`RefreshOutcome.refused`, fed as an answer that stores nothing) and a transcription failure (an
answer with the guide's wait) are outside the model, whose answer always stores. Requests may fail, transiently only; an answer is computed when the server answers and
delivered later. A kill drops the core and everything in flight; a launch starts a new core, whose first poll reads
the store (`readPollInputs`, answered with the store's state and the world's `pts_total_limit`, drawn for one run in
three). Pushes made while the app's core is down wait in the network and are delivered after the launch, where the app
loses them before its update sink is registered; both converge through the launch's poll (M1b's deferred minor 4).
The world delivers events (`dispatched`) and, since M3, answers a chain's end taken while a channel reset the chain's
slices started still runs (`contextPending`; `resetsSettled` → `channelResetsEnded`).

Since M2b: a poll past the limit meets `differenceTooLong`, and the account reset is two moves, the server's dialogs
answer (every chat's top) and the host's write later, as the core path makes it (phase C2,
`Store.accountResetWrite`): with the stored pts at or below the reply's, `Store.resetTo` (the ghost tail deleted, the
tops stored, a hole below each, the reply pts); past it (another writer, the extension, moved the account while the
reset ran: `keepsHigherStoredPts`), `Store.resetPastTo` (the stored pts kept, each listed chat's top stored, nothing
deleted, every chat holed up to the higher of its top and its newest stored id). Its channels' part
(`ChannelStore.resetDialogs`, `resetChannel`): a channel past its answer keeps its state and every post, holed up to its
top (to its newest + 1 with posts above it), its top stored unless a log entry in (answer pts, stored pts] touched it
(`Server.touchedBetween`, standing for the host's records of recent deletions and edits); at its answer it gets its top
and a hole below it, its state unchanged; behind it the top, the hole and the dialog's pts with `invalidatedPts`;
without a state the top, the hole and the pts, `invalidatedPts` only when it stored posts. A post above a channel's top at
or behind its answer is deleted, as the channel machine's too-long answer and reset (`tooLongPlan`, `resetPlan`)
delete theirs: the host keeps them under `invalidatedPts`, and this store stays coarser (owner, 2026-12-01). The holes
a channel's reset writes below its top at its answer, and up to its newest stored post past it, never shrink in this
store, so `ChannelAgrees` and `ChannelSynced` excuse those ids from then on (accepted by the owner, 2026-12-02: C3's
finer store supersedes this one). So the store has holes. The notification extension is a second core on the same store and
server (`World.ext`, `Policy.notificationExtension`, one poll per launch), so the app's projection can fall behind the
store and its commits can be rejected. The app's foreground feeds `storeChanged`; custom operations, the barrier and
prebuilt replays are environment moves. `Agrees`, outside the store's holes: a message id no log entry above the
stored pts touches is stored exactly as the server has it, and a message the server has that was created at or below
the stored pts is stored. `ChannelAgrees` says the same of each channel, over the channel's log and the store's channel
part (`Store.channels`). The domain is any shape, channels included (one chat is the smallest); `Reachable` also
requires `0 < limits.differenceSlice` and `0 < limits.channelTooLongMessages`.

Since M8a a first launch is an account reset, and since M8b one batch: a launch over a store without a state sends
`firstPage 50 32` (`Request.firstLaunchBatch`), getState with the root list's and the archive's top pages, one request in
`World.requests`. The host also sends the account's folders in that batch (`messages.getDialogFilters`, unchained) and
stores them in the commit's transaction; folders are app settings with no pts, so the model has no part of them. The
batch's `.answer` holds the server's state (`firstLaunches`); `.answerFirstPages` computes the pages then,
after the state, as `invokeAfterMsg` makes the server do (S-1), holds them in `batchPages` under the batch's token and
delivers `Answer.firstPage`; a failure fails the whole batch. The core's `firstLaunchCommit t batch st` effect takes the
held page of `(batch, st)` into `firstLaunchAnswers` (with no held page, which no run reaches, it computes the page
then), and `commitFirstLaunch` writes the state with the page in one write (`Store.firstLaunchTo`), or nothing when
another writer stored a state first; the account reset
(`commitAccountReset`) writes nothing into a store without a state. The page is the root list's pinned chats with a
top, in the server's pin order, then the `resetPage` (50) most recent tops of the root list's other chats, channels
among them (`World.pagePeers`); the archive's page is its `archivePage` (32) most recent tops (`World.archivePeers`).
The server's pins and archive are a static arrangement (`Shape.pinned`/`archived`, `Server.arrange`). A listed chat
(on either page, `World.pageLists`) gets its top and a hole below it; a chat the pages leave out a
hole up to the higher of its top as of the answer and its newest stored id (`ResetTop.hole`), so what the model claims
outside its holes, Postbox's whole-history hole (cut above by the next stored message) claims too; a listed channel its
state, top and hole (`ChannelStore.resetDialogs`). The chat-list world models the root list only: its pinned chats stay
dialogs, which pages skip (`pageOf`) and the top hole's write includes first (`ChatListStore.writePinned`); it holds the
pins, the page and a hole below it, none when the page holds every unpinned chat (`ChatListWorld.resetToPage`). The
archive stays outside it: the reset's lines carry the archive page and its top hole (`listLines`). The channel machine and the domain machines (chat list, topic lists,
read state, outbox, follow-ups) start at the first stored state: a launch starts them only over a store with one, and
the first launch's commit starts them (`channelsStarted`, each domain's `afterMain`). The host does the same
(`SyncCoreHost.othersStarted`, `docs/state-sync.md` "The other machines start at the first state").

Phase C3 ([plan](../../../docs/superpowers/plans/2026-12-03-phase-c3-one-world.md)) makes `SyncWorld` the one world
the others are projections of. A page's position and its observation are M3 moves (O1: `World.pages`,
`Choice.recordPage`, `Choice.observe`, which the one world reaches through `answerPage` and `observe` and M3's random
runner never draws), so a reachable one world's M3 part is M3-reachable (`sw_main_reachable`) and every M3 theorem,
liveness included, holds of it. The seven queue domains' worlds join it whole and unheld (O2: `cl`, `tl`, `rs`, `ob`,
`rf`, `rx`, `ct`; each moves by its own world's moves and, on every M3 move, as its world's `.main` step sets it,
`domainsAfterMain`), so each is a projection with its safety theorems carried (`Proofs/One/Domains.lean`); history and
the priority world's held domains are not among them. Beside M3's store sits the finer store (O3, `Model/RStore.lean`):
the account's state, the channels' states and owed resets, and per chat Postbox's history (`HStore`) with each stored
message's dates, written as the host writes from the same M3 move (in-order delivery, the too-long replay, the core
path's account reset and first launch, M3's touched rule for a past channel top, O4). Where M3's write is coarser, the
ghost `kept` names the posts the host keeps and M3 deleted; an account message follows M3's account-wide key. It refines
M3's store at every write (`sw_refines_always`): the same state, channel states and owed resets, and the same messages
but the kept posts. How the two stores' holes relate is not part of it: the host holes below a chat's first delivered
message, which M3 never holes (the plan's R4, pinned false by `RStoreTests`). The history's own ids are proved (C4b.3a,
`sw_stored_always`: every dated id lies in its chat's history). The finer store's too-long write is the proved
composite's (`RChat.tooLong`, `tooLongStoreAll mainOnly`). G of its history against the one world's server (`agreesB`:
G1, every server id stored, holed or above every stored id, against the current server; G2, every stored id no log
entry above the stored pts touches holed, unverified, the server's or a history-clear top) is checked after every step
of the runs and, since C4b.3b, proved (`sw_history_agrees_always`, `Proofs/One/Agrees.lean`). It does not follow from
M3's `Agrees` and `Refines` (M3's store keeps deleted messages under holes the finer store has cleared), so it rests on
the finer store's own invariant, whose clauses the runs check too (`RStore.gClauses`, `invClauses`, Booleans): a server id
made by the stored pts is stored or holed; one made later is too, or lies above every stored id and the anchor; above
the anchor everything made by the stored pts is stored, holes aside; a stored id is excused as G2 says, above the anchor
without its hole; stored ids were made in the chat, and the anchor is at most an id the log made; and, for a reset in
flight at reply pts `R`, every server id made in `(R, stored pts]` is stored. Its hypothesis, `Fits`: every id the
server's logs made is at most `topId` (the holes end there, an Int32; the model's server numbers without a bound). The
runs reach every write in three modes, `one`, `oneFresh` (from a fresh login: a first launch's write) and `oneOvertake`
(the extension overtakes account resets: the past reset's). They found one model defect: a past reset anchored a chat
its page left out at its newest stored id, so the next in-order delivery cleared the hole over messages never stored;
the host holes the chat and leaves no anchor (`writeResetChat`'s `.unlisted`), and so does the model now
(`RStoreTests`). Since C4b.3b-2 history's machine is in the one world too (`Model/OneHistory.lean`, the world's
`hist`, its `.hs` moves: the machine's own, its host's and the views'): its fills, links and revalidations write the
finer store's main histories, an id a confirmation finds gone is deleted and kept in the ghost `gone` while M3 still
dates it (so `sw_stored_always` reads "in its chat's history, or in `gone`", decision H4), what the app's process heard
deleted is kept in `heard`, and a reset, a too-long answer or the extension's account commit is a gap for the pages in
flight of the chats it wrote. The runs check history's clauses after every step (`OneHistory.clauses`, 13) and on the
quiesced world (`goodClauses`, 7); `world-main`'s sixth argument `plain` leaves history's moves out. G stays proved over
the grown world: `sw_oneInv_always` (`Agrees`) carries G, what the app heard deleted (`HeardOk`), the page records
(`RecordsOk`) and the machine's facts (`MachOk`) across every move (M3's: `gInv_next`, `heardOk_next`,
`recordsOk_next`, `machOk_next`; history's: `oneInv_hs`). A channel's own reset may lower its pts below a deletion the
app heard and store the id again, so `HeardOk`'s channel clause asks only of the ids a page asked or found since the
channel's last gap. Liveness is joint for M3 and the seven domains (C4c): `sw_hold_always` (`SwHold`, with `SwPri`:
the glue posts only priority inputs and never a refresh launch) lets a held world release by its own moves
(`sw_released`: a tick past every timer queues the cap's fire, the runs reach it), so M3's quiescent runs lift
(`sw_lift`, `SwRelease`) and `sw_m3_synced_reachable` reaches M3 synced and terminal with nothing held or kept; from
there each domain's quiescent run is its own moves (`sw_<domain>_lift`, `SwDomains`), and `sw_m3_domains_synced`
joins them, every viewed peer's topic list included (`tl_all_synced_reachable`). History joins it (C4d):
`HistoryWorld` numbers each chat by its own next id (`HChat.next`), the one world's history projects to a
`HistoryWorld` (`OneHistory.project`, whose cleared ids are the history-clear tops the world's ghosts excuse), and the
projection is `HGood` once the one world is synced and terminal (`sw_hGood_synced`). History's quiescent run then
replays as `.hs` moves (`hs_run`, by `history_synced_good`'s run, restarted whenever a commit takes a heard id out of
a store, on the heard ids not yet deleted), so `sw_synced_reachable_left` (C4f): from every reachable one world under
`Fits`, quiescent steps reach M3 synced and terminal with nothing held or kept, every domain synced and no viewed space
of history's projection with a hole but a left channel's (`HistorySynced.bK` over `projLive`, the projection without
the left channels' chats); `sw_synced_reachable` is its corollary with no channel left. `HistoryWorld` refuses a request
or a confirmation of a chat it does not know with the server's definite error (`refuse`, `refuseConfirm`; a
confirmation by the chat its answer reads, its page's, `confirmChat`), as the one world refuses a left channel's
(`OneHistory.refused`, by the same chat), so the run from `projLive` replays: a refusal as the one world's, any other
move as the full projection's (`next_chats`). `history_synced_good` concludes `bK` (an unknown chat's views excused),
`history_revalidated_good` takes `KnownViews`; `history_synced_reachable` and `history_revalidated_reachable` keep
their statements (every view's chat is known on an `HReachable` world, `knownViews_always`). The runs' quiescence takes
the domains' and history's moves too, and asks the quiesced world's read states, outbox, refs and refreshes synced
(`domainsSynced`) and history's projection with a left channel's views excused (`historySynced`, `HistorySynced.bL`;
`WORLD one quiesced with a left channel` counts the seeds that end with one). `WORLD one history reached` counts the
refusals too; a confirmation whose page's chat is not the chat it names never comes up on the runs (the core confirms
with its fill's own entry), so `SyncWorldTests` builds one by hand. Filling the reset's
holes is C4g's: the runs' quiescence then revalidates every viewed main history (`SyncWorld.revalidateQ`) and asks it
exact (`historyExact`, `HistoryExact.bK` over the live projection: no hole, no unverified id, every server id stored,
nothing stored the server lacks but a history-clear top; `WORLD one inexact quiesced worlds`), and
`sw_exact_reachable_left` proves it: `hs_runK` replays revalidation's liveness (`history_revalidatedK_good`, the views of
chats the world does not know excused, `RevalidatedK`, as `history_synced_good` excuses their holes) as the one world's
moves, and at a synced world G's `made` and `ghost` with the log at the stored pts leave nothing else
(`exact_of_revalidatedK`). A chat nobody views keeps the reset's holes, as Postbox does; the theorems hold for every set
of views. `dialogTopAll`'s `newState` (O6) is the old path's alone: on the core path no dialogs answer gives a channel its
state, the page since M4 and the pinned chats' sync and a folder's dialogs since C4h (the host hands such a channel to
the channel machine, a too-long hint), so the one world never needs it. A chat-list page's dialog top is history's move since C4e
(H7): `.hs (.dialogTop peer false)`, the page's answer and its write one move at the chat's server top then, never giving a
channel its state; every theorem above holds with it (`oneInv_hs` through `HistTop`, the stores well formed through
`HistWellStep`), and the runs draw it. The runs' `heard` clause (`OneHistory.clauses`) asks what `HeardOk` proves, of
the ids a page asked since its chat's last gap: a dialog top may store again an id a stale reset took as its ghost tail,
which a later reset keeps under its hole once the server deletes it (`oneOvertake`'s seed 14033). Threads and tags
are in it since C4k: a ghost map of each message's spaces (`RStore.spaces`, keyed by id alone: the main history, a
thread at most, its tags), which the projection carries; the machine wants, validates, views and links any valid space,
seeds one, and retags a stored message into more spaces (`.hs (.retag …)`, guarded by `OneHistory.joinClear`: no page
of the chat answered in a space the message joins justifies it, and no other chat's server has the id or stores it). G
holds in every space of every account chat and channel (`sw_history_agrees_in_always`, from G on the main history and
P outside it, `SpInv`), and from every reachable one world quiescent moves reach one where every validated view of a
live chat is exact in its space (`sw_exact_in_reachable_left`, `HistoryExactIn` of the live projection;
`sw_exact_in_reachable` with no channel left): revalidation's run (`hs_runK`), then, at its end, P, G's `anchored`, and
an account chat's holes before an anchor and ghosts outside the main history (`XOk`, `AcctX`, `sw_acctX_always`: the
standalone world's `ConfOk` and `GhostsOk` of a confirming chat at the stored pts); a channel needs neither, having
nothing made without an anchor and every ghost unverified (`ChanOk.root`, `ChanOk.marked`). The runs check exactness and
G in every space of the live projection after quiescence.

Where each theorem is checked:

- `SyncCoreProofsCheck` (every app build, an input of the bindings): `Proofs/Account/Step.lean`, the machine alone
  (`step_wellFormed`, `step_ignores_unknown_token`, `step_tokens_fresh`); `Proofs/Channels/Step.lean` and `Fresh.lean`,
  the channel machine's (`answered_unknown`, `committed_unknown`, `timerFired_unknown`, `fresh_step`); the scheduler's
  (`Proofs/Sched/`) and the one step's (`Proofs/One/Machine`, `Hold`, `Silent`, `Status`, `Released`).
- `ModelProofsCheck` (every app build since M8a: a gate of the bindings beside `SyncCoreProofsCheck`, so a change that
  breaks a theorem does not build; a changed proof set re-checks in about 3 minutes, an unchanged one is cached;
  `ModelProofsTest` runs it in `Make.py test --suite sync` too). The axiom check imports every listed module at once,
  so a declaration's name must be unique across them all (a clash fails it with "environment already contains"), which
  a `lake build` of one module does not show. The one step's first world (phase B, Task 10): `Proofs/One/Observe`,
  `World`, `Kept`, over `Model/SyncWorld.lean` (the layout table), with the one step's own theorems listed again; the
  one world's (phase C3): `Proofs/One/Domains`, `RStore`, `Stored` (C4b.3a), and `Chat`, `ChatLog`, `ChatServer`,
  `ChatAccount`, `ChatReset`, `ChatChannel`, `ChatFloor`, `Agrees` (C4b.3b), and history's in it (C4b.3b-2):
  `PageRecord`, `RecordAccount`, `RecordChannel`, `GKept`, `Records`, `ChatCommit`, `HistEntries`, `HistTokens`,
  `HistProject`, `HistCommit`, `CoreAlive`, `HistInv`, `HistAdopt`, `HistStep`, `HistCtx`, `HistMach`, `HistRecords`,
  `HistWrite`, `HistM3`, the joint liveness (C4c): `SwPri`, `SwHold`, `SwRelease`, `SwDomains`, and history's in it
  (C4d): `HistWell`, `HistWellStore`, `HistWellStep`, `HistGaps`, `HistGood`, `HistSame`, `HistAlive`, `HistTrip`, the dialog top's (C4e): `HistTop`, the reset's holes filled (C4g): `HistReval`, and threads and tags (C4k):
  `HistRetag`, `HistMarks`, `SpStore`, `SpChat`, `SpAccount`, `SpChan`, `SpKept`, `SpCommit`, `SpHist`, `SpAgrees`,
  `SpGhost`, `SpGhostM3`, `SpGhostStore`, `SpGhostHist`, `SpExact`.
  First launches (M8a, `Proofs/World/FirstLaunch.lean`):
  `first_launch_atomic` (a reachable store without a state holds nothing: no message, no hole, nothing of channels),
  `channel_silent_before_state`, `ext_never_installs_state`; each domain's `*_silent_before_state` (`cl_`, `tl_`, `rs_`,
  `ob_`, `rf_`: its machine has not started while the store has no state); `cl_first_launch_lists_page` (`Link`,
  `PageAfter`: right after the commit the chat-list machine runs and the store holds every pinned chat and the
  `resetPage` highest unpinned chats, each above every unpinned chat left out, under one hole covering exactly those,
  none when every chat is included). The first page in one round trip (M8b, `Proofs/World/OneRoundTrip.lean`):
  `first_page_one_round_trip` (in every reachable world whose store has no state, every request the app's core has
  sent or is sending is the batch, `Request.firstPage`; its running head is the launch's read, the batch or its retry,
  or the batch's commit (`NoBasis`), never a getDifference or a reset; at most one batch is in flight, sent, held as its
  state or as its page; a batch is sent only when nothing of another is left), and `first_commit_from_one_batch` (every
  page a batch holds and every first launch's answer the write takes is a state with a page the server computed at or
  after it, `FirstAnswerOk`), and `first_commit_takes_its_batch` (without a stored state, every pending
  `firstLaunchCommit t b st` finds its batch's pages held under `(b, st)`, so the commit takes them and never computes or
  fetches a page of its own: the `BatchHeld` invariant, through `commit_source`, only the batch's answer emits a commit,
  for that batch and state). The first two are corollaries of the invariants (`linv_of_reachable`: `LCore.projNone`,
  `storedPoll`, `LInbox.one`; `ResetsInv`). `batch_answer_commits` pins the row itself: with the batch running, its state
  goes straight to its commit as the one effect, any other answer sends the batch again after the backoff; a row that
  waits before the commit, or sends a getDifference first, fails it. Every theorem below holds over
  fresh worlds too:
  the server's three laws (`ServerLaws`); what a commit does to `Agrees` (`Commit`); the world invariant `Inv`
  (`Invariant`); safety, `agrees_always`, `pts_monotone`, `deletes_only_known` over the store's account part
  (`Store.acct`) and `extension_never_resets` (`Safety`); the channel invariant `ChInv` (`ChannelInvariant`, with `Inv`
  on every reachable world: `inv_chInv_of_reachable`) and per channel `channel_agrees_always`, `channel_pts_monotone`
  and `channel_deletes_only_known`, whose exceptions are a write with a hole and the account reset's channel write
  (`ChannelSafety`); `synced_stable`
  (`LivenessInvariant`, from safety); `terminal_synced` (`LivenessStep`: every move keeps the liveness invariant
  `LInv` with `LInbox`, `linv_step`, so a world with no quiescent step left has nothing pending to cover an entry
  above the stored pts) and per channel `channel_terminal_synced` (`ChannelLiveness`); `quiescent_bounded` (`Liveness`:
  every quiescent step lowers `Φ = (delta + 1) · acct + chMeasure`, `phi_step`, at most `World.bound`: the account's
  measure with the channel-reset context's latent unit (`LivenessMeasure`, `AccountLatent`), lowered by every account
  step; the channel measure (`Model/ChannelCost.lean`; `ChannelCost`, `ChannelDecrease`), lowered by every channel
  step; `delta`, what an account step adds to it (`ChannelDelta`)), and with them `run_to_terminal` and
  `synced_reachable` (`Liveness`, every member channel synced too). The chat list (M4, `Proofs/ChatList/`): safety
  `covered_always` and `cl_step_main` (`Safety`); liveness `c_synced_reachable` (`Liveness`): from every reachable
  combined world with a view on the list, quiescent steps reach M3's synced world and a chat list with no hole, every
  dialog listed. It runs M3's run first, then only chat-list steps: a drain by the failed answers in the inbox and then a
  weight along a fill's pipeline (`Measure`: `drain_step`), and from a quiet world one fill of the first hole
  (`fill_cycle`), which lowers `clH` (each hole weighs one and the dialogs it covers). The machine invariant it needs
  (`Live`: fresh tokens, a running fill and every backoff timer with something in flight, an idle machine with nothing
  to start; `Machine`: `start` and each row) and the cores' link (`Link`: only an M3 kill or launch moves the app's
  core) hold of every reachable world (`cInv_always`). The theorem is existential and its runs have no page failures
  (`.fail` is not quiescent), so "a failing hole starves no other" (D-b) is the machine's own lemma,
  `start_sends_of_ready` (`Machine`): with nothing running, any wanted hole not backing off is sent.
  History (M5, `Proofs/History/`): `history_agrees_always` is G (`docs/state-sync.md` rule 31) on the main history:
  in every reachable `HistoryWorld` a server id that is neither stored nor in a hole is above every stored id, and a
  stored id outside holes is the server's or unverified (`HAgrees`); the ids a channel's difference still owes
  (`behind`) excuse nothing. G holds in every space too (`Proofs/History/Spaces.lean`: `history_agrees_in_always`, as
  a Boolean `historyAgrees_b_always` of `HistoryAgrees.b`): a message lies in the main history and in the spaces fixed
  with the world (`HistoryWorld.spaces`, `MsgSpaces`: a thread at most, tags of `hTags`; `spacesOf`, `serverIn`), and
  each space but the main history keeps its own holes (`spaceHoles`, `holesIn`; a space no store touched is one hole
  over every id). It follows from `SpacesOk` (`spacesOk_always`): P, an unstored server id of a space under no hole of
  it is above what the space proves (`provenIn`: its newest stored id, the anchor and, in a thread's own space, the
  thread's fill mark, as the host's `historyFillSpaceProvenTop`); a fill mark is 0, stored or not the server's
  (`MarkOk`); a confirming chat without an anchor holds every unstored server id of a space under a hole of it but the
  ids it is owed (`ConfOk`). It holds in channels, private chats and basic groups alike (the confirming chats,
  `reconciles`): a confirming chat's stored id the server lacks is under a hole or unverified and, without an anchor,
  below every owed id (`ChatOk.confGhosts`: its fills confirm such ids gone, in-order delivery anchors above them), and
  only a chat that does not confirm finds, without an anchor, every server id made after a page's answer stored or owed
  (`AnchorOk.afterNone`). It holds whatever the machine plans and whatever other writers store, through Postbox's
  anchor rules (`AnchorOk`, the anchor `synced`): a store out of order holes `[A + 1, id − 1]` below itself
  (`foreignWrite`: a thread's, the pinned list's, a reply target's, `.Random`); in-order delivery (`newMessage`;
  `newMessages`, a push of several messages of one chat stored as one batch, which `newMessages_chain` proves the world
  `missed` for each of them and then a page of all of them makes, so the invariants take its step as those moves,
  `HChain`; the quiescent `deliverOwed peer more`, a page of the difference delivering the lowest `more + 1` owed ids as
  one batch) clears the holes it proves complete and moves the anchor
  (`deliverInOrder`, R1's `[1, x − 1]` without one), and clears the holes above it where nothing is stored above only
  for a batch above the anchor (`clearsAbove`: one at or below it, an owed id a fill to the top passed, proves nothing
  of the next owed id or of a message stored just above the anchor); a fill's other spaces are holed below its page for
  its new ids above `A + 1` (`fillOthers`, as `.Fill`); a push while the channel is behind is owed, not stored; a gap
  holes `[min lo (A + 1), hi]` and raises the anchor, a confirming chat's without an anchor from 1 (the account's gap);
  the too-long answer (`tooLong`) holes from just above the anchor, at 1 without one, stores its top `.UpperHistoryBlock`
  (the main history's and every tag's holes from the top up gone when it lies above the anchor and nothing is stored
  above it: phase C2's H1) and raises the anchor to the top, never lowering it (H2), and on a confirming chat is the
  account reset's write (`accountResetStoreAll`, `ResetState.swift`: every space holed from 1, the anchor dropped and
  nothing owed, then the server's top stored, every stored id above it deleted, the holes from it up gone and the anchor
  at the top), or, with an answer older than the store (another writer moved the account past it and the core path
  keeps the newer pts: `resetPast`, `accountResetPastStoreAll`, its condition every server id above the answer's top
  stored or owed), the same holes with every stored id and what is owed kept, the answer's top stored clearing nothing
  (that writer may have deleted it since: its next fill confirms it), and the chat anchored at its newest stored id, so
  in-order delivery clears only above it (`resetPastNoTop`, `accountResetPastNoTopAll`, when the
  answer's dialog lists no top: its condition every server id stored or owed, nothing stored, and the chat anchored at
  its newest stored id, without an anchor when it stores nothing); a channel's account reset (`channelReset`,
  `channelResetStoreAll`, by `ChannelResetHow`: not in the answer, past, at or behind the answer's pts, without a stored
  state, or moved or stateless with no top) holes every space from 1, keeps the anchor and every stored id (none is
  deleted), stores the answer's top and clears the holes from it up where nothing is stored above it (past the answer
  only above the anchor; at it whatever the anchor, an anchor above the top brought down to it), a forum's
  (`HChat.forum`) topics each holed from 1, their fill marks set aside (`channelResetWrite`, `holeThreadsFromOne`: H4),
  and on a pts jump makes
  the top the anchor, drops what is owed up to it and marks what is stored unverified (a stateless channel's only when
  it stored any before), with no top leaving no anchor; its condition is what the host's case says of the server: every
  server id above the top owed, for `past` stored or owed, with no top every one owed. The host's cases outside a
  condition are reached through other moves (rows in `HistoryWorldTests`): a channel a too-long answer moved past the
  answer is the reset's hole and then its top's store (`unlisted`, `foreignWrite`); a top deleted while the answer was
  in flight, the move, the deletion and the hole again; a forum's topic top newer than the dialog's, the hole, its store
  and then the move; a dialog's top
  (`dialogTop`, `.UpperHistoryBlock`; `HStore.dialogTopAll`) is stored with R2's hole below
  it, clears the holes above it when nothing is stored above and it lies above the anchor, on a confirming chat leaves
  the stored ids above it under a hole from the lowest of them up, and gives a chat without an anchor its first one with
  `[1, top − 1]` holed in every space (`setHistoryAnchorFromDialogTop`), but not a confirming chat that keeps stored ids
  above it (`setFirstHistoryAnchorsFromDialogTops`); it writes no anchor a chat has. The host's
  `setHistoryAnchorFromDialogTop` keeps an anchor above the top (phase C2's H3: lowered below posts under the account
  reset's hole, it let in-order delivery clear that hole; fixed in the host on the owner's word, 2026-12-02,
  `HistoryAnchorLagTests`, the `ghostsHeld` guard; test 5's `dialogAnchor` op keeps such an anchor too) and raises one
  below the top over `[1, top − 1]` holed in every space, where this model, for a channel's owed ids, writes none.
  Postbox's derived anchor (`raised`) follows every store. A fill's
  commit
  is guarded by its own page records (`closeOk`: the page justifies the range, by `window_down`/`window_up`/
  `window_around`; on a confirming chat every candidate it read inside the range was confirmed, on any other the range
  starts at or below the page, `fromPage`, the host's `syncCoreHistoryClosesFromAnswer`; a page sent before a gap
  writes nothing, except on a chat that does not confirm when its range ends below the store's next id when it was
  answered, its ids then unverified: `staleCloseOk`, the channel's `invalidatedPts`, carried by every record's
  `StaleOk`). It holes its own space below where it proves it from (`provenFrom`: the range's start when the page
  reaches it, else the page's lowest id) down to what the store held (`fillHoleBelowPage`), keeps the holes
  below a newer id its chat proved while it was in flight (I-2, `keptBelowNewer`, from the newest id proved at the send,
  `sentNewest`), and on a chat that does not confirm a fill to the top raises the anchor to its page's newest id
  (`fillToTop`). Every rule acts per space as Postbox's `.everywhere` hole index does: R2 holes every space the message
  lies in (`storeOutAll`); R1's, a gap's and the too-long answer's holes go in every space, a thread's above its fill
  mark (`addOthersEvery`, the host's `addHoleInEverySpace`); in-order delivery clears the main history, every tag and
  each delivered message's thread over the whole batch (`deliverAll`); a fill holes its own space below its page down
  to the space's floor (`fillFloor`, a thread's mark
  counted) and each id it newly stores in the id's other spaces (`fillOthers`); a main fill's close takes from every
  tag what it takes from the main history (`closeFillIn`); I-2 keeps per space (`keptBelowNewerIn`, from `provenIn`);
  a channel thread's fill of its own space raises the thread's fill mark (`raiseMark`, `markAfter`); a fill to the top
  first puts the main holes it passes into every other space (`copyMainHoles`, the host's
  `raiseHistoryAnchorOverMainHoles`: every space shares the anchor); `closeOk`'s range
  tops at an Int32 (`int32Max`, the host's `ClosedRange<Int32>`). A link (`link`: the comments opener's or a comment
  link's around fill of any space, an `opener` want; `unlink` withdraws one) goes through the same request, answer and
  commit as a hole's fill. A revalidation (M5b, a fill whose shape `validates`, over a viewed channel's stored unverified ids
  outside holes) closes no hole: sent under the current gaps it stores its page (holed below its new ids, R2),
  deletes what its confirmation found gone and settles its page's ids and the ones the confirmation found the server
  still has (`RecOk.found`), and `HInv.commitValidate` keeps the agreement; sent before a gap it writes nothing
  (`raced`). Its shapes (`safeShape`)
  are every shape Postbox's views and the preloader ask (downward to 1, upward to the top, around with a count of 2 to
  100) but live locations, which close on the server's word alone; around closes rest on the server's `count` and
  `offset_id_offset` as the world answers them (the chat's total, its ids at or above the anchor). `history_synced_reachable`: from every
  reachable history world whose core runs, quiescent steps reach one where no viewed space of a chat has a hole
  (`viewing` holds (chat, space) pairs; `HistorySynced.b`). Its measure (`mu`) is lexicographic: the pages sent before
  a gap (requests, and each token's first record), the ids the chats are owed (`owingN`), the server ids not stored, how
  far the viewed chats' anchors are below the next id (`anchorGapN`, once per view), the ids the viewed spaces hold
  under holes (`hV`, `holeCount`). No quiescent step raises it (a commit that holes a space anew stores a server id, or
  raises the chat's anchor as a fill to the top's copy of the main holes does; an owed delivery takes its batch's ids
  off a chat's `behind`); a drain that fires no timer, then
  the fill of a viewed space's first hole lowers it: its commit stores a server id, raises the anchor, or, its space
  proving no more than at the send so that I-2 keeps nothing, takes the hole's top out of the space
  (`commit_progress`). `history_revalidated_reachable` (M5b, `Proofs/History/Revalidation.lean`; per
  space since C4b.2c): the same runs also leave no stored id of a viewed space the app revalidates unverified outside
  that space's holes (`Space.validated`, the app's set: the main history, a thread's own space, every tag's
  but live locations' (`64`, no search filter; since C4j, before it only music and pinned), in the whole chat or a
  thread, no custom tag's; `HStore.toValidateIn`, `validatedViews`; the
  model's revalidation is a batch of one viewed space, `validationEntryIn`, fed for a view of it, as
  `HistoryViewStateValidation.swift` cuts its batches; `Revalidated.main` is the main-history statement it had before).
  It is the corollary of `history_revalidatedK_good` (C4g), which needs no view's chat known: a view of a chat the world does not know is excused (`validatedViewsK`, `RevalidatedK`). Its measure is lexicographic: `mu`, then `vV`, the validated views' ids to validate, of known chats; a step that can add one (a stale page's commit, a close that uncovers tagged ids,
  an owed delivery) lowers `mu`. It rests on two invariants of every reachable world: an unverified id is stored
  (`AnchorOk.unverified`: a deleted or gone message's tag goes with it, as in Postbox) and a space is viewed once
  (`viewing_nodup`). `history_exact_reachable` (phase C4i, `Proofs/History/Exact.lean`): the same runs, with every
  owed id delivered too (`exact_settled`: an owed delivery lowers `mu`), reach a world where every validated view of a
  known chat stores exactly its server's ids in its space (`HistoryExactIn`, `ExactIn`: no hole in it, no unverified
  id of it, every server id of it stored, every stored id of it the server's or a history-clear top). At its end an
  unstored server id outside the space's holes lies above the anchor (P, `provenIn`), where everything is stored or
  owed (`ChatOk.above`), or, without an anchor, under a hole (`ConfOk`, which holds for every chat: generalized in
  C4i, the confirming chats' clause with it); a stored id the server lacks is unverified on a channel (`HInv.ghosts`)
  and on a confirming chat under a hole of every space but the main history (`GhostsOk`, `Proofs/History/Ghosts.lean`
  and `GhostsKept.lean`: its fills confirm such an id gone in whatever space they fill, `closeOk_noGhostIn`; until
  then it waits under the hole of the gap or reset that left it, in-order delivery clearing only above the anchor). A
  thread's history start asks the stored ids of its space below it unverified (`historyStartOk`, C4i:
  `HistoryStartFacts.ghostsIn`), and every page record's ids are real ones (`StaleOk.real`), so every chat's stored ids
  are in `[1, topId]` (`GhostsIn`'s first clause) and revalidation's `toValidateIn` misses none. A live location's
  and a custom tag's views, which the app does not revalidate, are outside it. What an open view shows (R6, `Proofs/History/Views.lean`): the view world (`HViewWorld`) runs the
  history world's moves, each followed by every open view's update (`updateViews`, `HStore.viewAfter`, Postbox's
  `MessageHistoryView`): opened at the bottom, a view shows its space's stored ids above the space's highest hole; then
  it keeps what it showed that is still stored and shows every other stored id of its space unless a hole id the store
  lacks lies strictly between it and the kept block (`holdsBack`, `HistoryViewHoldBack`: an id at the block's edge shows
  under a hole of its own); with nothing kept it opens again. `history_views_always`: every open view shows ids the store
  holds in its space, and every server id of the space between two of them (`ViewsOk`), from G in every space and what a
  history step keeps (`HKeeps`: a server id below the old next id was one before, a stored server id stays stored). The
  host's clipping of a stored id inside a hole the view was made with is not modeled; the host shows at most what the
  model shows, less a lowest segment. The views steer no move, so the history theorems hold of the view world's runs
  (`hv_reachable`).
  `Proofs/Trailing.txt` is empty.
- What the world reaches, and so what the theorems and world runs cover: pushes of one `withPts` update each (a new
  message, an edit, a deletion) and `[.reset]`; differences whose other updates are edits, deletions and `.other`;
  transient failures only; two writers (the app's core and the extension's), so a commit can be rejected (Q6's restart
  arm) and `storeChanged` arrives; `differenceTooLong` and the reset; the legacy inputs; a store that holds its state
  from the first launch's commit on (the batch and its commit); `launched` only to a new core; chain ends
  taken while a reset the chain started still runs (M3). What stays trusted there: that the host writes what the model's reset commits write (differential test 2, both
  resets) and starts its other machines where the model does (`LeanSyncCoreHostTests`); the first launch's batch's
  three assumptions (M8b): S-1, the server runs a request sent under `invokeAfterMsg(m)` after `m` (the world computes
  the pages at `answerFirstPages`, after the state's `.answer`); E-1, each page the core gets was answered by a send
  whose `invokeAfterMsg` named the getState send whose answer is the state, enforced by the engines (each reports the
  message id an answer is for and the one its send's `invokeAfterMsg` named, `NetworkEngineResponseInfo`; a message id
  prepared again with another chain reports none) and checked by `Network.requestFirstLaunchBatch`, which answers
  `.repeatNeeded` otherwise and the host sends the batch again. How often each went out does not matter: getState and
  getDialogs only read, so executions whose answers are not used change nothing (`MTRequestTransmissionTests`, the
  Rust engine's `transmissions` tests and `ffi_completed`, its mapping test, `FirstLaunchBatchTests`); S-2 (owner,
  2026-11-08), a chat list's top page carries every pinned chat of the list, in pin order, whatever its limit, the
  archive's too (the host takes the root's pins from its dialogs' pinned flags, no getPinnedDialogs:
  `testPinsComeFromTheRootAnswer`); the counters host's stats view (unread counters plan 4, `CounterWorld.noteStats`):
  Postbox's `messageCounterStats` view emits once per transaction that changes a shown key's stats
  (`ViewTracker.updateViews` per `PostboxTransaction`, `ValuePipe.putNext` when a combined view's replay changed it),
  the host takes every emission (`deliverOn`) and feeds the machine each confirmed bit that differs from what it told it
  (`SyncCoreHost.showMessageCounters`), so a bit that flips twice between two feeds is fed twice; the world models it
  by forgetting what it told of a key whose bit moved; the differential test arranges
  pins and archived chats on both servers (`mirrorArrangement`). The worlds' servers keep their pins and archive fixed:
  a pin, unpin or move to the archive after the reset is not reached. The rows for
  AUTH_KEY_DUPLICATED, flood waits and definite errors, `withQts`/`withSeq`/`withDate`/`updatePts` groups, web-page
  records, `launched` to a running core, and the reset's
  `dialogsNotModified` and stale-answer restart (a first launch's too) are checked only by the `#guard`s in
  `SyncCore/Tests/` and by the Swift suites on the core target. Holes are made by the
  reset and never filled in M3's store (fills are M5's), so `Synced` says nothing about a chat's history below its top after a
  reset; the finer store's are, for every viewed chat (`sw_exact_reachable_left`, C4g).
- Liveness rests on the network failing transiently: an AUTH_KEY_DUPLICATED answer ends a poll cycle short of the
  server's pts (today's behaviour), and the model never gives one. `World.bound` (`Model/Bound.lean`) is
  `(delta + 1) (acctBound + 1) + chMeasure`; `World.acctBound` is `128 (work + 1) (gap + 2)`, the
  gap from the world's floor (`World.floor`: the lowest of the stored pts and every reply pts in flight, since a
  reset's write installs its reply pts even below a store the extension moved past it).
- The measure (`LivenessMeasure`) prices each core's running head by its one item on its way (`LInbox.one`, the
  extension's `LExt`) and its poll phases by the gap, `64` per pts: the app's to the floor, the extension's to the
  store. A head whose commit will find the store moved carries the restart's surcharge (the app's `48`, the
  extension's `26`), so the other writer's write pays the flip it causes: a write that raises the pts by the gap's
  drop, a final commit (differenceEmpty keeps the pts) by its cheap result. The reset's path is priced by its reply
  pts `P` and pays the extension's rise to `P`; `LRP` says a reset in flight carries its head's own `P`. The
  extension's poll is priced with server pts `0`: its `differenceTooLong` ends the poll, no reset to pay for.
- The channel measure (`Model/ChannelCost.lean`, computable so `World.bound` counts it) prices per channel its gap
  (`Kp` per pts), its wants and held pushes, its being behind while idle (the user opens it), its running stage
  (stale bases and rejected commits cost a re-poll or re-reset, a reset's dialog reserves `Kp` per pts) and the items
  on their way. Its proofs work on one channel's environment (`Env`, `Facts`): the core's lemmas bound `pot` (the
  stepped channel's part, `ChannelCost`), `fed_split`/`measure_split` (`ChannelDecrease`) put the rest of the world
  aside. Its constants and why: `docs/superpowers/plans/2026-10-29-lean-sync-core-m3/task4-design.md`, "What the
  proofs settled". A gotcha: a `match` restated in a proof compiles to another matcher than
  the definition's, so rewrite with membership lemmas (`readStale_iff`, `commitStale_iff`), not with the lambda.
- Proof style that holds up here: the core's rows as equations (`step_answered_plan`, `start_poll`, …) rewritten
  into, not unfolded; one lemma per row; the world after a core step as `World.after`.

The compiled world runs in `TelegramCoreTests` (`WorldRunTests`): seeded random sessions of the core against the
model server, `agreesB` and the stored pts checked after every step, then quiescence to `syncedB` within `bound`.

## Rules that do not show up as build errors

- Linked modules: total functions only (no `partial`; `termination_by` where recursion is not structural), no `IO`,
  no `Float`, no module-level `initialize`/`builtin_initialize` (the shaker refuses IO-initialized constants), imports
  only `Init`, `Std.Data.HashMap*`, `Std.Data.HashSet*` and `SyncCore` (enforced by `lean_build.py`), and no `sorry`
  (enforced too).
- `@[export]` functions take no `@&` parameters: v4.34.1 refuses them.
- Proofs live in `Proofs/`, so tactic imports never reach the linked closure; every build checks them
  (`SyncCoreProofsCheck` and `ModelProofsCheck` are inputs of the bindings): a theorem may use only `propext`,
  `Classical.choice`, `Quot.sound`, unless `Proofs/Trailing.txt` lists it (owner: liveness theorems may trail, safety
  theorems may not).
- Write `step` in proof-friendly style: small named functions, no tuple-destructuring `let`.
- Lean objects are touched by one thread at a time (they are not marked multi-threaded); handles release their Swift
  object on whichever thread drops them, so the objects behind handles are immutable.

## The runtime

`third-party/lean-runtime/VENDOR.md`: Lean v4.34.1's runtime, libuv 1.48.0, mimalloc 3.4.4, with four local changes
(no `system()`; a start-up without process set-up, the SIGSEGV/SIGBUS stack-overflow handler or the libuv loop thread;
no OpenSSL; SIGPIPE left alone). `-DLEAN_MULTI_THREAD` is required: without it start-up never returns from `uv_run`.
The runtime calls 29 functions Lean's standard library implements (`runtime_lean_exports.txt`); even start-up does
(`lean_stream_of_handle`).

## The shaker

Lean's module initializers would set every constant of `Init` (1.74 MB in the app). The package's C instead calls
`lean_sync_core_stdlib_init` (`Tools/Shaker.lean`): the standard-library constants that code reachable from the
package and from the runtime's 29 calls can read, over the compiled IR, set in their initializers' order. Which
constants an initializer sets is read from the module's own generated C (v4.34.1 does not persist what the emitter
decides by), joined with the IR by the emitter's naming. A constant left uninitialized is a SIGSEGV at first use.
What guards it:

- `lean_build.py stdlib-module` fails when an initializer assigns a constant whose `_init_` function it cannot make
  callable;
- `EagerAgreementTest`: all 688 initializer constants of the standard library name an IR declaration (the join);
- `ShakerPapFixtureTest`: a constant reached only through a partial application (`Tools/tests/PapFixture.lean`:
  `ByteArray.empty`, through `pap List.toByteArray._boxed`) is selected; a shaker ignoring `pap` fails it;
- `SyncCoreBudgetTest` and the `SyncCoreBudgetGate` build step: every standard-library variable the linker kept is one
  the shaker initializes (a mutant skipping `System.Platform.numBits` fails naming it). This holds whatever the IR
  walk misses, provided `Budget/probe.c` keeps every function of the generated header (it links with `-dead_strip`):
  it expands the header's `SYNC_CORE_FUNCTIONS` list (every wrapper, an X-macro the app never expands), and the check
  fails naming any function the probe does not keep. It also fails when it finds no kept variables or not all the
  shaker initializes (an `nm` format change).

Today it initializes two constants: `System.Platform.numBits` and the private `Nat.reprArray`.

## Budget

Design section 11: under 0.5 MB and 1 ms; the size budget is 640 KiB from M3 Task 5 (owner, 2026-10-29: the channel
machine through the bindings made the probe 532,736 bytes, and shaking had nothing left to remove), raised since under
the owner's standing "ignore the size budget" (672 KiB at M5, 704 KiB at M5c, 768 KiB at M6a, 832 KiB at M6b; 896 KiB at M7b, the owner: "Raise to 896 KiB (Recommended)"; 1024 KiB at unread counters plan 3, the counters machine making the probe 978,368 bytes; 1152 KiB at the one machine's
phase B, its one step making it 1,050,032 bytes (the owner's O5: the next 128 KiB step with at least 32 KiB of
headroom); 1280 KiB at its Task 8, the glue and the timers in the one step making it 1,205,008 bytes; 1408 KiB at
C4a's rebase onto layer 238, the proved history index and the carried channel tops making it 1,340,176 bytes:
`Budget/check_budget.py`). Measured at M0: in the app, the stripped (`strip -x`) release_sim_arm64
`TelegramCoreFramework` is 255,264 bytes larger than the same tree's without the core (16,802,448 against
16,547,184); on the host the probe adds 317 KB; start-up takes 0.12–0.29 ms.
`SyncCoreBudgetGate` (size and linker, no timing) is a header of `LeanSyncCoreC`, so every app build enforces it; it
builds the probe for the exec platform, which on a clean build regenerates and compiles the Lean C once more (about
4 minutes, then cached).

## Building and testing

- First build: Bazel downloads the Lean release (562 MB, `MODULE.bazel`, checksummed), then caches it; the standard
  library's modules the core imports (808 on 4.36.0) become C once per toolchain. Which ones is `@lean_stdlib_modules`
  (`build-system/lean/lean_stdlib.bzl`: `closure.py` over the toolchain's sources), made again when any source it read
  changes. Until 2026-12-10 it watched only `closure.py`, so an output base that made it before a toolchain bump kept
  the old list: after the 4.36.0 bump, "Generating C for Lean's Init.GrindInstances.ToInt failed … no such file". On a
  branch without the fix: `./build-input/bazel-9.2.0-darwin-arm64 fetch --force --repo=@lean_stdlib_modules`.
- Every change here runs `Make.py test --suite sync` (root `CLAUDE.md`, "Running tests"): the host tests
  `//third-party/lean-runtime/...` and `//submodules/TelegramCore/SyncCore/...` (`SyncCoreBindingsSmokeTests`,
  `SyncCoreHandleThreadTests`, `EagerAgreementTest`, `ShakerPapFixtureTest`, `SyncCoreBudgetTest`,
  `BindingsFixtureTests`, `ModelLeanTests`, `SyncCoreLeanTests`, `ModelProofsTest`, and the runtime's
  `LeanRuntimeInitTests` and `RuntimeLeanExportsTest`) and the iOS tests, `TelegramCoreTests` (`LeanSequenceSpanTests`,
  `LeanAccountCoreTests`, `SyncModelBindingsTests`, `ServerModelDifferentialTests`, `WorldRunTests`),
  `TelegramCoreTestsLeanSyncCore`, `TelegramCoreTestsOneMachine` and `TelegramCoreTestsSwiftIndex`; the build-rule tests beside it are `python3 -m unittest discover -s
  build-system/lean/tests`.
- Long runs: natively on the Mac, `Tools/run-world-native.sh FIRST LAST account small` (the same loop, shapes and
  pass condition as `WorldRunTests`; 20,000 seeds in about a minute, no simulator); `channels` runs `Shape.small`
  (a broadcast channel and a megagroup beside the account's chats), `one` the one step's first world over it
  (`syncRun`: 20,000 seeds in about 3 minutes; a second line counts the finer store's writes per row and the kept
  posts). Pass the shape and limits as separate words: zsh
  does not split an unquoted `$var`, and an unknown shape name silently runs `oneChat`. Through the simulator, as before:
  `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m1b/run-world.sh FIRST LAST OUT`
  (`WORLD_SHAPE=account`, `WORLD_LIMITS=small`, `WORLD_STEPS=<n>`) and M1a's `run-model-diff.sh`; the per-chunk
  summary lines are the result, as the last line's count can lose lines when output interleaves.
- `ModelProofsTest` and `SyncCoreLeanTests` are `build_test`s: they report "(cached)" even when the modules were just
  rebuilt (compare the check's `.stamp` time).
- Lean-side tests are `#guard`s in modules a `build_test` builds (`ModelLeanTests`): a `lean_library` that emits no C
  builds its `.olean`s by default, so building it elaborates them, and a false `#guard` fails that compile. The test
  itself reads no output, so it reports "(cached)" even when the modules were just rebuilt.
- Editing: `bazel run //submodules/TelegramCore/SyncCore:lake -- build <target>`, Lake on Bazel's pinned release
  (MODULE.bazel's `lean_toolchain`; `build-system/lean/lean_tool.sh` runs it here, in the source tree). No elan is
  needed; `lean-toolchain` names the same version for editors. Anything else that runs Lean must use that release: another
  version's `.olean`s are refused ("incompatible header").
- SwiftPM (Telegram-Mac): `bazel run //submodules/TelegramCore/SyncCore:generate_swiftpm` (about 2 minutes on a warm
  machine) writes `SwiftPMGenerated/`, `../Sources/State/Core/SwiftPMGenerated/` and Postbox's
  `Sources/SwiftPMGenerated/`, all gitignored. Run by hand, `generate-swiftpm.sh` needs `$LEAN_TOOLCHAIN` set to that
  release and refuses any other version. Xcode 27's SwiftPM builds macOS targets from 12.0; the sources also compile
  for `x86_64-apple-macos10.15`.
- The full M0 matrix: `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`.
