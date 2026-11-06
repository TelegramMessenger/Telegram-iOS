# Lean Sync Core M7: priorities (owner: approved, 2026-11-02, with decision 3 rejected: no foreground poll)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** spec section 12's "M7 Priorities: the owner's next goal, as a policy change measured with the truth server's
request counts and a launch/foreground timeline" (after the owner's ruling on decision 3: a timeline of launch and of an
`updatesTooLong` catch-up). The owner's words: "after starting the app/unbackgrounding we should
do getDifference + what else momentarily to update the chat list, and then continue to syncing other things". On the
core path every catch-up chain the existing triggers start (launch, `updatesTooLong`, a gap, a new session) holds
background work (and, in M7b, reference follow-ups) until the chain has committed and the first chat-list page is
current, or 10 s after the chain began, reports `chatListCurrent`, and, in M7b, stores before resolving. Nothing polls
because the app came to the foreground (the owner's ruling on decision 3). Under quiescence every want is still sent
(spec 7's no-starvation obligation). The old path stays byte-for-byte; the key stays off by default.

**Architecture:** M3-M6's. A `Priority` domain machine beside the others (`SyncCore/Priority/{Boundary,Step,Host}.lean`):
the phase, the first page's peers, which classes are held. The machines whose wants it holds (channels, history,
outbox, read state) gain a hold input; the account machine gains no input (no foreground poll). The machines still never
read each other's state: they meet through the host, as the channel-reset coordinator does today. A `PriorityWorld`
beside the M3 world carries the proofs; the truth server gains a timeline of launch and of an `updatesTooLong`
catch-up.

**Spec:** sections 3 (the Scheduler row), 4 (`lifecycle`, `status`), 5 (the foreground re-read), 6.3, 6.7, 7
(no-starvation), 12 "M7". M3's follow-up 5 (the barrier) and M1b's "priorities in `send` (M7)" are folded in.

## Standing constraints

- The old path stays byte-for-byte except what the owner approves below.
- Nothing gives up syncing or history loading on an error (logout aside); only a definite server answer ends a retry.
  A hold delays a want; it never drops one.
- The notification extension never resets and runs no fills; M7 changes nothing it runs (decision 10).
- Safety theorems may not trail; liveness only with the owner's sign-off. No `sorry`, no `native_decide`, standard
  axioms only (`Tools/AxiomCheck.lean`).
- Swift warnings are errors. Any change under `Sources/State/` updates `docs/state-sync.md` in the same commit.
  TelegramCore never imports UIKit or Display.
- A false logout is the worst outcome: M7 adds polls but no error handling. Every new poll goes through today's rows
  (`readPollInputs`, `getState` without an inner state, AUTH_KEY_DUPLICATED ending the cycle), and no gate in
  `submodules/MTProtoRustEngine/CLAUDE.md`'s list is touched or loosened.
- The owner flags only real losses ("prefer correctness"). Each commit is one task; push only when the owner asks.

## The owner's rulings (2026-11-02)

- Decision 3, the foreground poll, is **rejected**. The owner's words: "We shouldn't poll just because we moved to
  foreground. We should continue using the current general approach wehere we react to updates, and poll on
  updatesTooLong. Let's discuss this if unsure".
  - No getDifference on foreground, on either path.
  - The priority hold applies to every catch-up the existing triggers start: launch (`resetStateManagement`),
    `updatesTooLong`, a gap and a new session. Hold background work from the moment such a chain starts until
    `chatListCurrent` or the cap.
  - The core path's foreground may still re-read stored state into the projection (account state, and the channel
    states the notification extension moved, per S-2) as long as that sends no request. If that part turns out to need
    a request, drop it and say so.
  - Rewrite the plan's decision 3, Task text and the measurement so that nothing assumes a foreground poll. The
    timeline measures launch and an `updatesTooLong` catch-up instead.
- Decision 7: "10 s cap (Recommended)". Release at `chatListCurrent` or 10 s after the chain began, whichever is first.
- Decision 4: "Clear at chat list current (Recommended)". On the core path, `Account.networkState`'s Updating title
  moves to `chatListCurrent`; every other `isUpdating` consumer still waits for idle.
- Decisions 0, 1, 2, 5, 6 and 8–12: "Approve as recommended (Recommended)".
  - Fix nothing on the old path now; M7 is core-path only.
  - Split M7a and M7b. Do M7a only. M7b gets an addendum for the owner later; don't start it.
  - A Lean Priority machine with hold and release per class, and a hold input in the domain machines.
  - The first page is the top 20 root entries from the store.
  - Only background work is held.
  - No new concurrency limits.
  - A PriorityWorld with nothing trailing.
  - The notification extension unchanged.
  - The barrier waits for the account only.

### The owner's rulings on M7a's findings (2026-11-02)

- The first page misses channels the chain names: "The server API will include message_id and timestamp for these
  channels. For now we should play it safe." Every channel the current catch-up names too long counts as on the first
  page until its reset commits (its reset not held; `chatListCurrent` and the title wait for it); only resets owed from
  earlier launches stay background. **A stopgap**: once the server sends these channels' top message id and date, the
  store ranks them itself (decision 5 as written).
- Revalidation of an open chat: "Open chat is visible (Recommended)".
- Fresh login: "We should display the chat list top as quick as possible. This is the absolute priority."
- A never-launched core: "Agree with your guard." A negative outbox log index: "Add a guard."
- The two review fixes: "ok" to tests that fail without them.
- The held-step form of the hold input (decision 2): "Accept (Recommended)".
- Channel resets after the first slice: "Start after first slice (Recommended)". **Supersedes M3's ruling** (M3 Task 2
  and Task 6: the channels a difference names reach the channel machine at the chain's end). On the core path a
  difference slice's commit now asks the resets of the channels it named at once, beside the chain's next slice, as the
  old path does; the chain's end is taken while one of them still resets, so `catchingUp` still ends only once every
  reset the chain started has committed. The Lean world asks at the commit (`World.askAfterCommit`), the chain's end
  reads the channel machine's context (`Channels.State.contextPending`, the host's `syncCoreChannelContextPending`);
  every safety and liveness theorem holds again, nothing trails. With M7a's hold: the named channels count as the first
  page (their resets are not held), and resets owed from earlier launches stay background, as before.
- Seed 63 (a chat below the reset's 50-dialog page unlisted): "Find and fix (Recommended)"; the reset's page stays 50.

### Replacing item 1's stopgap once the server's `updateChannelTooLong` carries the top (not implemented yet)

The owner: the server now supports `updateChannelTooLong flags:# channel_id:long pts:flags.0?int
last_msg_id:flags.1?int last_msg_date:flags.1?int = Update;`. It reaches TelegramApi with a merge of master, which is
not ready, so TelegramApi and the scheme stay untouched and the stopgap stays. Once the merge lands:

- **Ranking a named channel.** The account machine's difference already hands the host each named channel
  (`askChannelResets`). The host keeps, per named channel, the update's `last_msg_id` and `last_msg_date` when flag 1 is
  set (in memory, for the catch-up; nothing is written to Postbox: the message itself is not stored until the reset,
  and a chat-list index made from a message the store does not hold would be a ghost). The first page the priority
  machine gets is the top 20 of the store's root entries merged with the named channels ranked by
  `(last_msg_date, last_msg_id)` against the entries' `ChatListIndex` (a named channel that is also stored is placed by
  the later of the two; pinned chats keep their place above). A named channel inside that top 20 is on the page: its
  reset is not held and `chatListCurrent` waits for it. One outside it is background, as an owed reset is.
