# TelegramCore/Sources/State — agent notes

Opening a post's comments (one round trip) is `../TelegramEngine/Messages/CLAUDE.md`.

## Account state sync (`AccountStateManager`, `Sync/`)

`AccountStateManager` and `Sync/` keep an account's Postbox in step with the server: pushed updates,
`updates.getDifference`, channel difference and the `differenceTooLong` reset, run as one queue of operations
(`StateOperationQueue`) on the manager's queue (the asynchronous channel resets and the notification extension's polls
run beside it) and replayed in one Postbox transaction each. The map (file layout, paths, invariants with what pins
each, cost model, open issues) is `docs/state-sync.md`; a change to state sync updates it in the same commit.
`docs/state-sync-audit-2026-10.md` is a dated record (issue ids and their reasoning).

None of these shows up as a build error:

- **Never give up** (owner rule: "we never abandon syncing or message history loading"): retry with backoff, never a
  terminal give-up arm, logout aside; only a definite server answer ends a retry. The map's invariant 12 lists those
  answers and today's open exceptions (`resetChannels` (C6), the read-state validation; every resolve stage retries
  since M7b's Part 0). A live location's refetch is none: it retries for as long as a chat's banner or map shows the
  live location, and is cancelled with the last of them (`LiveLocationRevalidations`, the owner, 2026-11-24). **The
  notification extension never resets the account** (it reports `differenceTooLong` as done; the app resets).
  A retry that may run for a long time starts each attempt through `retryingOnError` (`RetryingOnError.swift`), never
  from a `catch` handler that calls its own function again: that nests every attempt inside the one before, and
  disposing a few hundred overflows a dispatch thread's stack.
- **`Queue.async` and `deliverOn` run inline when already on the target queue**, and ordering depends on it (a
  `differenceSlice` continuation runs before update groups pushed mid-poll). Never turn an inline call into a real
  dispatch, or a real dispatch into an inline call; an always-on-queue hop becomes a direct call only with
  `assert(queue.isCurrent())`.
- **Keep the container types whose iteration order decides an order:** channel recovery's (`polls`, `gaps`,
  `channelIds`, `channelsToPollExplicitely`, `pollChannelSignals`), interpretation's `updatesByChannel` and the
  replay's `StateAdvance` (the map's invariant 27).
- `isUpdating` goes false only in `finishPollCycle`; a replay is one synchronous call inside its caller's
  transaction. `Sync/` has no `[weak]`/`[unowned]` capture list (grep it); a new one must avoid the Swift 6.4 shape
  (root `CLAUDE.md`, "Swift 6.4: `[weak]` in a local closure…").
- **A history fill of a private chat or basic group confirms first.** Stored messages in the filled range that the
  answer left out are asked about with `messages.getMessages` (200 at a time) before anything is stored; the missing
  ones (`messageEmpty`, or left out of the answer: a left-out message is considered deleted) are deleted as received
  deletions, except one written again meanwhile, which stays under a hole of its own; the hole closes only up to the
  last confirmed one, so a cleared or partly deleted history empties over a few rounds. Until it answers nothing is
  written. Other fills follow the rules
  below (most store first). A history fill and its follow-up store no message deleted in the last few minutes, and no
  answer older than that record (`RecentlyDeletedMessages`, `FetchedAnswerAge`); the forum-topic resolution's own
  topic messages are not filtered yet. A debug reset that removes a chat's messages only locally forgets them
  (`Transaction.forgetRecentlyDeletedMessages`), or the next fills would leave them out. The records
  are this process's alone: a history fill's or revalidation's answer is dropped and asked for again when another process
  (the notification extension) committed while it was on its way and the chat's feed moved (`ForeignFeedMark`,
  `AnotherProcessDeletionTests`). An answer message edited
  after the request went out is stored as that edit, stored or not before (`RecentlyEditedMessages`,
  `fetchedMessagesWithRecentEdits`, applied wherever the deletion filter is); one whose reactions, poll results or pin an
  update changed since, stored then or not, takes that update merged as the replay merges it, the rest as the answer
  brought it (`recordRecentReactions`, `recordRecentPollResults`, `recordRecentPin`; truth seeds 340 and 849 of 251-1000: an older answer
  undid a reaction, and its confirmed count). A message delivered in order with an
  edit date is recorded as an edit too: a difference folds the edit of a message created in its range into
  `new_messages`, with no `updateEditMessage`.
- **The `differenceTooLong` reset** deletes every stored message above a fetched dialog's top message without asking,
  except in a channel, which keeps them (one may be a post a fill stored after the answer; the history validation its
  `invalidatedPts` asks for removes one deleted during the gap, and a channel without a state that stores messages
  gets that mark too), and, on the core path, whose reset keeps a higher account pts, in a private chat or basic group
  when the account's stored pts is past the reset's (another writer moved it), anchored at its newest stored message,
  since nothing would deliver one newer than the answer again; both keep them under the reset's hole for a fill. With
  the account past the reset's pts every listed private chat and basic group is so anchored, its top stored `.Random`
  under the hole too (that writer may have deleted it since, which the reset's per-process record of deletions cannot
  tell; its next fill confirms it), and anchored no lower than its top (one deleted in flight is not stored; its top is the
  higher of its dialog's and the highest id the page carries for it, as for its ghost tail), and what it keeps above its
  top is asked about right after the write, one gone deleted, by a follow-up the state manager holds (owner,
  2026-11-21). Not past the answer, a listed private chat or basic group is anchored at the highest top the write stored. Every chat whose answer is
  older than the store, one keeping messages above its top (a channel on either path too), every listed private chat and
  basic group with the account past the reset's pts and every listed channel past its answer's pts, has its read state
  checked again (a push queued for a local read stays instead) and its counters left unconfirmed (owner, 2026-11-20 and
  2026-11-21). The reset holes every listed chat, with a chat-list row or without one. A forum at or past its answer
  keeps its topics' records (one the reset moves loses them), each refetched in the background, since a topic's read
  carries no pts (owner, 2026-11-23). The chat-list fill leaves them, a
  private chat's or basic group's under a hole for its next history fill to confirm (after a reset, a chat beyond its
  first page keeps a message deleted during the gap otherwise). A cleared chat is not listed with `top_message` 0: the
  server keeps its old top id as a `messageActionHistoryClear` service message, so the history fill's confirmation
  empties it. Where nothing is stored above a top the reset clears the holes from it up itself (a quiet channel's top,
  at its anchor, too) and brings an anchor above the top down to it: the ids between them may be owed. A channel whose
  pts the reset moves or first writes may keep a post deleted during the gap as its newest stored message, so the chat
  list shows it until the channel is opened and its validation removes it, as after a too-long answer (owner,
  2026-11-20: accepted).
- `updates.getDifference` carries `pts_total_limit` from the app-config key `pts_total_limit` (default 10000; 0 or less
  sends none, the server's off switch). Debug Settings ▸ "Difference limit" overrides it in every build.
- The app configuration's `ios_lean_sync_core` (every build) picks the path of the `AccountStateManager` of every
  account `accountWithId` builds, and of the notification extension's `standaloneStateManager`, from the next launch
  (`LeanSyncCoreVariant`): absent or false, the old path; on (true, a non-zero number, "1", "true", "yes"), the Lean
  sync core's (`SyncCoreHost`, the eleven machines side by side; `docs/state-sync.md`, "The core path"); the number or
  string `2`, the one machine (`SyncCoreHost2`: the same machines behind one Lean step, `SyncCore/One/`, its glue and
  timers Lean state; "The one machine's host"). An older build reads the number `2` as on and the string `"2"` as off,
  so the server sends the number. Each manager logs its path at start-up (`AccountStateManager: sync path old|core|one`), the
  launch timeline's `path=` too: the hosts' own lines share the `SyncCoreHost:` prefix. Debug Settings ▸ "Lean sync core [Restart App]" overrides it in every build (Server
  key, On, Off, One machine) for every account: the override is the app's (`LeanSyncCoreSettings`, account manager
  shared data, as the network engine's switch), so Clear Database keeps it. A simulator build launched with
  `TG_LEAN_SYNC_CORE` 0, 1 or 2 takes that path whatever the rest says (the launch A/B; device builds have no such
  override). A store without a configuration (after Clear Database; a login, whose
  record keeps its id) opens on the key the account's last confirmed configuration had, which the main app keeps in the
  account manager too (`LeanSyncCoreServerKeys`, false as well), else on the newest any account got. A login asks
  `help.getAppConfig` once before authorization (the server answers it unauthenticated) and records its key for the
  new account, so a new install's first launch follows the server too (`recordLoginLeanSyncCoreKey`). All of it is
  resolved in one place, `storedUseLeanSyncCore` (`LeanSyncCoreSwitch.swift`).
- **On the core path channels are the channel machine's** (M3; `docs/state-sync.md`, "Channels are the channel
  machine's"): pushed channel updates, gap and view polls, channel resets and the extension's channel work go through
  `Sources/State/Core/SyncCoreChannelExecutors.swift`, each write guarded by its own channel's state. Code on the shared
  path that polls or resets a channel itself (`pollChannel`, `resetChannels`, `ChannelResetCoordinator`,
  `keepPollingChannel`) runs on the old path only; their answers' interpretation is shared (`applyChannelDifference`,
  `applyPeerDialogs`), so a change to it reaches both paths. Likewise the chat list (M4): `ManagedChatListHoles` hands
  its views' holes to the chat-list machine (`SyncCoreChatListExecutors.swift`) instead of `fetchChatListHole`; the
  page's write is shared (`writeFetchedChatListPage`), without channel states on the core path. So are the pinned
  chats' sync's and a folder's dialogs' (phase C4h, `FolderChannelStates`): on the core path a channel they list without
  a state gets none from them, and is handed to the channel machine after the write as a page's channels are, a
  too-long hint at its dialog's pts (`AccountStateManager.channelsListedWithoutState`), whose poll writes it.
- **On the core path every pull sync is the refresh machine's** (launch sync time, Parts 4a and 4b; `docs/state-sync.md`,
  "The pull syncs are the refresh machine's"): the fifty pull syncs of `AccountTaskManager`'s first-idle batch leave it
  in the main app, held while any catch-up runs, at most four in flight within a 30 s lease of connected time (a request
  that never ends, the network layer retrying a 500, frees its slot and runs on: Part 4e), retried until a definite answer. The edit tasks
  and the Outbox's loops start at the account's launch on the core path (`AccountStateManager.hasLaunched`, Parts 4c and
  4d; an account the app never launches, a duplicate it drops, starts none); before the main app's first launch the
  host keeps an outbox pull and a read-state validation as the hold does (`backgroundHeld`); the priority hold keeps an outbox entry only when it is a pull or of a tag
  held whole (`Priority.outboxEntryHeld`, the kind from the loop's `SyncCoreOutboxRunner.isPull`), so a user's edit goes
  out during a catch-up and an entry whose contents do not say is an edit. Each pull's single pass
  (`synchronize…Once`, reporting a `RefreshOutcome`, run by `syncCoreRefreshPass`) is shared by the old path's loop or
  shares its store: a change to one changes both paths, and the old loop's quirks (an error that clears, a hash 0) are
  kept on the old path only. The core runs them only once the main app's account hands over `SyncCoreRefreshEnvironment`
  (`setRefreshEnvironment`), so a test that wants them asks for them, naming the entries it scripts (`entries`): an
  unscripted request is never answered, and the settle check waits for it.
- **The launch lead and the cap's start** (launch sync time, Part 3; `docs/state-sync.md`, the priority machine): the
  account's first sync request of the process is the main session's launch lead (`requestDifference` and the old path's
  fresh-login `getState` ask for it, `asLaunchLead: true`; a first launch's batch takes it for all four), which the Rust
  engine sends alone; the priority cap's timer starts at the account's first connection after its hold began
  (`SyncCoreHost.networkConnectedChanged`), not at the chain's start.
- **A channel the catch-up names too long with its message does not hold the title** (layer 238;
  `docs/state-sync.md`, the priority machine): the main app's core-path difference commit stores
  `updateChannelTooLong`'s `last_message` as the dialog's top (no pts, anchor or hole from the previous state: those
  are the reset's), and that channel ranks on the first page but is none of its channels (`SyncCoreChannelTop.stored`,
  Lean `ChannelTop.stored`), so `chatListCurrent` does not wait for its reset, which waits for the release. The post's
  peers are loaded, never required (one missing leaves the post unstored, never the difference refused), and it is
  notified by the channel's reset (or difference) that stores it again, against the read state that brings, not with
  the difference's events (`AccountStateManager.Impl.deferredCarriedTopNotifications`).
- **Unread counters have an index of their own** (Postbox's `MessageCountersIndex`; `docs/state-sync.md`, "Unread
  counters"), which the UI reads; no message tag stands for them. Every place that writes a server count writes it
  through `writeServerMessageCounters`, which leaves alone a key with a local read the server has not acknowledged; an
  update about a message that is not stored moves the keys by id (`updateUnstoredMessageCounters`), but never counts one
  the app deleted with its delete still queued (`messageDeletionQueued`: the server's delete answers the app's own
  request, so no update would take it out; truth seed 115). Their fills,
  read-all acknowledgements and confirmations retry transient errors until a definite answer; keys coming on screen are
  asked together once they settle, and a key on screen that becomes unconfirmed is asked again with a backoff
  (`MessageCounterConfirmations`). Which chats and threads keep which kinds is `serverMessageCounterKinds` alone (the
  seed's `messageCounterKeptKinds` for Postbox's conversion): the chat screen reads only those.
- **A confirmed counter means exact** (the owner: in sync, or re-synced where the client lacks the information; never
  "wrong by at most N"). A key whose count may take a change the client cannot place is forgotten
  (`forgetMessageCounter`: one hole to the top, the count kept, unconfirmed, asked again on screen), never left
  confirmed: an unattributed delete or read by global id, an `updateChannelTooLong` (that channel's keys; a session
  reset forgets nothing), a channel answer ahead of the store whose key moves before the store catches up, a move
  within 30 s of a clear, one batch giving a message's counter state both ways, a difference slice giving one its
  state without a pts (newer than the chain's later answers), an account reset's answer older than
  what is stored (`MessageCounterForgetReason`; the map's
  "Unread counters"). A new writer of a channel's count passes
  the answer's pts (`aheadPts: messageCounterAheadPts(…)`), and a new path that drops or reorders updates without a pts
  forgets the keys they could move.
- **Every change to state sync runs `Make.py test --suite sync`** (a change under `Sources/State/`,
  `TelegramCore/SyncCore/`, `Tests/StateSync/` or `third-party/lean-runtime/`): the four TelegramCore targets below,
  the Lean core's proofs (`ModelProofsTest`; every app build checks them too) and `#guard`s, and the runtime's tests, in
  one run. No CI job runs the suite.
- **Behaviour is pinned by `Tests/StateSync`** in `//submodules/TelegramCore:TelegramCoreTests`, on the core path in
  `:TelegramCoreTestsLeanSyncCore` (the same tests with `LEAN_SYNC_CORE=1`), on the one machine in
  `:TelegramCoreTestsOneMachine` (`LEAN_SYNC_CORE=1` with `LEAN_SYNC_ONE_MACHINE=1`), and on the old path with Postbox's
  Swift index rules, the killswitch's, in `:TelegramCoreTestsSwiftIndex` (`POSTBOX_INDEX_RULES=swift`; the plain target
  runs the app's default, the proved Lean index, and the two Lean targets `.checked`); a change to any path runs all
  of them, the core target by `docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-tests.sh`, the one machine's
  by `Make.py test --target //submodules/TelegramCore:TelegramCoreTestsOneMachine`, and for an ordering change 20 runs
  of each in a row (`run-core-loop.sh` for the core target; each target's run is 35–50 minutes): the real
  `AccountStateManager` over a temp Postbox and a `ScriptedServer` fake `NetworkEngine` (via `Network.makeForTesting`),
  with characterization tests named by the audit's ids; no login needed, `STATE_SYNC_LOG=1` shows TelegramCore's log. A
  test whose Postbox is still retained 5 s after `close()` fails (answer what it holds, or set
  `retainedPostboxAtCloseReason` when it leaves work in flight on purpose); a stall is a regression. One run is
  `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. A change that moves pinned behaviour
  flips that test in its own commit; an ordering change passes 20 consecutive runs
  (`bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-loop.sh 1 20 <outdir>`). The truth server
  (`Tests/StateSync/TruthServer`) runs random sessions against a model of the server and compares the app's Postbox
  with it; a change to sync runs seeds 1–250 on the path it changes (one chunk, about 15 minutes) and each failing seed
  again alone (`docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh`; no multi-hour run is a gate,
  longer ranges are for investigations) and compares with the last run
  (`docs/state-sync.md`, "Changing state sync safely").

## The census: who may claim a history complete

A write that claims ids of a chat complete (no server message the store lacks lies among them) is one of Postbox's named
moves (`submodules/Postbox/CLAUDE.md`, "The history index's moves"), called only where its precondition holds.
`build-system/Make/ClaimCallersCheck.py` counts every call per file against `submodules/Postbox/ClaimCallers.txt` before
each `Make.py build` and `test` (`--census` prints what the tree calls): a new call fails until it is listed, in review,
with its precondition one of these (phase C4a.2 of the proved store; the design's §4.5 and §5,
`docs/superpowers/specs/2026-12-03-proved-store-design.md`):

| Claim | Who calls it | Precondition, and who makes it true |
|---|---|---|
| in-order delivery (`.InOrder`) | a channel's pushes in order and its difference (`UpdateInterpreter+Channels`, `ChannelPolling`); a private chat's or basic group's through `accountInOrderLocation` (the account's difference, `updateNewMessage`); the replay | the feed's sequencing |
| a dialog's top (`.UpperHistoryBlock`, `setHistoryAnchorFromDialogTop`, `setNewChannelStateFromDialogTop`, the latter on the old path only since C4h) | the account reset, the chat-list fill, pinned chats' sync, chat folders, the resolve's dialogs, the replay's prepass; under `.lean` the tops and first anchors of the chat-list page, pinned chats' sync and chat folders are `writeDialogTop`'s (`provedDialogTopsApply`, `setNewChannelStateMirroringAnchor`) | a dialogs answer's top is the chat's top when answered |
| a too-long answer's top | `ChannelPolling`'s `.channelDifferenceTooLong` (`.UpperHistoryBlock` for the top, `.Random` below it) | the answer |
| a too-long update's carried top (layer 238) | the core path's difference commit, `ChannelTooLongTopPolicy.storeCarriedMessage` (`SyncChannelRecovery`; its recheck and the prepasses only read the location) | `updateChannelTooLong`'s `last_message` is the channel's newest message at the update's pts (P24 item 21; the owner, 2026-12-13): a later post carries a later pts, which the channel's reset delivers in order or holes again from the anchor, which the carried top does not move (stored through the records of recent deletions and edits) |
| a fill's store, close and thread mark (`.Fill`, `closeHistoryRange`, `raiseHistoryThreadFillMark`) | `Holes.swift`'s fill; `ProvedHistoryWrites.swift`'s `provedFillApply` and `provedThreadCloseApply` (under `.lean`); `ReplyThreadHistory`'s opener | the fill's answer: under `.lean`, the core path's commit is `writeFill`'s, its guard and steps proved the model's (`SyncCore/Proofs/Writes/`), the old path's `appliedSteps` with no guard (its range the old path's own, trusted until phase H), the opener's `writeThreadClose`; under `.swift` (the killswitch's) a Swift plan (the map's rule 31) |
| the account reset's clearing above a top (`closeHistoryRange`) | `ResetState`; under `.lean` `writeResetChat`'s close (`ProvedResetChats`, through `ProvedHistoryWrites.swift`'s applier) | the reset's answer: under `.lean` its writes proved the model's (`writeResetChat_refines`) |
| an anchor write (`setHistoryAnchor`, `setMessageHistoryAnchor`, a channel's `synchronizedUntilMessageId` mirror) | `HistoryAnchors.swift` (every anchor writer's funnel); the mirror's writes beside a dialog's top; `ProvedHistoryWrites.swift`'s applier (`setAnchor`, and `dropAnchor`, the reset's anchor written as none) | as a dialog's top, or R4's pts jump |
| a history's start (`markHistoryStart`) | a topic's creation message (`topicCreated`), a chat's creation or migration (`groupCreated`), a topic this client created | the three history-start laws (P24 items 17–19, `docs/superpowers/specs/2026-11-27-sync-server-api-proposals.md`) |
| a sent message in place (`storeSentMessageInPlace`) | `applyUpdateMessage`, `applyUpdateGroupMessages` (each album message), `applyDeferredCloudIds`, once `sentMessageCloudIdIsInPlace` holds | the send's answer carried a pts the chat's state had reached (sequenced); without one it stores as `.Random` |
| the interactive clear (`clearHistoryToTop`) | `_internal_clearHistory` with `HistoryClearClaim.toTop` (the user's clear of a whole chat) | the `deleteHistory` law (P24 item 20) |

Everything else claims nothing: `.Random`, `addHole`, `addHoleInEverySpace`, deletions, a retag and every other clear
(each call site of `_internal_clearHistory` names its `HistoryClearClaim`). A channel's message carried by the
account's own feed, which the server may never send, is stored `.Random`, not as a dialog's top (P6(a)): it holes below
itself and clears no hole above it. Telegram-Mac shares TelegramCore and calls these moves too: its own callers of the
removed `removeHole`, if any, move to `closeHistoryRange` with the same change.

## The proved history index's switch

Which rules decide an account's history index (`PostboxIndexRules`: Postbox's Swift, or the proved Lean index;
`submodules/Postbox/CLAUDE.md`, "The proved index") is fixed when the account's Postbox opens, before its first write:
`accountWithId` and the notification extension's `standaloneStateManager` both open through `accountPostboxOpening`
(`Account.swift`), which reads it in the account-manager transaction that runs before `openPostbox`
(`storedProvedHistoryIndexRules`, `ProvedHistoryIndexSwitch.swift`) and opens Postbox with what it read; each site logs it
(`Postbox opens with the … history index rules`). The standalone `accountTransaction` (the widget, Siri intents) opens
read-only and writes no index, so it takes none. The default is the proved Lean index's rules
(`provedHistoryIndexDefaultRules`, since C4a landed; the Swift rules go one release after, `docs/state-sync.md`, rule
31); the Swift rules are chosen by:

- the server's `ios_killswitch_disable_proved_history_index` (any value, null included), from the next launch: each
  account's confirmed app configuration records whether it carries the key (`ProvedHistoryIndexKillswitch`,
  account-manager shared data; `appConfigurationConfirmed`, after the Lean core's key, main app only), and the latch
  holds while any live account's entry is set (a logged-out account's entry counts until a live one has its own; a
  configuration without the key lifts that account's). A change of the latch is logged.
- Debug Settings ▸ "History index: Swift rules [Restart App]" (`ProvedHistoryIndexSettings.forcesSwiftRules`, the
  app's, so Clear Database keeps it), in every build.

A first launch (a new login, or the first after upgrading from a build without the switch) has no recorded word and
opens on the default, the proved index: unlike the Lean core's key, a login does not ask the server first. The owner
accepted this (2026-12-12): the killswitch takes effect from the second launch. Tests:
`ProvedHistoryIndexSwitchTests` (the default, any value disables, the latch across accounts and logouts, the override,
and `testAnAccountsPostboxOpensWithTheRulesItRead`: the Postbox `accountPostboxOpening` opens, the app's and the
extension's, runs the rules read, which an open without them fails);
`HistoryIndexDifferentialTests.testRuleSetsAlternateOverOneDatabase` (the app and the extension opening one database
under different rules).

## The proved history writes' switch

`ProvedHistoryWrites` (`ProvedHistoryWrites.swift`, phases C4b.1, C4b.2a and C4b.2b) picks who writes a fill's commit,
a dialogs answer's tops, the account reset's history writes, a channel's previous-state write and the comments opener's
close: `.swift`, the Swift writers, the killswitch's; `.lean`, the proved writes, the app's default (`SyncCore/Writes/`: the core path's
history executor decides the commit by `writeFill` inside the write's transaction and applies its steps,
`provedFillApply`; the old path's fill applies `writesFillUnguarded`'s, with no guard; the opener's close,
`replyThreadCloseFilledHoles` and the old path's close after a `.threadFromChannel` fill, applies `writesThreadClose`'s,
`provedThreadCloseApply`; the chat-list page,
pinned chats' sync and chat folders read each top's view first and apply `writeDialogTop`'s calls,
`provedDialogTopsApply`; the account reset reads each chat's view before its first write and applies `writeResetChat`'s
calls pass by pass, `ProvedResetChats`, the stores and the ghost tail's deletions its own; the replay's finalize applies
`writePreviousState`'s and each forum topic's `topicReset`'s, the raise to the synchronized-until message after them
kept); `.checked`, the Swift writers with each core-path fill's guard decision asserted equal to
`writeFill`'s. A process-wide value, fixed at launch by the first account that opens (`accountPostboxOpening` reads it with the index's
rules, `storedProvedHistoryWrites`, and `adoptProvedHistoryWrites` sets it; the open logs `… history writes`): the
default `provedHistoryWritesDefault`, `.lean` since phase C4b.2b's gate (the owner, 2026-12-15), or `.swift` when the
server's `ios_killswitch_disable_proved_history_writes` (any value; latched per account for the next launch as the
index's killswitch is, `updateProvedHistoryWritesKillswitch` after it in `appConfigurationConfirmed`) or Debug Settings ▸
"History writes: Swift [Restart App]" (`ProvedHistoryWritesSettings`, the app's) says so. A test's
`PROVED_HISTORY_WRITES` wins (`TelegramCore/BUILD`: `lean` on `TelegramCoreTests` and `TelegramCoreTestsOneMachine`,
`checked` on `TelegramCoreTestsLeanSyncCore`, `swift` on `TelegramCoreTestsSwiftIndex`; `StateSyncFixture` sets it).
Tests: `ProvedHistoryWritesSwitchTests`. A fill that is not `.direct` in the Cloud namespace stays Swift under every
value. The
cost, `ProvedHistoryWritesBenchmarkTests` (manual target `TelegramCoreBenchmarks`, run at `release_sim_arm64`): equal to
the Swift writes' within 3% (2026-12-15, C4b.2b: a 100-post fill's commit over 100,000 stored posts and 1,000 holes
1.72 vs 1.76 ms, the old path's 1.66 vs 1.67 ms; a page of 100 tops 7.16 vs 7.17 ms; an account reset of 50 users and 50
channels 24.3 vs 24.9 ms; a too-long answer of 100 posts over the same channel 1.91 vs 1.92 ms).

## Opening a channel at a post (history fill and the poll gate)

The Postbox `MessageHistoryView` issues no request; every round trip before the chat shows messages comes from
TelegramCore around it. Four rules keep the critical path at one `messages.getHistory`:

- **A history fill stores before it resolves.** `fetchMessageHistoryHole` stores the messages and closes the hole in
  its first transaction (a private chat or basic group confirms the stored messages the answer left out first, above);
  reply targets, custom emoji files and stories follow, and the follow-up rewrites the messages
  that waited for them from their current rows, so a view (which watches its own chat only) re-renders them. Forums and
  monoforums store first too when their topics are known (below).
- **A community's history fill sends nothing.** A community (`TelegramCommunity`, in the channel namespace) has no
  history of its own and the server answers any history request for one with 400 COMMUNITY_ID_INVALID, so
  `historyFillRequest` answers its fill empty on both paths and the hole closes; the chat list's preload of a collapsed
  community would otherwise ask again forever.
- **The around fill learns the top from the server.** `offset_id_offset` is the 1-based position of the anchor from
  the newest message and the server does not fill downward, so the hole closes to the top exactly when the newer ids
  returned number one less than it (`aroundHoleFillRange`, `AroundHoleFillRangeTests`). `inexact` vetoes it; the bottom
  is never inferred. It asks with `min_id` 0: the fill closes over its anchor, and `min_id` (exclusive) 1 left a chat
  opened at message 1 without it.
- **Plain channels request no forum topics.** Every channel post is stored with `threadId = 1`; `resolveForumThreads`
  skips peers that are neither forum nor monoforum (`peerCanHaveForumThreads`).
- **An unjoined channel's view does not wait for the poll.** `wrappedMessageHistorySignal` still resets the read state
  and adds the full hole first, and the view's poll still runs (1.0 s start delay: `keepPollingChannel`, or on the core
  path the channel machine's view timer), but the Postbox view is
  created at once. The profile warmup (`keepPeerInfoScreenDataHot`, eight tag views) starts after the first loaded
  history view. The full hole is added once per unpolled period (a flag on the channel's polling context), and a fill
  that closes the hole to the top advances the channel state's `synchronizedUntilMessageId`, so the chat's
  re-subscription after a fill does not wipe it and the poll does not seed a gap hole over it.
- **No hidden gap: every store other than in-order delivery holes below itself** (`docs/state-sync.md` rule 31, R0–R6;
  Postbox's `CLAUDE.md`, "A history anchor per chat"). Every chat keeps an anchor (Postbox's, read and written only
  through `HistoryAnchors.swift`; a channel's mirrored into `ChannelState.synchronizedUntilMessageId`), and Postbox
  holes `[anchor + 1, id − 1]` below every message a store puts above it, in every space the message lies in, unless
  the store says it is in order. Only in-order delivery passes `.InOrder` (a channel's pushes in order and its
  difference, the account's difference and `updateNewMessage` for private chats and basic groups through
  `accountInOrderLocation`); a history fill passes `.Fill` for its own space, which Postbox holes only between the
  space's floor and the page (a comment link's page above a thread closed to its top); everything else, a new writer
  included, stores `.Random` or `.UpperHistoryBlock` (a dialog's top) and is safe without knowing the rule. A channel's
  too-long hole starts just above the anchor, at 1 without one, never above the newest stored message. Code that
  gives a chat its first anchor from a dialog uses `setHistoryAnchorFromDialogTop` (the top, with the history below
  it holed in every space, also where nothing is stored; a private chat or basic group keeping stored messages above
  its top takes none, or in-order delivery would clear the hole they wait under); a channel takes its first anchor with
  its new state, `setNewChannelStateFromDialogTop` (its anchor above the top, a fill's, stays, or in-order delivery
  would clear the account reset's hole over the posts above the top; one at or below it rises to the top over
  `(anchor, top − 1]` holed in every space; the anchor read before the state, whose mirror Postbox reads it through:
  `HistoryAnchorLagTests`), code that moves a channel's pts
  without its difference `setHistoryAnchorForPtsJump`; nothing else but
  in-order delivery, too-long answers, fills to the top, a cleared history (raised to the cleared top) and the account
  reset (a private chat's or basic group's to its top, or to the higher of its newest stored message and its top when it
  keeps messages above the top or the account is past the reset's pts; a channel's with a pts jump, a stateless one's to its top, and one at its answer down to a top cleared below
  it) moves an anchor. Every space shares the anchor, so a raise on the main history's evidence alone (a fill to
  the top) puts the main holes it passes into every space first (`raiseHistoryAnchorOverMainHoles`): a thread or tag
  filled to its top earlier has no hole over a message of it made unseen since. A channel's is read as the higher of
  Postbox's and its mirror (an older build's, after a downgrade), so `setHistoryAnchor` writes the mirror first. A channel thread also keeps a fill mark (`raiseHistoryThreadFillMark`,
  after every fill of the thread's own space and the old path's comments opener's close; Postbox's guide): a hole into
  every space starts that thread's hole above it, so the too-long answer of a stateless discussion group's first poll
  does not make an open comments view fetch its thread again.
- **A hole added under an open chat never hides what it shows.** A channel opened from News has no anchor until a fill
  reaches its top, so a too-long answer before that (the view's poll, a second after the open) puts its hole over the
  open fill's messages. A loaded Postbox view clips nothing by a hole added after it was made; the change reaches the
  chat as `.FillHole`, and `ChatHistoryListNode`'s `applyHole` makes a new view around what it shows, which reads the
  hole and, with its anchor inside, was empty until the fill. Every navigation the history node makes hands its new
  view the messages it showed (`ChatHistoryLocationInput.keptMessageIds`, Postbox's `keepingMessageIdsUnderHoles`): no
  hole clips them, and the view still reports the hole for its fill, whose deletions and new messages then apply
  (`ChannelTooLongOpenChatTests`, `MessageHistoryViewKeptMessagesTests`).
- **An open chat holds a newer message back** (R6 of the no-hidden-gap design). Neither the open view nor the one made
  anew shows a message with a hole between it and what the chat showed: an out-of-order store's message above the hole
  it added below itself, or a too-long answer's top, comes in when the fill closes the hole (Postbox's `CLAUDE.md`, "A
  hole added under a loaded history view"). A comment thread's view (`.external(.thread)`) too: its holes follow the
  store (`ReplyThreadHoleTracker`, `../TelegramEngine/Messages/CLAUDE.md`), and in-order delivery clears the holes of
  the threads it delivers to, so a comment delivered in order shows at once.

## Forum topics, and references that arrive late (skeletons)

A cold topic shows its messages after one round trip (`getReplies`).

- **A forum fill stores first when every fetched message's topic info is known** (`forumFillStoresFirst`); monoforums
  follow the same rule.
  - Known means stored, or carried by the answer itself (`topics`; both `getHistory` and `getReplies` carry them).
  - The answer's missing topics are stored **in the same transaction as the messages** (`storeFetchedForumTopic`): a
    topic info stored alone is dropped at commit, because `MessageThreadIndexTable.replay` keeps an info only while the
    topic has a stored message.
  - A message of a still-unknown topic resolves before storing, because topic headers read thread infos while drawing.
- **Sync answers carry their topics too** (`topics` of a difference, a channel difference, `messages.dialogs` and
  `peerDialogs`): `resolveForumThreads` takes a missing topic from there instead of `getForumTopicsByID`
  (`answerForumTopics`, `FetchedChatList.answerThreadInfos`). Only a full topic stands in: a `short` one has no top
  message, read marks or counters, so it is requested as before (`threadDataOfFullForumTopics`). Every carried topic
  also refreshes a stored one's title, icon and flags, never its counters, and a deleted one drops its stored info
  (`refreshStoredForumTopics`, `.RefreshStoredForumTopics`).
- **Forum fills store the reply targets they fetch** (the topics branch of `withResolvedAssociatedMessages`).
- **Messages waiting for references that arrive after the store are registered** in
  `AccountViewTracker.pendingMessageReferences`.
  - The registry is keyed by the **referencing message**, so every message that draws a skeleton is one the fills
    redraw. A message drawing a skeleton is always a source of a pending registration. The fills also redraw, without
    registering, rich messages with a custom emoji whose file is not stored (their previews draw its alt text meanwhile).
  - A fill registers the messages it stored that reference a missing reply target or story, in the transaction that
    stores them. A forum message's own topic root is excluded (`pendingReplyTargets`): it is usually not stored and
    never draws as a header.
  - The follow-up is **started inside that transaction**, so a fill disposed right after (ReplyThreadHistory disposes
    on the hole change the store causes) still releases.
  - The follow-up also fetches reply-header stories (`ReplyStoryAttribute`, which `resolveAssociatedStories` skips).
  - When it ends, whatever came back, it releases the registration and **rewrites its source messages from their
    current rows**, so each one redraws. Do not bring back a version-guarded re-add: the view counter rewrites channel
    posts on screen, so the guard skips exactly those and a skeleton stays.
  - Fills with nobody looking (preload, sparse lists) pass nil and register nothing.
- **Skeletons draw only for a missing reference of a registered message** (`hasLoadingReferences(messageId:)`);
  anything else missing draws as before. A reply header (`ChatMessageReplyInfoNode.Arguments.isLoading`) shimmers its
  author and text bars at the real header's height (a quote shows its own text); a forwarded story or story link
  preview shimmers its media area, already at the story's final size (`ChatMessageInteractiveMediaNode`); a story
  mention shimmers its circle.
- **Forum debug reset:** `-resetForumCache <username,...>` clears the history and also marks the topic list unloaded,
  because a topic's list entry, and the topic info stored in it, live only while the topic has a stored message.

## Opening a post from the News feed: the cached post first

The feed stores every post it shows into the channel's history (inside the hole).

- Opening a post from the feed passes `cachedAnchor: true` in `ChatControllerSubject.message`, which the history view
  turns into `includeAnchorWhileLoading`: a Postbox view opened around a message that is stored but still inside a hole
  then carries that message and its album as entries while it reports `isLoading`
  (`MessageHistoryView.isAnchorOnlyWhileLoading`, `PostboxTests` `MessageHistoryViewAnchorWhileLoadingTests`). Views
  without the flag keep no entries while loading.
- The chat applies the partial view with the post at the bottom (top edge at the top when taller), measured without
  its date header's space (`ChatMessageItemView.attachedDateHeaderInset`,
  `ListViewScrollToItem.excludesAttachedHeaderSpace`): alone in the view the post carries its day's header, which moves
  to an older post of the same day once those load and would move a post held by its top edge.
- The partial view is reported as loading early so the placeholder stacks its skeleton bubbles above it, and the
  loaded view is applied in place (`ChatHistoryViewScrollPosition.pinnedAnchor` / `.keepInPlace`, resolved in the
  history node from the post's relative offset).
- The partial view reports the history as still loading (`historyState`), so the profile warmup and the
  pinned-message view start after the fill as for any other open, and it makes no read claim (`maxReadIndex` is nil,
  so no unread separator lands above the post).
- While the post is pinned and its surroundings have not loaded, the view reports no hole-fill restart, so no hole
  operation on the channel (the poll's or any other) can restart the history around a post still inside the hole.

## Channels the account is not a member of: no read state

A channel the account is not a member of (For You channels; channels added only to News, which stay `.left`) has no
read state on the server, so the client keeps none either (`NonMemberChannelReadState.swift`):

- Opening one installs a fixed state with nothing unread and nothing counted (`maxKnownId: Int32.max - 1`);
  interactive reads do nothing, the server's read-state operations for it are skipped in replay, the synchronizer
  confirms anything queued for it without sending, and dialogs fetched for chat folders store no read state for it.
- The state's `maxIncomingReadId` is 0 on purpose: replaying `.ResetReadState` and validation both keep a local mark
  that is ahead of the server's while it reports unread (`localReadMarkIsAheadOfServer`), so a higher one would block
  the state a join brings in, which can itself be 0.
- **A join does not reliably fetch the dialog:** `initialStateWithPeerIds` judges the stored, still non-member channel
  and builds its chat info from stored notification settings (fetched when the chat was opened), so
  `resolveMissingPeerChatInfos` asks for nothing. A stored channel that becomes a member therefore queues a read-state
  validation itself (`channelJoinNeedsServerReadState` in `updatePeersCustom`).
- Monoforums (a user's direct messages with a channel) keep their read state whatever the participation status.
- A chat opened from News shows no unread badge on its back button
  (`NavigateToChatControllerParams.showsUnreadChatsBackBadge`).