- **The first page and `chatListCurrent`.** The page is then the server's own top 20 at the chain's end, so the title
  clears when exactly the chats the user sees are current, and resets of named channels off the page go after
  `chatListCurrent` (decision 6's intent). The page is read again after each reset commits only as today (after
  chat-list pages, the account reset and the chain's end); a reset's commit stores the top, so the store ranks the
  channel itself from then on.
- **A server that omits the flags** (flag 1 unset: an older server, or pts only): the channel counts as on the first page,
  as the stopgap does now. The stopgap is the fallback, not removed.
- **Proofs and the world.** The machine takes the page as the host reads it, so nothing in Lean changes; the world's
  runs (`PWorld.drawnPage`) rank a named channel by the server's top instead of always adding it.

### The timeline's metric (2026-11-02)

**The timeline's metric: round-trip depth** (the owner, 2026-11-02: "Note that we should not count seconds, but
roundtrips. Sequential dependencies add, parallel dependencies max()."). While a catch-up is measured the truth server
answers in rounds (`ScriptedServer.roundTrips`): it holds every answer and releases all the held ones together once the
app has sent nothing for 100 ms since the last request or release (`TruthTimelineTests.roundQuiet`, longer than any
step's processing between an answer and the request it leads to) and the store's queued transactions have run (a no-op
transaction first; the round goes only if nothing arrived meanwhile, so a long commit is never taken for a round trip).
A request is answered in the round after the last one released before it arrived: its depth is that round's number.
So a request sent after an answer is one deeper than the answer's request (sequential dependencies add), and requests
in flight together share a round (parallel dependencies take the max). The attribution is deterministic by
construction: a send that follows several answers, or a local commit, or a timer, is one deeper than the latest round
released before it, and since a round is released only when the app is quiet and its store settled, every request the
answers of round k cause lands in round k+1 whatever the machine's load. A milestone's depth is the number of rounds
released when it is first seen (the store is sampled every 0.5 ms, and nothing is released while the app works).
Milestones: the chain committed, the server's first page stored (a fresh login's: the top 20's newest messages; the
others' with their channels' pts), the app's `chatListCurrent` (or `idle` on the old path), `idle`, the first background
request. Wall time stays as a secondary column (`rtN(seconds/requests)`).

## Today (the survey, 2026-11-02)

Three read-only surveys plus my own reading. The load-bearing claims were checked against the code (✓). Paths are under
`submodules/TelegramCore/` unless they say otherwise.

**1. Scheduling across the core's machines.** No shared scheduler exists, no priority class and no `priority` on any
`send`:
- `Sync.lean` only routes each input to its machine and tags the effects; "no machine reads another's state" ✓
  (`SyncCore/Sync.lean:9-15`, `:59-80`).
- The app does not even run `Sync.step`: the host holds seven separate machines (`syncCoreInitial`,
  `syncCoreChannelInitial`, … `syncCoreOutboxInitial`) ✓ (`Sources/State/Core/SyncCoreHost.swift:165-185`), the M3
  ruling "two machines on one inbox".
- The host's `enqueue` drains one FIFO inbox, steps the machine and performs each effect at once, in order. The
  executors start the network signal at once. There is no limiter or queue across domains (`SyncCoreHost.swift:1014-1086`).
- Limits are per machine:

| Machine | Concurrency | Order inside |
|---|---|---|
| Account | the head of its queue, one operation ✓ (`Account/Step.lean`) | queue order (today's operation queue) |
| Channels | one request or commit per channel; channels never wait for each other or the account; **no cap across channels** ✓ (`Channels/Step.lean:4-10`) | per channel |
| Chat list | one page at a time ✓ (`ChatList/Step.lean:76-81`) | highest wanted hole first |
| History | one fill per key, the preloader at most 3 ✓ (`History/Step.lean:59`, `:83-84`) | sources ranked opener, view, sparse, thread, preload, validation ✓ (`History/Boundary.lean:59-77`) |
| Topic lists | 3 ✓ (`TopicList/Step.lean:17`) | most recently wanted first |
| Read state | 3 ✓ (`ReadState/Step.lean:30`) | most recently changed first |
| Outbox | 3, one per slot; background tags only when nothing else is queued or running ✓ (`Outbox/Step.lean:22`, `:107-112`) | oldest want first |

So the only priority today is inside history (source rank) and the outbox (background tags). Across domains everything
runs at once, which is spec 6.7's "first policy reproduces today".

**2. Launch and foreground.**
- **Launch, both paths.** `SharedAccountContext` calls `account.resetStateManagement()`
  (`submodules/TelegramUI/Sources/SharedAccountContext.swift:777`). That calls `stateManager.reset()`, restarts the
  contacts, starts `manageStickerPacks` and the preloader ✓ (`Sources/Account/Account.swift:1697-1704`).
  - Old path: `reset()` queues `.fetchDifference` and starts it ✓ (`Sources/State/AccountStateManager.swift:456-461`).
  - Core path: `core.launch` feeds `.launched` ✓ (`SyncCoreHost.swift:191-206`). `onLaunched` replaces the queue with
    a poll ✓ (`Account/Step.lean:306`). The poll reads the store, then sends getDifference, or getState without an
    inner state. On the first launch the host also reads the channels the store still owes a reset and hands them to
    the channel machine at once, before the chain ✓ (`SyncCoreHost.swift:203-205`).
  - `isUpdating` starts true; the machine starts `catchingUp` ✓ (`Account/Step.lean:89-91`).
- **Nothing polls on foreground, on either path** ✓.
  - Old path: `applicationInForeground` is read nowhere in `Sources/State/` but by the core host
    (`AccountStateManager.swift:457`). `AppDelegate.handleWillEnterForeground` only sets promises
    (`submodules/TelegramUI/Sources/AppDelegate.swift:2112-2127` ✓). `SharedWakeupManager` makes the primary account
    service-task master and sets `applicationInForeground` for every account
    (`submodules/TelegramUI/Sources/SharedWakeupManager.swift:1144-1151` ✓), which resumes the connection.
  - A getDifference after a return from background happens only on a new session (`networkSessionDidReset`, a `.reset`
    group), `updatesTooLong` or a gap (`Sources/State/UpdateMessageService.swift:22-24`, `:72-73`), as spec 6.7 says.
  - Core path: false → true feeds the account machine's `storeChanged` and nothing else ✓
    (`SyncCoreHost.swift:303-313`, `Sources/State/Core/SyncCoreExecutors.swift:497-506`). The machine only replaces its
    projection: `.storeChanged stored => Stepped.none { s with stored }` ✓ (`Account/Step.lean:490`). The world's
    `foreground` move is the same ✓ (`Model/World.lean:330-331`).
  - No `lifecycle` input exists in the boundary or the bindings ✓ (`Account/Boundary.lean:75-101`).
- **What starts beside the first poll, unordered against it.**
  - Becoming service-task master starts `managedServiceViews` ✓ (`Account.swift:1487-1505`;
    `Sources/State/ManagedServiceViews.swift:8-15`): history holes, chat-list holes, topic-list holes, thread-info
    retries. Resigning master disposes them, so every background → foreground cycle restarts them.
  - Account.init starts, ungated: the cloud deletions, view and peer stories, chat input state and secret-chat loops
    (`Account.swift:1509-1532`), and `help.getConfig` hourly (`:1646`).
- **What waits for the first `isUpdating == false`.**
  - `AccountTaskManager` starts about 70 tasks at once on the first false, and only the first
    (`isUpdating |> filter { !$0 } |> take(1)`) ✓ (`Sources/State/AccountTaskManager.swift:51-59`, `:62-160`):
    - read states and thread reads;
    - most operation-log loops;
    - the hourly and longer syncs (reactions, emoji, stickers, app configuration, …);
    - and others.

    Later polls never re-gate these tasks. On the core path that includes the read-state feed.
  - The preloader fills only while `networkState == .online`, that is, connected and not updating ✓
    (`Sources/State/ChatHistoryPreloadManager.swift:314-337`). On the core path the same flag decides whether it shows
    its three holes to the core at all ✓ (`:507-519`). So preload is already held behind `isUpdating` on both paths.
    On the core path it is held by un-wanting, which cancels a running preload fill (H-b).
  - `ContactSyncManager` and the installed-sticker operations also wait for it. `Account.networkState` shows
    `.updating` while it is true; that drives the "Updating…" title ✓ (`Account.swift:1425-1450`).
- **The first chat-list page.**
  - Chat-list holes exist only where a view or folders want them, so a warm launch has no hole at the top. The first
    page comes from the store, and the getDifference chain makes it current.
  - After a fresh login or an account reset, the top is a hole, or the reset's own page fills it in the reset's
    transaction.
  - Fills are not ordered against the chain on either path (`Sources/State/ManagedChatListHoles.swift:39-92`).
- **Channel resets.**
  - Old path: one `getPeerDialogs` per channel, at once, uncapped (`ChannelResetCoordinator`). The cycle's end waits
    for every one, so `isUpdating` stays true until the slowest reset ✓ (`AccountStateManager.swift:611-619`).
  - Core path: the same through the channel machine. A taken chain stays `catchingUp` until `resetsSettled`
    (`docs/state-sync.md`, "The core path"). `SyncStatus` is `catchingUp | idle` ✓ (`SyncCore/Types.lean:50-53`).
    `idle` is today's `isUpdating = false` and fires `significantStateUpdateCompleted` (`SyncCoreExecutors.swift:486-494`).
- **Revalidation** (history's `validation` source) is driven only by open views.

**3. "Stores before resolving".** A pushed batch and every difference slice resolve their references *before* the
commit, one stage after another, while the account head stays `Running.commit`.
- The stages are in `finalStateWithChannelRecovery` ✓ (`Sources/State/Sync/SyncChannelRecovery.swift:140-150`):
  1. thread infos (`getForumTopicsByID` / `getSavedDialogsByID`);
  2. reply and other referenced messages (`getMessages` / `channels.getMessages`), then unknown custom emoji
     (`getCustomEmojiDocuments`), then thread infos again ✓ (`Sync/SyncResolve.swift:775-786`, C10);
  3. stories (`getStoriesByID`);
  4. chat infos (`getPeerDialogs`), whose failure discards the batch.
- So the next slice's getDifference, queued batches and the chain's end (and with it `idle`) wait for each slice's
  resolves.
- Channel commits resolve first too (`Sources/State/Core/SyncCoreChannelExecutors.swift:350-383`). So does a chat-list
  page: `withResolvedAssociatedMessages` runs before `writeFetchedChatListPage` ✓
  (`Sources/State/Core/SyncCoreChatListExecutors.swift:148-170`).
- The one store-first path is history fills (51c8a7e596): the fill stores and closes the hole, registers its missing
  references in `pendingReferences`, and fetches them in a follow-up. The exception is a forum message whose topic is
  unknown ✓ (`Sources/State/Holes.swift:855-897`, `ForumFillStoreFirst.swift`).
- On the core path, a batch's channel polls and a difference's channel resets have already moved out of the commit to
  the channel machine.

**4. The truth server measures order, not time** ✓ (`Tests/StateSync/ScriptedServer.swift:25-41`: an index, a name, a
payload, no time).
- It has the main session's request log (`requestNames`) and a separate worker log. The step log marks
  `<step> @<request count>`. The report prints one line per main-session request, and only for failing seeds or with
  `TRUTH_REPORT_ALL`.
- It has no timestamps, no virtual clock (wall-clock waits, real core timers, gap wait 0.05 s) and no latency model
  (jitter 0-50 ms, off in the gate).
- It has no foreground or background step: `makeStateManager` is called with `applicationInForeground: nil`. "Offline"
  is a kill.
- It has no marker for "chain committed" or "chat list current", and no check partway through a session other than
  the read marks.
- `launch()` forces the order: `reset()`, a full settle, then one chat-list fill ✓
  (`Tests/StateSync/TruthServer/TruthSession.swift:2117-2149`).
- Preload, view tracking, revalidation outside `converge` and the hourly syncs are not modelled.
- `SyncCoreRecorder` keeps the core's inputs and effects in a ring buffer, without time
  (`Sources/State/Core/SyncCoreRecorder.swift:21-23`).

**5. The notification extension.**
- Old path: `standalonePollDifference` never calls `reset()`. It sends getDifference with `date: Int32.max`, resets
  channels inline, and only logs `differenceTooLong` (`AccountStateManager.swift:759-839`).
- Core path: its own core under `.notificationExtension` (`docs/state-sync.md`, "The notification extension").
- On both paths it never resets, fills nothing, and has no foreground and no `AccountTaskManager`.
- It writes the account state, channel states and owed resets that the app's projection must catch up with on the
  foreground.

### Defects found (none loses data; each costs time or requests)

- **S-1 (both paths, the goal):** a return to the foreground polls nothing (above). The chat list stays as the
  extension and the pushes left it until the next push, gap or new session.
- **S-2 (core path):** the foreground re-reads only the account state ✓. Spec 5 says the host re-reads the projection,
  but channel states the extension moved (its channel polls, its owed resets) reach the channel machine only through a
  rejected guard and a poll.
- **S-3 (both paths):** each difference slice's commit waits on up to four sequential resolve stages. So does each
  chat-list page's. The chain's end, and the chat list's currency, wait for reply targets, emoji and stories that
  nothing on screen needs first.
- **S-4 (both paths, C10):** the thread-info stage runs twice per final state, and the second checks the store, which
  the first has not written, so it can ask for the same topics again ✓ (`SyncChannelRecovery.swift:140`,
  `SyncResolve.swift:780-783`).
- **S-5 (both paths):** channel resets at a chain's end are unordered and uncapped. The first page's channels compete
  with every other channel's, and resets owed from an earlier launch start before the chain (core path). `idle` waits
  for the slowest.
- **S-6 (both paths):** `AccountTaskManager` gates once per process. About 70 tasks start together at the first `idle`,
  and later foregrounds never gate them. `Impl.isUpdating` starts false, so `isPremiumUpdated` can start top reactions
  before the gate (`AccountTaskManager.swift:27`, `:42-48`).
- **S-7 (outside sync, recorded):** each `updateConfigRequested` adds another hourly `getConfig` loop without disposing
  the last ✓ (`Account.swift:1642-1646`, `:1668-1670`).
- **S-8 (both paths, inferred, not verified):** the process's first connection likely gets `new_session_created`, a
  `.reset` group queued behind the first poll. That is a second getDifference right after launch, and `isUpdating`
  flickers true → false → true → false. Task 0 measures it on the simulator.
- Known and kept: Q9, and AUTH_KEY_DUPLICATED leaving the old path's `isUpdating` true for ever
  (`ChannelResetCoordinator.swift:18-26`).

### What the spec assumed that the code contradicts

1. **"The priority work is a change of policy inside `step`, not a new mechanism"** (spec 1, 6.7). There is no
   mechanism to change: there is no `Scheduler`, no `Priority` on `send`, no `Core` record with a scheduler field, and
   the app does not run `Sync.step`. M7 has to add one (decision 2).
2. **`launched (stored : StoredSync)`.** The real `launched` carries nothing ✓ (`Account/Boundary.lean:77`). The core
   learns the account state from the poll's own read, and the channel states lazily.
3. **`lifecycle`** (foreground, background, online, offline, loggedOut, budget) does not exist. The extension's budget
   is the host's timeout, not an input.
4. **`chatListCurrent` "between" `catchingUp` and `idle`, with `isUpdating = status == catchingUp`.** These cannot
   both hold. `catchingUp` ends where `isUpdating` goes false today, which is after every reset, while
   `chatListCurrent` comes after only the first page's resets. With three values, `isUpdating` must be
   `status ≠ idle` to keep today's consumers (decision 4).
5. **The `refs` class ("reference follow-ups")** has nothing to hold today outside history fills. References of
   batches, differences, channel commits and chat-list pages resolve inside the commit. Holding them needs store-first
   first (M7b).
6. **"Combined through the scheduler's no-starvation lemma"** (spec 7). There is no combined world: each domain's world
   sits beside M3's (`Model/{ChatList,History,TopicList,ReadState,Outbox}World.lean`) and proves its liveness alone.
   M7 proves no-starvation per held domain under the Priority machine's release (decision 9), not over one composed
   measure.
7. **Preload as held `background` work** is already held behind `isUpdating` on both paths, outside the core.

## Decisions for the owner

0. **No both-path fixes in this phase.** No defect above loses data; S-2 to S-6 are addressed on the core path (S-1
   kept: decision 3) by decisions 2-12, and S-7 and S-8 are recorded (S-8 measured in Task 0). *Recommendation: none on the old path.*
   Trade-off: users on the old path keep today's launch and foreground behaviour until the key turns on.
1. **Two parts.** **M7a, priorities** (decisions 2-11): the hold of every catch-up chain, the `Priority` machine,
   `chatListCurrent`, the hold of today's background wants, the timeline. **M7b, store before resolving** (decision 12), after M7a, with
   its own addendum. *Recommendation: split.* M7a delivers the owner's goal with small Swift changes. M7b changes what
   every commit writes, and needs a references machine and a skeleton registry for pushes and differences.
2. **The mechanism: a `Priority` machine plus hold inputs.** A Lean machine beside the others:
   - its state: the phase, the first page's peers, the first page's channels still unsettled, and the cap's timer;
   - its effects: `hold`/`release` per class, which the host routes to the channel, history, outbox and read-state
     machines (each machine's start rule skips held wants and keeps them), and `status`.

   *Recommendation: this.* Alternative: spec 6.7's full scheduler, where every machine emits wants and one scheduler
   sends. That would rewrite six machines and their liveness proofs for no behavioural gain in M7.
3. **No foreground poll (owner: the foreground poll rejected, 2026-11-02).** Sync keeps reacting to updates and polls on
   the existing triggers only: launch (`resetStateManagement`), `updatesTooLong`, a gap and a new session. Each chain
   one of them starts is a catch-up: the `Priority` machine holds background work from the chain's start until
   `chatListCurrent` or the cap (decision 7). The account machine gets no lifecycle input. On the core path the
   foreground may re-read stored state into the projection (the account state, as today, and the channel states the
   extension moved, S-2) only where that sends no request; a re-read that would need one is dropped and reported. S-1
   stays as it is (recorded, not fixed).
4. **Status.** `SyncStatus` becomes `catchingUp | chatListCurrent | idle`:
   - `catchingUp`: the chain runs, or the first page is not current;
   - `chatListCurrent`: the chain has committed and the first page is current, while other channel resets may still
     run;
   - `idle`: today's point, with every reset committed.

   `isUpdating` stays `status ≠ idle`, so `AccountTaskManager`, `ContactSyncManager`, the sticker operations and
   `significantStateUpdateCompleted` behave as today. Events are still delivered at `idle` (invariants 6, 8, 23).
   *Recommendation: keep every consumer on `isUpdating` except `Account.networkState` on the core path.* Its "Updating…"
   title ends at `chatListCurrent`, which is what the user is waiting for. Trade-off: the title can say "online" while
   resets of chats off the first page still run, which they do unseen today too.
5. **The first page.** The root list's (folder 0) top 20 entries by index, pinned chats included:
   - read from the store at launch and at every chain's start, and after every chat-list commit and account reset;
   - held in the `Priority` machine's projection (spec 6.7).

   "Current" means:
   - the chain has committed;
   - no chat-list hole lies above the 20th entry (after a fresh login or a reset, the top page is committed);
   - every first-page channel has no reset owed or running and no poll wanted or running;
   - a first-page channel whose page pts are above its stored pts has been polled.

   *Recommendation: 20 from the store.* Alternative: the rows the chat-list view actually shows. That is more exact, but
   it ties TelegramCore to the UI's layout and needs a new feed from TelegramUI.
6. **The classes** (spec 6.7) for the wants that exist today:
   - `catchUp`: the account chain and the account reset; resets and polls of first-page channels, including owed
     resets from an earlier launch.
   - `visible`: chat-list holes; history fills of `opener`, `view`, `sparse` and `thread`; view polls; topic lists;
     their confirmations.
   - `outbox`: every non-background outbox tag; read-state pushes.
   - `refs`: none until M7b.
   - `background`: history `preload` and `validation`; resets of channels off the first page (named by the chain or
     owed); background outbox tags (pulls, the app log); read-state validations.

   Only `background` (and `refs` from M7b) is held. A held want is kept, never dropped. A request already running runs
   on. On the core path the preloader feeds its holes whatever `networkState` says, and the hold replaces its
   `isUpdating` half (no more un-wanting a running preload fill). The connection half stays.
   *Recommendation: this table.* Trade-offs:
   - revalidation of an open channel's stale messages waits for `chatListCurrent` (spec's choice; measured);
   - user actions in the outbox are never held.
7. **The cap.** Held classes are released at `chatListCurrent` or 10 s after the chain began, whichever comes first, and
   the cap is logged. *Recommendation: cap at 10 s.* No-starvation then holds without any network assumption, and a
   getDifference retrying for minutes cannot stall preload, revalidation and the other resets. Alternative: no cap
   (spec's pure rule); liveness then rests on spec 7's quiescence assumption, which it already does for the chain.
8. **No new concurrency limits.** At release, the background channel resets go out together, as today. M7 changes the
   order, not the concurrency. *Recommendation: no limit now; Task 8 measures the burst.* Alternative: at most 3
   background resets at once, which delays `idle` (and the `AccountTaskManager` gate) on accounts with many channels.
9. **The proofs' shape.**
   - A `PriorityWorld` beside the M3 world (the M3 world with its chains as the hold's triggers, a first page, and
     channels named by the chain).
   - Safety:
     - every held machine's step under a hold emits a subset of its unheld step's sends, so its invariants stay;
     - a hold never removes a want;
     - `chatListCurrent` is reported only when its definition holds;
     - `extension_never_resets` and the extension's steps leave the `Priority` part unchanged.
   - Liveness:
     - from any reachable world under quiescence, the `Priority` machine releases every class within a bound (the
       chain's M3 measure, the first page's channels' measure, the cap);
     - each held domain's existing `*_synced_reachable` then applies to the released machine, so every want is sent.

   *Recommendation: this; nothing trails.* Alternative: one composed world over all domains, which spec 7 imagined;
   it is more than M7 needs.
10. **The extension is unchanged.** It runs no `Priority` machine (or an inert one under `.notificationExtension`), gets
    no lifecycle input, and keeps its own poll, channel resets and budget. *Recommendation: as written.*
11. **The barrier** (M3 follow-up 5). `pollStateUpdateCompletion` waits for the account only; a pushed channel post can
    still be committing when it passes. *Recommendation: keep it.* Nothing is lost, and waiting for channels would
    lengthen every push-driven background wake. Alternative: the barrier also waits for channels named by pushes in its
    window.
12. **M7b's direction (details in its addendum).** On the core path, batches, difference slices, channel commits and
    chat-list pages store first and register their missing references in `pendingReferences`, as history fills do.
    - Two kinds still resolve first: chat infos needed for a chat to be listed (`resolveMissingPeerChatInfos`), and
      messages of an unknown forum topic (`forumFillStoresFirst`).
    - The follow-ups become a Lean `Refs` machine:
      - wants per (peer, kind), at most 3 at once;
      - transient errors back off with the account's curve, and a definite answer ends the want, logged;
      - follow-ups store through the recent-deletion and recent-edit filters and `FetchedAnswerAge`;
      - held as the `refs` class.
    - C10 goes with it.

    *Recommendation: approve the direction.* Trade-off: a reply header, custom emoji or story preview shows as a
    skeleton for one round trip. Today it is never shown late, but the whole chain waits for it.

## Tasks

### Before Task 1

- [ ] Merge master into the branch (no checkout, reset or stash) and run the short gates; record in `ledger.md`.
- [ ] **Task 0, the baseline timeline** (no behaviour change; it lands first so every later number has a "before"):
  - `ScriptedRequest` gains a monotonic time, sent and answered, on both logs.
  - The session gains a fixed deterministic latency per answer (`deliveryDelay`, default 20 ms, seeded, recorded).
  - A truth `launchTimeline` mode:
    - launch starts the preloader, view tracking and owed resets beside `reset()`, instead of settle-then-fill;
    - a second catch-up: the server answers mid-session with `updatesTooLong`, and the same milestones are stamped
      from that chain's start;
    - milestones are stamped with time and request index: chain committed (`isUpdating` false, or the core's commit),
      first page current (the store's root top 20 equal to the world's ranking, and their channels' pts equal to the
      server's), and `idle`;
    - a per-seed line gives the milestones, the requests by class before each, and the count of background-class
      requests before "first page current";
    - an aggregator prints medians and p95 for each path.
  - Run 1-100 small and 1-30 large on both paths, and record the numbers (launch and the `updatesTooLong` catch-up). A
    simulator log of one cold launch on F2DEBEEA settles S-8 (the owner's simulator check).
  - **Commit** `Lean sync core M7: the launch timeline (baseline)`.

### Part A: the `Priority` machine and its theorems

**Task 1: the machine.**
- [ ] Write the failing `#guard`s, one per row:
  - a chain started (launch, `updatesTooLong`, a gap, a new session) → hold `background`, `catchingUp`;
  - the chain committed, with first-page channels pending → still held;
  - the last first-page channel settled → `chatListCurrent`, release;
  - the cap's timer → release, logged;
  - remaining resets settled → `idle`;
  - a chain started while held → still one hold, the cap timer kept (10 s from the first chain's start);
  - a chain started while released or `idle` → hold again;
  - the extension's policy → inert.
- [ ] Add `status` with three values. The account machine gains no input (no foreground poll).
- [ ] Add the hold inputs to channels (resets off the first page), history (`preload`, `validation`), the outbox
  (background tags) and read state (validations). Each start rule skips held wants and keeps them; running work is
  untouched.
- [ ] Implement `SyncCore/Priority/{Boundary,Step,Host}.lean` and wire it into `Sync.lean`. The other machines' rows
  stay unchanged when nothing is held.
- [ ] **Commit** `SyncCore: the priority machine (M7 Task 1)`.

**Task 2: the world.**
- [ ] Build `Model/PriorityWorld.lean`: the M3 world (its `foreground` move unchanged: no poll), its chains as the
  triggers of the hold, a first page drawn from the server's ranking, channels named by the chain split into first page
  and the rest, holds on the composed domains, and the cap's timer.
- [ ] Add world runs native with agreement after every step, the phase checked against its definition, and synced
  after quiescence.
- [ ] **Commit** `SyncCore: the priority world (M7 Task 2)`.

**Task 3: safety** (never trails).
- [ ] Prove:
  - `held_sends_subset` (each held machine);
  - `hold_keeps_wants`;
  - each domain's existing invariant (`hmInv`, `rsInv`, `obInv`, `ChInv`) preserved under holds;
  - `chatListCurrent_sound`;
  - the hold keeps `pts_monotone`, `agrees_always` and `deletes_only_known` (a held world's moves are the M3
    world's);
  - `extension_never_resets` unchanged, and `ext_leaves_priority`.
- [ ] Check the axioms.
- [ ] **Commit** `SyncCore: the priority machine's safety (M7 Task 3)`.

**Task 4: liveness** (trails only with the owner's sign-off).
- [ ] Prove `priority_released_reachable`: under quiescence the machine releases within a bound, built from M3's
  `World.bound` and the first-page channels' `chMeasure`, or the cap.
- [ ] Prove `held_not_starved`: after release, each held domain's `*_synced_reachable` applies, so every want is sent.
- [ ] Prove `synced_reachable` extended across the hold (a chain's hold and its release).
- [ ] Keep `Proofs/Trailing.txt` empty.
- [ ] **Commit** `SyncCore: the priority machine's liveness (M7 Task 4)`.

### Part B: the host and the measurement

**Task 5: bindings.**
- [ ] Add to `Bindings/Spec.lean`: the priority machine's inputs and effects, the hold inputs, and the three-valued
  status.
- [ ] Measure the core's size: 783 of 832 KiB (M6b), so tell the owner if it would cross.
- [ ] **Commit** `Lean sync core M7: the priorities cross the boundary`.

**Task 6: the host.**
- [ ] Feed the priority machine a chain's start (every poll the account machine starts: launch, `updatesTooLong`, a
  gap, a new session), its commit and `idle`.
- [ ] On foreground keep today's account re-read; re-read the stored channel states only if that sends no request
  (S-2), else drop it and say so.
- [ ] Read the first page (root top 20) at launch, at each chain's start, after chat-list commits and after the account
  reset.
- [ ] Route `hold`/`release` to the four machines.
- [ ] Classify owed resets from earlier launches as first page or background.
- [ ] Put the cap's timer through `startTimer`.
- [ ] Map the status: `isUpdating = status ≠ idle`; `networkState` follows `chatListCurrent` on the core path
  (decision 4).
- [ ] Update `docs/state-sync.md` ("The core path": the phase, the holds, the foreground unchanged) in the same commit.
- [ ] **Commit** `Lean sync core M7: the host's priorities`.

**Task 7: the consumers.**
- [ ] Make the preloader on the core path always feed its holes; the hold replaces its `isUpdating` half, and the
  connection half stays.
- [ ] Update `Account.networkState` on the core path. `AccountTaskManager`, `ContactSyncManager` and the sticker
  operations stay unchanged.
- [ ] Add host tests (`LeanSyncCoreHostTests`):
  - a foreground sends no request;
  - an `updatesTooLong` mid-session holds background work again until `chatListCurrent`;
  - a preload hole fed during the chain is not sent before `chatListCurrent`;
  - an off-page reset waits, and a first-page reset does not;
  - the cap releases;
  - `isUpdating.values` for launch and for an `updatesTooLong` catch-up.
- [ ] **Commit** `Lean sync core M7: priorities on the core path`.

**Task 8: the truth server.**
- [ ] Add `updatesTooLong` catch-ups to random sessions on both paths and to the flips.
- [ ] In `launchTimeline`, assert on the core path: no background-class request between a chain's start (launch or
  `updatesTooLong`) and "first page current" unless the cap fired, and the first page equal to the world's at that
  milestone.
- [ ] Report the numbers against Task 0's: medians and p95 per path; requests before the milestone; the release burst
  (decision 8).
- [ ] Add the catch-up moves to the model diff where the model has them.
- [ ] **Commit** `Lean sync core M7: priorities in truth sessions`.

**Task 9: the rulings.**
- [ ] Write one RED→GREEN test per approved change on the core path:
  - no foreground poll (S-1 kept, the owner's ruling): a foreground sends nothing;
  - S-2, the foreground re-read, only if it sends no request;
  - S-5, first-page resets before the others;
  - the preload hold;
  - the status's third value and `networkState`.
- [ ] Old-path pins stay green unchanged (`isUpdating.values` and `requestNames` order).
- [ ] **Commit** `Lean sync core M7: the rulings`.

**Task 10: gate, simulator, review, report.**
- [ ] Run `build-input/m5-gate-full.sh final`: the Lean targets and axioms, the model diff, both truth paths small
  1-300 and large 1-100 with the extension, both suites, PostboxTests if Postbox changed, the debug build, and flips
  1-200 on both paths with the catch-up steps.
- [ ] Run the timeline (launch and `updatesTooLong`) 1-100 / 1-30 on both paths.
- [ ] Run `SyncCoreBudgetTest`, with `release_sim_arm64` for the size.
- [ ] On the simulator (F2DEBEEA, the owner's check): a cold launch, a background of a minute with messages sent from
  another client, and a foreground. Record that the foreground sends no getDifference, the chat list current before
  preload in the log, and the title. Turn the override off and check it.
- [ ] Get a final review from a fresh reviewer, given the Review focus verbatim.
- [ ] Write `report-m7a.md` and the ledger.
- [ ] **Commit** `Lean sync core M7a: report`.

### M7b (after its addendum)

- [x] **Addendum** (approved by the owner, 2026-11-03: see "M7b addendum" below and its rulings):
  - which commits store first, and the exceptions;
  - the `Refs` machine's keys, limits and filters;
  - the skeleton registry for pushes and differences;
  - its world (references as server facts that a follow-up fetches) and theorems:
    - a follow-up never resurrects a deleted message or lowers an edit;
    - every registered reference is fetched or definitely refused under quiescence.
- [ ] Then the same shape: machine, world, safety, liveness, bindings, host, truth (the timeline shows the chain's end
  moving earlier), rulings, gate, report.

## Gates

- Every task: the Lean targets (`SyncCoreLeanTests`, `ModelLeanTests`, `SyncCoreProofsCheck`, `ModelProofsTest`), the
  axiom check, and the core target's affected classes.
- Parts end at Tasks 4 and 10. Intermediate runs: `build-input/m5-gate-full.sh intermediate`.
- Final: `build-input/m5-gate-full.sh final` green on both paths, plus the timeline runs and the core path's ordering
  assertion green, plus the debug build, `release_sim_arm64` for the size and the simulator check. Truth runs are
  serial (the 4,000-process limit; the gate script enforces it).
- `TelegramCoreTests` and `TelegramCoreTestsLeanSyncCore` in full; old-path tests unchanged.

## Risks

- **Starvation:** decision 7's cap and Task 4. A hold never drops a want, and running work is never cancelled by a
  hold.
- **Time-to-visible regressions:** `visible` is never held, and view fills, chat-list holes, view polls and the opener
  run as today. A catch-up's `catchingUp` shows "Updating…" until `chatListCurrent` (decision 4). Revalidation of an open channel waits up to `chatListCurrent` or the cap. Task 8 measures all
  of it against Task 0.
- **M5's visible fills:** history's source rank is unchanged. Holding `preload`/`validation` must not stop a running
  fill or reorder a key's fills (H-b and `preempt` untouched). Task 3 proves `hmInv` under holds.
- **M4's chat-list holes:** `chatListCurrent` requires no hole above the first page, so after a fresh login or reset it
  waits for the top page. That page is `visible`, never held, and runs one at a time as today.
- **False logout:** no new error classification, no new request kind, no new poll.
  Any 401 is handled where it is today, and no gate in the engine's list is touched.
- **Flips:** the phase is not persisted, both paths read the same store, so a flip needs nothing. Task 8's flips
  include `updatesTooLong` catch-ups.

## Review focus

1. Decision 3 (rejected): nothing polls on foreground; the hold starts with every chain the existing triggers start.
2. Decisions 4 and 5: the status's meaning and the first page's definition, and what `networkState` shows.
3. Decision 6: which wants are `background`; nothing a user is looking at is held.
4. Decision 7 and Task 4: no want starves, with or without the network assumption.
5. The extension and the logout gates are untouched.

## M7b addendum: store before resolving (approved by the owner, 2026-11-03, with the rulings below)

### The owner's rulings on the addendum (2026-11-03)

- **A1**, "Fix on both paths (Recommended)": D1-D5 and D8 retry transient errors until a definite answer, on both paths,
  as 11c821a8d1 did. **This is an approved old-path change.**
- **D6**, the reply-target deletion and edit filters: treated under the owner's earlier P1 ruling (fetched messages pass
  the recent-deletion and recent-edit filters). Proven with a test that fails first; if it reproduces, fixed on both
  paths; if it does not, said so and left.
- **The generic-text question (A3)**, "Show generic text briefly (Recommended)": `chatListCurrent` does not wait for
  the targets of first-page service messages; their follow-ups are visible.
- **A6**, "Keep inline (Recommended)": the extension resolves inline; on the core path it records a persisted
  follow-up for anything it leaves unresolved. No fills, no follow-up machine.
- **A2, A4, A5 and A7-A12**, "Approve as recommended (Recommended)".

Decision 12's direction is approved ("Approve as recommended"): on the core path batches, difference slices, channel
commits and chat-list pages store first, except chat infos needed for listing and messages of an unknown forum topic;
the follow-ups go through a Lean `Refs` machine (3 at a time, backoff, a definite answer ends a want, filtered through
recent deletions and edits, held as the `refs` class); C10 goes. This addendum gives the stages as they are, the
per-kind rules, what "skeleton" means in the UI, the Lean side, the round trips, and the decisions A1-A12. Planning only:
nothing below is implemented. Paths are under `submodules/TelegramCore/Sources/State/` unless they say otherwise.

### Today: every resolve stage (survey, 2026-11-03)

Read from the code; ✓ marks a claim checked line by line. "Waits" is what cannot happen until the stage answers. "RT"
is the stage's cost on the critical path in round trips (the timeline's metric: sequential stages add, parallel requests
inside a stage take the max). Every stage sends its requests per chat in parallel, and the stages run one after another.

**A. The account's commits: a pushed batch and a difference slice** (`finalStateWithChannelRecovery`,
`Sync/SyncChannelRecovery.swift:140-150` ✓). The old path runs it under `processBatch` / the poll (the head held); the core
path's batch and difference commits call the same code (`Core/SyncCoreExecutors.swift:203`, `:285` ✓) while the account
head is `Running.commit`; the extension runs it inline on both paths (old `standalonePollDifference`,
`AccountStateManager.swift:820`; core: the extension core's difference commit, `SyncCoreExecutors.swift:260-285` ✓).

| # | Stage (file:line) | Fetches | Waits | RT | Transient error | Definite error | UI if the stored message lacks it |
|---|---|---|---|---|---|---|---|
| A1 | thread infos, `resolveForumThreads(state:)` (`Sync/SyncResolve.swift:55-248`) | `getForumTopicsByID` / `getSavedDialogsByID` per forum or monoforum whose message's topic is not stored | the commit; so the next slice, queued batches, the chain's end, `chatListCurrent`, `idle` | +1 when a topic is unknown | stored without the info, the topic put in `pendingForumThreadInfos` (persisted) and asked again by `managedForumThreadInfoRetries` with the account's backoff ✓ (`:114-133`; app only, `managedServiceViews`) | the same retry loop; it ends on the server's answer (deleted topic, not a forum) | the forum's chat-list row without its topic line ✓ (`TelegramEngine/Messages/ChatList.swift:583-596`); the topic out of the forum's topic list (Postbox lists a thread only with its info, `ForumThreadInfoRetry.swift:3-8` ✓) |
| A2 | reply targets and other referenced messages, `resolveAssociatedMessages` (`Sync/SyncResolve.swift:775-889`) | `messages.getMessages` / `channels.getMessages` (`inputMessageReplyTo` of the source, `inputMessageID` for the rest), per chat and kind | as A1 | +1 | **dropped**: `catch` returns an empty answer ✓ (`:814-816`, `:846-848`); nothing asks again (D1) | dropped the same way | no reply header at all (the bubble draws one only when the target, a forward quote, a story or `replyIsLoading` is there ✓, `submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift:2193-2209`, `:2620`, `:3051`); a service message that reads its target says the generic text ("X pinned a message" ✓, `submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift:276-281`, `:416-417`; a game score without its title ✓, `:528-545`), in the chat and as the chat-list row's preview |
| A3 | custom emoji, `resolveUnknownEmojiFiles` (`Holes.swift:137-192`), called after A2 (`Sync/SyncResolve.swift:780`, `:883` ✓) | `getCustomEmojiDocuments`, 100 ids each | as A1 | +1 after A2 | **dropped** ✓ (`Holes.swift:168-170`; D3) | dropped | inline emoji resolve themselves while drawing ✓ (`submodules/TelegramUI/Components/EmojiTextAttachmentView/Sources/EmojiTextAttachmentView.swift:511`); a rich message's previews draw the emoji as alt text and nothing redraws them (`Holes.swift:757-766`, the code's own note) |
| A4 | thread infos again (C10) (`Sync/SyncResolve.swift:781-783`, `:884-886` ✓) | A1's request for every topic still not in the store: A1's answers are in the state, not the store, so it asks the same again ✓, plus the topics of fetched reply targets | as A1 | +1 when A1 asked or a target's topic is unknown | as A1 | as A1 | as A1 |
| A5 | stories, `resolveAssociatedStories` → `resolveStories` (`Sync/SyncResolve.swift:651-681`, `:575-649`) → `_internal_getStoriesById` (`TelegramEngine/Messages/Stories.swift:2750-2771`) | `stories.getStoriesByID`, per chat, 100 ids each; written in its own transaction before the commit, guarded by `StoryResolutionLease` ✓ | as A1 | +1 | **dropped** ✓ (`Stories.swift:2765` `catch` → nil, `SyncResolve.swift:602` completes; D4) | dropped; a story the answer leaves out is stored empty (expired) ✓ (`SyncResolve.swift:623-625`) | a forwarded story's media slot with no media; a reply-to-story header says "Story" without a thumbnail ✓ (`ChatMessageReplyInfoNode.swift:404-436`); an open chat asks the stories of its visible messages again, at most once a minute ✓ (`AccountViewTracker.swift:1269-1300`, `submodules/TelegramUI/Sources/ChatHistoryListNode.swift:1076`) |
| A6 | chat infos, `resolveMissingPeerChatInfos` (`Sync/SyncResolve.swift:891-1032`) | `messages.getPeerDialogs` for every chat the snapshot needs local chat state for (`peerIdsRequiringLocalChatState`: a message for a chat with no valid inclusion) | as A1 | +1 when a chat needs one | retried until the server answers ✓ (`:910-917`, `requestRetryingTransientErrorsEndingOnDefiniteAnswer`; 11c821a8d1, both paths) | ends, logged, nothing written: the message is stored and the chat **unlisted** (seed 63's shape); no peer or no input peer: the batch is discarded and polled again (G5, `:897-901`, `SyncChannelRecovery.swift:148` ✓) | the chat is missing from the chat list |

Per slice that is up to six stages after the answer (A1, A2, A3, A4, A5, A6), so up to 1 + 6 round trips per slice, and
the next slice's getDifference waits for all of them (the core path's account head is `Running.commit` meanwhile).

**B. Channel commits and polls.**

| # | Stage (file:line) | Fetches | Waits | RT | Transient | Definite | UI |
|---|---|---|---|---|---|---|---|
| B1 | core channel commit, difference / tooLong / reset (`Core/SyncCoreChannelExecutors.swift:350-382` ✓) | `applyChannelDifference` runs thread infos and stories (`Sync/ChannelPolling.swift:562-568` ✓), or `applyPeerDialogs` the forum topic lists (B4), then A2 → A3 → A4, A5 again, A6 | that channel's commit: a first-page channel's reset or poll, hence `chatListCurrent` and the title; every reset, hence `idle` | up to 1 + 5 after the channel's answer (A1, A2, A3, A4, A5; A6 is a no-op: the channel snapshot needs no chat state ✓, `ChannelPolling.swift:35`) | as A1-A5 | as A1-A5 | as A1-A5 |
| B2 | core pushed channel batch (`SyncCoreChannelExecutors.swift:328-348`) | `finalStateWithUpdates`, so A1-A6 | the channel's commit | as A | as A | as A | as A |
| B3 | old path: `pollChannelOnce` / `standalonePollChannelOnce` (`ChannelPolling.swift:39-108` ✓), the push path's `pollChannel` branches (`SyncChannelRecovery.swift:110-118`), `resetChannels` (`ChannelPolling.swift:116-140`) | `pollChannel` → `applyChannelDifference` (thread infos, stories), then A2, A5, A6 | the batch / the coordinator's reset / the extension's poll | as B1 | as A; `resetChannels`'s own `getPeerDialogs` drops any error (C6, recorded) | as A | as A |
| B4 | a reset channel's forum topic list, `applyPeerDialogsForumTopics` (`ChannelPolling.swift:321-350`) and `channelDifferenceTooLong` (`:655-679`) | `channels.getForumTopics` (20) per forum, then A2, A5 | the channel's commit | +1 per forum reset, then A2, A5 | `.error`: the replay clears the forum's combined thread state ✓ (`Sync/StateReplay+Finalize.swift:46-49`), so the topic list loads again when shown (inferred): **not a drop** | the same | the topic list reloads when opened |

**C. Chat-list pages and the account reset** (both paths).

| # | Stage (file:line) | Fetches | Waits | RT | Transient | Definite | UI |
|---|---|---|---|---|---|---|---|
| C1 | inside the page's own fetch, `fetchChatListAttempt` (`FetchChatList.swift:483-486` ✓): emoji (`resolveUnknownEmojiFiles`), then thread infos (`resolveForumThreads(fetchedChatList:)`, `SyncResolve.swift:399-573`) | `getCustomEmojiDocuments`; `getForumTopicsByID` / `getSavedDialogsByID` | the page's write; on the core path this runs inside the chat-list machine's **send** (`Core/SyncCoreChatListExecutors.swift:101` ✓) | +1 (emoji) +1 (topics) | emoji dropped (D3); topics to `pendingForumThreadInfos` ✓ (`:451-470`) | as transient | as A3, A1 |
| C2 | before the write, `withResolvedAssociatedMessages(resolveThreads: false)` (`Holes.swift:194-370`): reply targets, then emoji of page and targets, then stories | as A2, A3, A5 | old `fetchChatListHole` (`Holes.swift:1699` ✓), core `syncCoreChatListCommit` (`SyncCoreChatListExecutors.swift:148-170` ✓), the account reset (`ResetState.swift:55` ✓): the page's write, so a fresh login's top, `chatListCurrent` (decision 5: no hole above the 20th entry), and the reset's follow-up getDifference | +1 (targets) +1 (emoji) +1 (stories) | **dropped** ✓ (`Holes.swift:275-277`, `:309-311`; D2) | dropped | as A2, A3, A5 |

A fresh login's first page and an account reset's page therefore cost 1 (`getDialogs` ∥ `getPinnedDialogs`) plus up to
five sequential stages (C1's two, C2's three) before the page is stored.

**D. History fills** (both paths; already store-first since 51c8a7e596).

| # | Stage (file:line) | Fetches | Waits | RT | Transient | Definite | UI |
|---|---|---|---|---|---|---|---|
| D1 | resolve-first forum fill (`Holes.swift:886-896`, `ForumFillStoreFirst.swift:9-11` ✓) | `withResolvedAssociatedMessages(resolveThreads: true)` | the fill's store, when a fetched message's topic is neither stored nor in the answer | +1 to +4 | as C2 (D2) | as C2 | as A |
| D2 | store-first follow-up (`Holes.swift:898-960` ✓; core `Core/SyncCoreHistoryExecutors.swift:424-426`) | the same, after the fill stored and closed its hole; reply-to-story stories beside it | nothing (registered in `PendingMessageReferences` in the store's transaction, released and redrawn at the end ✓) | 0 | **dropped** inside `withResolvedAssociatedMessages`: the follow-up returns "stored", releases, redraws, and nothing asks again ✓ (D8); in memory only, so a kill loses it | dropped | a skeleton while registered, then no header |

### Defects found (the drop that 11c821a8d1 fixed for chat infos, elsewhere)

Each loses a reference for good, not a message: the source message is stored and its target, emoji or story is never
asked again (only an open chat's story refresh and inline emoji drawing recover some).

- **D1 (both paths, and the extension):** A2's reply-target and referenced-message requests drop every error ✓
  (`Sync/SyncResolve.swift:814-816`, `:846-848`). Reached from every batch, difference slice, channel commit and poll.
  A reply then shows no header; a pinned-message service message as a chat's top says "pinned a message" for good.
- **D2 (both paths):** `withResolvedAssociatedMessages` drops every error of its reply-target requests ✓
  (`Holes.swift:275-277`, `:309-311`): chat-list pages, the account reset, resolve-first forum fills.
- **D3 (both paths):** `resolveUnknownEmojiFiles` drops every error ✓ (`Holes.swift:168-170`). Inline emoji recover while
  drawing; a rich message's previews keep the alt text.
- **D4 (both paths):** `_internal_getStoriesById` drops every error ✓ (`TelegramEngine/Messages/Stories.swift:2765`; also
  `:2737`, the variant outside sync). An open chat refreshes visible messages' stories, so this is visible only until the
  chat is opened.
- **D5 (both paths):** `resolveForumThreads(state:)` skips a forum whose peer is not yet in the store, without
  registering a retry ✓ (`Sync/SyncResolve.swift:94-97`: the peer is read from the transaction, while the batch's new
  peers are only in `state.peers`). A topic of a forum first seen in the batch stays out of its forum's list until the
  topic list is reset or another message arrives (inferred from the code; not reproduced).
- **D6 (both paths):** A2's answers are stored without the recent-deletion and recent-edit filters ✓ (`:856-878` add them
  to the state; the filters are applied only in history fills, chat-list pages, the reset and channel resets): a reply
  target the app deleted while the request was in flight can be stored again (inferred, narrow, not reproduced).
- **D7 (both paths, recorded):** history store-first's follow-up is in memory only (`PendingMessageReferences` and the
  follow-up signal): a kill between the fill's store and the follow-up loses its references. With store-first spread to
  every commit this becomes the main risk of M7b (decision A4).
- **D8 (both paths):** D2 inside the store-first follow-up (`Holes.swift:902-918`): the skeleton ends without the header,
  nothing asks again.
- Known and kept: C6 (`resetChannels` drops its own error), C10 (A4), G5 (a chat needing chat state without a peer
  discards the batch), B4's `.error` (recovers on view, not a drop).

### Per-kind rules for the `Refs` machine (core path)

A **want** is (key, ids, class). The commit that stores a message with a missing reference writes the want in the same
transaction (persisted, decision A4) and registers the source ids in `PendingMessageReferences` (the skeleton). The
machine sends at most 3 requests at once across kinds (decision 12), one per key. Transient errors back off with the
account's curve (200 ms per failure, at most 5 s) and free the slot; a **definite answer ends the want, logged** (a `TL_`
text or CHANNEL_PRIVATE / CHANNEL_INVALID / PEER_ID_INVALID / MSG_ID_INVALID, any other 4xx but a flood wait, as
invariant 12's fill rule); a target or story the answer leaves out is **definitely missing** and ends its id. Every
follow-up commit is guarded (below), then redraws its source messages (`storeMessageRewritingCurrent`, `Holes.swift:842-848`,
as history does) and releases their registration. A want whose source messages are all deleted is dropped.

| Kind | Key | Coalescing | May store before it | Must wait for it | Class | Retry / definite | Deletion and edit filters |
|---|---|---|---|---|---|---|---|
| Reply target (`ReplyMessageAttribute`; a forum message's reply to its own topic root excluded, `pendingReplyTargets`) | (chat, `reply`) | union of source ids per chat; one request of up to 100 `inputMessageReplyTo` | every commit: batches, slices, channel commits, chat-list pages, the reset, history fills | nothing | `visible` when the source's chat has an open history view (opener, view, thread) or the source is a first-page chat's top message (a pin or game-score preview); else `refs` | as above; a target left out or `messageEmpty` ends it (the header stays absent, as for a deleted target today) | the answer goes through `fetchedMessagesWithoutRecentDeletions` and `fetchedMessagesWithRecentEdits(since: sentAt)`; an answer older than `FetchedAnswerAge.maximum` is not stored and asked again; a target **already stored is not written** (the store's copy came from the update stream and is newer or equal) |
| Other referenced messages (`associatedMessageIds` of the other attributes) | (chat, `message`) | union of ids per chat, 100 per request (`inputMessageID`) | every commit | nothing | as the reply's | as the reply's | as the reply's |
| A fetched target's unknown topic (replaces C10) | inside its reply / message want | — | — | the target's own store: a target of an unknown topic is stored with its topic info, as `forumFillStoresFirst` does | the want's | the topic request is part of the want's commit | as the reply's |
| Custom emoji (text entities, custom reactions, rich-message runs, webpage AI styles; `extractEmojiFileIds`) | (`emoji`) one global key | union of file ids, 100 per request | every commit | nothing | `refs` (drawing resolves inline emoji itself) | as above; an id left out ends it | none needed: `storeMediaIfNotPresent` never overwrites; only rich messages waiting for a file are redrawn (as `emojiSourceIds` today) |
| Story (`TelegramMediaStory`, `ReplyStoryAttribute`, webpage stories) | (chat of the story, `story`) | union of story ids, 100 per request | every commit | nothing | as the reply's | as above; a story left out is stored empty (expired), as today | `StoryResolutionLease` already refuses an answer older than the stored story ✓ (`SyncResolve.swift:612-631`) |
| Topic info, retry after a failed resolve (today `pendingForumThreadInfos` / `managedForumThreadInfoRetries`) | (forum, `topic`) | union of thread ids | the commit already stored the message without it (the resolve failed) | — | `visible` (a chat-list row's topic line, a topic list) | as today's loop: it ends on deleted / not a forum | its info keeps a local read ahead (`messageHistoryThreadDataKeepingLocalRead`) as today |
| **Exception 1: chat info** (`peerIdsRequiringLocalChatState`) | — | — | — | the commit (stays resolve-first, retried, 11c821a8d1) | `catchUp` (inside the chain) | as today | — |
| **Exception 2: a message of an unknown forum topic** | — | — | — | the commit: resolved first when the topic is neither stored nor in the answer (`forumFillStoresFirst`'s rule, extended to batches, slices, channel commits and chat-list pages) | `catchUp` | a failure stores without it and registers the topic retry (the row above) | — |

**The two exceptions, confirmed (decision A2):**
- *Chat infos for listing:* confirmed. Without one the message is stored and the chat **unlisted**, which is the one
  thing the user waits for at launch (seed 63's loss). It costs a round trip only when a chat is not in the stored list
  (a new chat, a chat below a reset's page); channel commits never need it (`ChannelPolling.swift:35`).
- *Unknown forum topics:* confirmed, narrowed. A message stored without its topic's info is listed in the forum's
  chat-list row without its topic line and is out of the forum's topic list (Postbox lists a thread only with its info),
  which is a wrong row, not a skeleton. Narrowed to `forumFillStoresFirst`'s rule: a topic the answer carries, or already
  stored, does not wait. Its cost: on a fresh login every forum on the first page has unknown topics, so the page pays one
  round trip (C1's topics) when a forum is on it.
- *Challenged, not an exception:* service messages that read their target (pin, game score, giveaway results, to-do
  completions, suggested posts, poll option appended; `submodules/TelegramUI/Sources/ChatController.swift:1042`) show
  generic text for one round trip, also as a first-page chat's preview. They are classed `visible` instead (not held,
  sent right after the commit), not resolved first (decision A3).

### What "skeleton" means per kind (UI survey, 2026-11-03)

Checked in TelegramUI and the chat list (✓ read; "inferred" where only the call was followed). No force unwrap of
`associatedMessages[…]`, `associatedStories[…]` or `associatedThreadInfo` exists in `submodules/` (grep), so nothing
found crashes on a missing reference.

Copes already (draws a skeleton when the source is registered in `PendingMessageReferences`):
- **Reply headers** in bubbles, stickers, animated stickers, instant videos: `replyIsLoading` from
  `hasLoadingReferences` ✓ (`ChatMessageBubbleItemNode.swift:2193-2209`; `ChatMessageStickerItemNode.swift:713`, `:723`;
  `ChatMessageAnimatedStickerItemNode.swift:1228`, `:1238`; `ChatMessageInstantVideoItemNode.swift:512`, `:522`;
  `ChatMessageInteractiveInstantVideoNode.swift:386`, `:396`). The skeleton has the real header's height, so the bubble
  keeps its size ✓ (`ChatMessageReplyInfoNode.swift:205-210`).
- **Reply-to-story headers:** a story skeleton ✓ (`ChatMessageReplyInfoNode.swift:210`).
- **Forwarded stories:** a shimmer over the media slot ✓ (`ChatMessageInteractiveMediaNode.swift:1942-1960`); story
  mentions ✓ (`ChatMessageStoryMentionContentNode.swift:278`).
- **VoiceOver:** "Reply, loading" ✓ (`ChatMessageItemView.swift:555`).
- **Inline custom emoji** (text, chat-list previews): resolved while drawing, a placeholder meanwhile ✓
  (`EmojiTextAttachmentView.swift:511`); custom reactions draw by file id (`ChatMessageDateAndStatusNode.swift:892`,
  inferred to resolve the same way).

Copes only without a skeleton (the reference appears late, the layout jumps): a source **not registered** (the store-first
commit must register in its own transaction, as history fills do, or the first draw has no header and grows one later);
rich messages' emoji previews (alt text until redrawn).

Shows something wrong for a round trip (no crash, no empty bubble found):
- **Service messages that read their target**: "X pinned a message" ✓ (`ServiceMessageStrings.swift:416-417`), a game
  score without the game ✓ (`:528-545`), also as the chat-list row's preview, which reads the top message the same way.
  Nothing redraws them once the target lands unless the follow-up rewrites the source (redraw is part of every
  follow-up commit). Decision A3.
- **A forum message without its topic info**: the chat-list row without its topic line ✓ (`ChatList.swift:583-596`;
  `submodules/ChatListUI/Sources/Node/ChatListItem.swift:3786-3877`), the topic missing from the topic list: kept as
  exception 2.
- **A chat without its chat info**: missing from the list: kept as exception 1.
- **A forwarded story that is never resolved** (not registered, D4): the media bubble is laid out with no media
  (`ChatMessageBubbleItemNode.swift:189-193`, `ChatMessageMediaBubbleContentNode.swift:141-143`): an empty media slot
  until an open chat's story refresh. Registered, it is a shimmer.

### The Lean side

**The machine** (`SyncCore/Refs/{Boundary,Step,Host}.lean`), shaped as the read-state machine:
- `Key`: a peer and a kind (`reply | message | story | topic`), or the global `emoji`; `Want`: the key, its ids, its
  class (`visible | refs`). Inputs: `wanted (key, ids, visible)` (from a commit or from the persisted wants at launch),
  `visibility (key, visible)`, `sourcesGone (key, ids)`, `answered token (found | missing | failed error)`,
  `committed token (applied | superseded | tooOld)`, `timerFired`. Effects: `send`, `commit (plan)`, `startTimer`,
  `cancel`, `logDefinite`.
- Start rule: at most 3 running; `visible` before `refs`, then oldest first; one per key; under M7a's hold (the `held`
  parameter of the step, as every M7a machine) only `visible` starts.
- A commit's plan carries the found ids and the missing ids; the host's guard (one transaction) writes found targets that
  are absent from the store, not recently deleted and not older than the recent-edit record, settles missing ids, and
  removes the persisted want; `tooOld` keeps the want and asks again (`FetchedAnswerAge`).

**Its world** (`Model/RefsWorld.lean`), beside the M3 world as the read-state and outbox worlds are:
- server facts: each stored message's references and whether the server has each target (a message, a story, an emoji
  file, a topic); the environment deletes a target on the server, edits it, deletes it in the app (the recent-deletion
  record), fails a request, kills and launches;
- the store: stored sources, stored targets, the persisted wants; the M3 world's commits store sources and write wants in
  the same step (the world's `commit` gains a `refs` part, as `World.askAfterCommit` added the channel part in round 5);
- the machine runs with the app's core; the extension's commits resolve inline (decision A6) and write a want for
  anything left unresolved.

**Safety** (may not trail; standard axioms only):
- `refs_registered`: every stored source whose reference is neither stored nor definitely missing has a persisted want
  (preserved by every commit, follow-up, kill and launch: the no-loss invariant this change needs);
- `refs_never_resurrect`: a follow-up never stores a target in the recent-deletion record, nor one the server deleted
  before the request went out (`deletes_only_known`'s shape);
- `refs_no_overwrite`: a follow-up never writes over a stored target or story (absent-only writes; the story lease);
  so no resolve result overwrites a newer stored state;
- `refs_at_most_three`, `held_sends_subset` and `hold_keeps_wants` for the `refs` class (M7a's shapes);
- every M3 theorem unchanged on the world's M3 part (`pts_monotone`, `agrees_always`, `deletes_only_known`);
  `extension_never_resets` unchanged, and `ext_runs_no_refs`.

**Liveness** (trails only with your sign-off; the plan's target is nothing trailing): `refs_settled_reachable`: under
quiescence (the network eventually answers) every want ends, its ids found and stored or definitely missing, within a
bound built from the wants' count and the backoff, after M7a's release (at most 10 s); with `priority_released_reachable`
this gives no starvation of `refs`.

### Round trips (against M7a's table, `ledger.md` round 5)

M7a's timeline scenario holds **no reference**: `resolve=0` in every seed (`build-input/m7/rt5/`, `timeline-rt/`), so
no milestone in M7a's table moves with M7b. Task 8 adds a reference scenario (replies to unstored messages, a forum topic
created offline, a pinned-message service message as a top). Expected depths, with *s* slices, and per slice T (an unknown
topic), P (a chat needing chat info), and R, E, C, S (targets, emoji, C10, stories) when present:

| Catch-up | Today (M7a): chain committed | M7b: chain committed | M7b: references stored |
|---|---|---|---|
| launch / `updatesTooLong` | Σ over slices of (1 + T + R + E + C + S + P), up to 7 per slice | Σ (1 + T + P) | `chatListCurrent` + 1 (+1 for a target's unknown topic or emoji); `visible` ones beside the next slice |
| fresh login (first page stored) | 1 + E + T + R + E′ + S, up to 6 | 1 + T | as above |
| account reset | 1 (tooLong) + the reset page (as fresh login) + the follow-up chain | 1 + (1 + T) + Σ (1 + T + P) | as above |

Worked example (core large launch, one slice with one reply to an unstored message, no forum): today chain rt2,
`chatListCurrent` rt2-3; M7b chain rt1, `chatListCurrent` rt2, the reply's target at rt3 (rt2 when its chat is open).
Without references M7b changes nothing (2 / 2 / 2 / 2 / 3 in M7a's core-large row stays).

### Decisions for the owner

- **A1. Fix D1-D5 and D8 on both paths now (Part 0), as 11c821a8d1 did for chat infos.** Each stage's request retries a
  transient error with the account's backoff until the server answers, a definite answer ending it, logged
  (`requestRetryingTransientErrorsEndingOnDefiniteAnswer`); D5 registers the topic retry from `state.peers`. *Recommended.*
  Trade-off: **changes the old path**; under a failure the old path's commit (and the chain) waits for the retry, as it
  already does for chat infos and getDifference. Alternative: core path only (M7b's machine fixes them by construction),
  the old path keeps losing references until the key turns on. D6 and D7 are fixed on the core path only by M7b.
- **A2. The two exceptions as confirmed above** (chat infos for listing; a message of a topic neither stored nor in the
  answer). *Recommended.* Trade-off: a fresh login with a forum on the first page still pays one round trip for topics.
  Alternative: store forum messages first too; the forum row then lacks its topic line for one round trip.
- **A3. Service messages that read their target are `visible` follow-ups, not resolved first.** *Recommended.* Trade-off:
  a first-page chat whose top is a pin shows "pinned a message" for one round trip, then the text. Alternative: a third
  exception for them (costs the chain a round trip whenever such a message is in a slice or page).
- **A4. Wants are persisted in the commit's transaction** (a Postbox entry like `pendingForumThreadInfos`, read again at
  launch) and fed to the machine. *Recommended*: store-first advances pts before the follow-up, so an in-memory want
  lost to a kill loses the reference for good (D7), which today cannot happen outside history fills. Trade-off: one more
  write per commit with references, and a persisted record to migrate. History fills' follow-ups join it (A8).
- **A5. Classes:** `visible` for a source in an open chat (opener, view, thread) or a first-page chat's top message, and
  for topic retries; `refs` (held until `chatListCurrent` or the cap) for the rest. *Recommended.* Trade-off: a reply
  target in a chat the user is not looking at arrives after `chatListCurrent`; the host needs the open chats' peers (the
  history machine already has them).
- **A6. The notification extension keeps resolving inline** (unchanged on the old path); on the core path it also writes
  a persisted want for anything its inline resolve left unresolved, for the app's machine. It runs no `Refs` machine and
  no fills. *Recommended.* Trade-off: the extension keeps paying the stages inside its 15 s budget. Alternative: the
  extension stores first and leaves every reference to the app (faster commits in the extension, but a notification
  opened before the app runs shows skeletons).
- **A7. C10 goes on the core path only;** the old path keeps it (a duplicate request, not a loss; byte-for-byte).
  *Recommended.* Alternative: fix on both (one fewer round trip per forum batch on the old path).
- **A8. One machine for every follow-up:** history fills' store-first follow-ups and the forum topic retry loop move into
  `Refs` on the core path (`managedForumThreadInfoRetries` stays on the old path). *Recommended*: one queue, one limit,
  one proof. Trade-off: history follow-ups become limited to 3 at once with the rest (today unlimited, beside the fill).
- **A9. The commit's guard: absent-only writes.** A follow-up never writes a target the store already holds.
  *Recommended.* Trade-off: a stored target with stale content is not refreshed by a follow-up (the update stream and
  revalidation keep it as today).
- **A10. The oracle:** a new truth kind `unresolvedReference`, checked at rest before `converge`'s fills: a stored source
  whose target the server holds, with no want left, not stored. A target the server deleted, or a source deleted, is not
  flagged; kills between a commit and its follow-up are added to sessions. *Recommended*: it flags only real losses.
- **A11. Concurrency 3 across kinds, emoji batched globally** (decision 12's limit). *Recommended.* Alternative: 3 per
  kind (more parallel, more requests at release).
- **A12. The core's size:** 801 of 832 KiB after M7a; a new machine may cross. Task 5 measures it and stops for you if it
  would. *Recommended: measure first.*

### Tasks

**Part 0 (if A1 is approved): both-path fixes, one commit each, RED first on both targets.**
- [ ] D1: A2's requests retry transient errors until a definite answer (test: a reply target whose first getMessages fails
  500 is stored; a `MSG_ID_INVALID` ends it, logged).
- [ ] D2 / D8: the same in `withResolvedAssociatedMessages` (a chat-list page and a history follow-up whose target
  request fails once).
- [ ] D3: emoji (`getCustomEmojiDocuments` failing once). D4: stories (`getStoriesByID` failing once).
- [ ] D5: a topic of a forum first seen in the batch is registered for the retry when its info fails or its peer is not
  stored.
- [ ] `docs/state-sync.md` invariant 12, the cost model and `Sources/State/CLAUDE.md`: no resolve stage left as an open
  exception.

**Part A: the machine and its theorems.**
- [ ] Task 1: `#guard`s per row (want, coalescing, 3 at once, visible first, hold, backoff, definite end, missing end,
  sources gone, `tooOld`), then `SyncCore/Refs/`; wire into `Sync.lean`. Commit `SyncCore: the refs machine (M7b Task 1)`.
- [ ] Task 2: `Model/RefsWorld.lean`, the M3 world's commit storing sources and writing wants, native runs with
  agreement. Commit `SyncCore: the refs world (M7b Task 2)`.
- [ ] Task 3: safety (`refs_registered`, `refs_never_resurrect`, `refs_no_overwrite`, `refs_at_most_three`, the hold
  lemmas, M3's unchanged, `ext_runs_no_refs`); axioms. Commit `SyncCore: the refs machine's safety (M7b Task 3)`.
- [ ] Task 4: liveness (`refs_settled_reachable` with M7a's release); `Proofs/Trailing.txt` empty. Commit
  `SyncCore: the refs machine's liveness (M7b Task 4)`.

**Part B: the host and the measurement.**
- [ ] Task 5: bindings; measure the core's size (A12).
- [ ] Task 6: the host. On the core path only: the account's batch and difference commits, channel commits and chat-list
  pages (C1's emoji out of the core's `fetchChatListAttempt`, behind a parameter the old path does not pass) store first
  but for the two exceptions; each computes its missing references in the replay's transaction, writes the persisted
  wants (A4) and registers `PendingMessageReferences`; the executors for `send` / `commit` with the guard (A9) and the
  redraw; persisted wants fed at launch; classes (A5) from the open chats and the first page; C10 removed (A7).
  `docs/state-sync.md` ("The core path", the cost model) in the same commit.
- [ ] Task 7: the consumers. History follow-ups and the topic retry loop into `Refs` (A8); the extension's leftovers as
  persisted wants (A6). Host tests (`LeanSyncCoreRefsTests`): a slice with an unstored reply target commits before the
  target's request; the target is stored after, the source redrawn and released; a kill between them asks again at
  launch; a target deleted in the app meanwhile is not stored; a stored target is not overwritten; an open chat's target
  is not held; the extension resolves inline and writes its leftovers.
- [ ] Task 8: the truth server. The reference scenario in the timeline (launch, `updatesTooLong`, reset, fresh login),
  `unresolvedReference` (A10), kills between commit and follow-up in sessions and flips; the model diff where the model
  has references. Report the depths against M7a's: the chain's end earlier by the stages, references at
  `chatListCurrent` + 1.
- [ ] Task 9: the rulings, RED → GREEN on the core path (store-first per commit kind, the two exceptions, A3's visible
  class, A4's persistence); old-path pins unchanged (`requestNames` order, `isUpdating.values`) except Part 0's.
- [ ] Task 10: gate, simulator, review, report (`report-m7b.md`, the ledger). Commit `Lean sync core M7b: report`.

### Gates

M7a's: every task the Lean targets and the axiom check; parts end at Tasks 4 and 10; final
`build-input/m5-gate-full.sh final` green on both paths (truth small 1-300 and large 1-100 with the extension, both
suites, PostboxTests if Postbox changed, the model diff, flips 1-200 with kills between commit and follow-up), the
timeline with the reference scenario on both paths, `SyncCoreBudgetTest` with `release_sim_arm64` for the size, the debug
build, and the simulator (F2DEBEEA: a chat with a reply to an old message, a pin as a first-page top, a forum topic
created while offline; record the order in the log and that the bubble shows a skeleton, not a missing header). Truth runs
serial.

### Review focus

1. A2 and A3: which references may be late on screen, and what the user sees meanwhile.
2. A4: no reference is lost to a kill after store-first advanced pts.
3. A1: the both-path reach of the drop fixes.
4. A6: what the extension runs.
5. The guard (A9) and the filters: nothing resurrects a deletion or writes over a newer copy.
